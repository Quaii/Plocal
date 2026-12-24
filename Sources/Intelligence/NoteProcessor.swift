import Foundation
import Observation
import SwiftData
#if os(iOS)
import UIKit
#endif

/// Takes each recording from sound to a finished note, one at a time: transcript, then title, summary, key points and tasks.
/// What is left to do is saved with the note, so it continues after the app was closed.
@MainActor @Observable
final class NoteProcessor {
    enum Job: Equatable {
        case waiting, transcribing(TranscribingStage), writing, failed(String)
        var label: String {
            switch self { case .waiting: tr("Waiting"); case .transcribing(let stage): stage.part.map { tr("\(stage.label), \(Int($0 * 100))%") } ?? stage.label; case .writing: tr("Writing the summary"); case .failed(let why): why }
        }
    }

    private(set) var jobs: [String: Job] = [:]
    /// When the summary of each note was begun.
    private(set) var writingSince: [String: Date] = [:]
    var automatic: Bool { didSet { UserDefaults.standard.set(automatic, forKey: "transcribeNew"); if automatic { resume() } } }
    let models: SpeechModels
    @ObservationIgnored let transcriber: Transcriber
    /// A note just got its summary.
    @ObservationIgnored var finished: (Recording) -> Void = { _ in }
    /// Copies the sound of a note from the recorder again. False when that isn't possible now.
    @ObservationIgnored var bringBack: (Recording) async -> Bool = { _ in false }
    @ObservationIgnored private var library: ModelContext?
    @ObservationIgnored private var queue: [Recording] = []
    /// Notes whose speakers are told apart anew, with the number of people. Nil lets the model find out.
    @ObservationIgnored private var recounts: [String: Int?] = [:]
    @ObservationIgnored private var worker: Task<Void, Never>?

    init(models: SpeechModels) {
        self.models = models
        transcriber = Transcriber(models: models)
        automatic = UserDefaults.standard.object(forKey: "transcribeNew") as? Bool ?? true
        models.becameReady = { [weak self] in self?.resume() }
    }

    var isWorking: Bool { worker != nil }

    func start(library: ModelContext) { self.library = library; resume() }

    /// Picks up notes that were left unfinished. A note that failed three times waits for the user.
    func resume() {
        guard automatic, let left = try? library?.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.unfinished && !$0.isTrashed && $0.tries < 3 })) else { return }
        for note in left.sorted(by: { $0.date > $1.date }) { enqueue(note) }
    }

    /// For recordings that just arrived.
    func added(_ note: Recording) {
        note.unfinished = true
        try? note.modelContext?.save()
        if automatic { enqueue(note) }
    }

    /// The user asked for it, so earlier failures don't count.
    func process(_ note: Recording, again: Bool = false) {
        if again { note.summary = nil }
        note.unfinished = true
        note.tries = 0
        if note.segments.isEmpty, !transcriber.isReady { jobs[note.key] = .failed(transcriber.help); return }
        enqueue(note)
    }

    /// Transcribes again to tell the speakers apart. The old transcript stays until the new one is done, and so do summary and tasks.
    func separate(_ note: Recording, speakers: Int?) {
        guard transcriber.isReady else { jobs[note.key] = .failed(transcriber.help); return }
        recounts[note.key] = .some(speakers)
        enqueue(note)
    }

    private func enqueue(_ note: Recording) {
        guard !note.segments.isEmpty || transcriber.isReady else { return } // Continues once a model is here.
        switch jobs[note.key] { case .waiting, .transcribing, .writing: return; default: break }
        jobs[note.key] = .waiting
        queue.append(note)
        guard worker == nil else { return }
        worker = Task {
            // Gives the current note a little time to finish when the app is left.
            #if os(iOS)
            let grace = BackgroundTime()
            defer { grace.end() }
            #endif
            defer { transcriber.unload(); worker = nil }
            while !queue.isEmpty { await finish(queue.removeFirst()) }
        }
    }

    private func finish(_ note: Recording) async {
        guard note.modelContext != nil else { return }
        let key = note.key, recount = recounts.removeValue(forKey: note.key)
        do {
            note.tries += 1
            try note.modelContext?.save()
            if note.segments.isEmpty || recount != nil {
                if !AudioFiles.isThere(note.fileURL) {
                    PlaudLog.write("note \(key): no sound at \(note.fileName)")
                    guard await bringBack(note) else { throw SoundMissing() }
                    guard note.modelContext != nil else { jobs[key] = nil; return }
                }
                let url = note.fileURL
                jobs[key] = .transcribing(.listening(nil))
                let segments = try await transcriber.transcribe(url, speakers: recount ?? nil) { stage in if case .transcribing = self.jobs[key] { self.jobs[key] = .transcribing(stage) } }
                guard note.modelContext != nil else { jobs[key] = nil; return }
                guard !segments.isEmpty else {
                    note.unfinished = false
                    try note.modelContext?.save()
                    jobs[key] = .failed(tr("No speech was found in this recording."))
                    return
                }
                note.segments = await Voices.shared.named(segments, in: url)
                guard note.modelContext != nil else { jobs[key] = nil; return }
                try note.modelContext?.save()
            }
            if note.summary == nil {
                writingSince[key] = .now
                jobs[key] = .writing
                defer { writingSince[key] = nil }
                let draft = try await NoteWriter.write(note.starredSegments, template: Templates.shared.template(note.templateID))
                guard note.modelContext != nil else { jobs[key] = nil; return }
                apply(draft, to: note)
            }
            note.unfinished = false
            note.tries = 0
            try note.modelContext?.save()
            jobs[key] = nil
            finished(note)
        } catch let error as MacUnreachable {
            // Being away from the Mac isn't a failure. It is tried again when the app is opened.
            note.tries = 0
            try? note.modelContext?.save()
            jobs[key] = .failed(error.localizedDescription)
        } catch is SoundMissing {
            // Trying again costs nothing, and it works as soon as the recorder is there.
            note.tries = 0
            try? note.modelContext?.save()
            jobs[key] = .failed(note.source == .recorder ? tr("The sound of this recording is missing on this \(ThisDevice.name). If it is still on the recorder, it is copied again as soon as that is connected.") : SoundMissing().localizedDescription)
        } catch let error as SoundLocked {
            note.tries = 0
            try? note.modelContext?.save()
            jobs[key] = .failed(error.localizedDescription)
        } catch {
            PlaudLog.write("note \(key) failed: \(error)")
            jobs[key] = .failed(DiskSpace.explain(error) ?? error.localizedDescription)
        }
    }

    private func apply(_ draft: NoteDraft, to note: Recording) {
        if note.hasPlaceholderTitle, !draft.title.isEmpty { note.title = draft.title; note.hasPlaceholderTitle = false }
        note.summary = draft.summary
        note.points = draft.points
        note.sections = draft.sections
        // Written again: tasks the user has ticked off or already has stay as they are.
        let have = Set(note.tasks.map { $0.title.lowercased() })
        for (index, title) in draft.tasks.enumerated() where !have.contains(title.lowercased()) {
            let task = TaskItem(title: title, order: note.tasks.count + index)
            note.modelContext?.insert(task)
            task.recording = note
        }
    }
}
