import Foundation
import Network
import Observation

/// What the Mac does for a paired iPhone.
@MainActor
struct HandoffWork {
    var name: String
    var transcribe: (URL, [String], Int?, @escaping Transcriber.Progress) async throws -> [Segment]
    var write: ([Segment], NoteTemplate, String) async throws -> NoteDraft
    var answer: (String, String) async throws -> String
    /// Whether the sound of this note is already in the library.
    var hasAudio: (String) -> Bool
    /// The sound is nil when it was already there.
    var keep: (NoteCopy, URL?) throws -> Void
}

/// Waits for the paired iPhone on the local network and does what it asks.
@MainActor @Observable
final class MacServer {
    private(set) var isRunning = false
    private(set) var problem: String?
    /// What it is doing for the iPhone right now.
    private(set) var activity: String?
    @ObservationIgnored private(set) var port: NWEndpoint.Port?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let work: HandoffWork
    @ObservationIgnored private let received: URL
    @ObservationIgnored private var transcripts: [String: Task<[Segment], Error>] = [:]
    /// Files that are being transcribed, which must stay where they are until then.
    @ObservationIgnored private var inUse: Set<URL> = []

    init(work: HandoffWork) {
        self.work = work
        received = AppFolder.url.appending(path: "Received", directoryHint: .isDirectory)
    }

    func start(_ pairing: Pairing) {
        stop()
        problem = nil
        do {
            // Sound from transfers that were never finished.
            if inUse.isEmpty { try? FileManager.default.removeItem(at: received) }
            try FileManager.default.createDirectory(at: received, withIntermediateDirectories: true)
            let made = try NWListener(using: pairing.parameters)
            made.service = NWListener.Service(name: pairing.serviceName, type: Pairing.serviceType)
            made.newConnectionHandler = { [weak self] connection in Task { @MainActor in await self?.serve(Wire(connection)) } }
            made.stateUpdateHandler = { [weak self, weak made] state in
                Task { @MainActor in
                    guard let self, let made, made === self.listener else { return }
                    switch state {
                    case .ready: self.isRunning = true; self.port = made.port
                    case .failed(let error): self.isRunning = false; self.problem = error.localizedDescription
                    case .waiting(let error): self.problem = error.localizedDescription
                    default: break
                    }
                }
            }
            listener = made
            made.start(queue: .main)
        } catch { problem = error.localizedDescription }
    }

    func stop() { listener?.cancel(); listener = nil; isRunning = false; port = nil }

    private func serve(_ wire: Wire) async {
        // Keeps the Mac awake until the iPhone has its answer.
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Working for the iPhone")
        defer { wire.close(); activity = nil; ProcessInfo.processInfo.endActivity(awake) }
        do {
            try await wire.open(timeout: 15)
            let request = try await wire.receive(HandoffRequest.self)
            do { try await wire.send(try await reply(to: request, over: wire)) } catch { try await wire.send(HandoffReply.failed(error.localizedDescription)) }
            // The iPhone closes the connection once it has the answer.
            _ = try? await wire.receive()
        } catch { PlaudLog.write("handoff: \(error)") }
    }

    private func reply(to request: HandoffRequest, over wire: Wire) async throws -> HandoffReply {
        switch request {
        case .hello: return .hello(name: work.name)
        case .transcribe(let id, let type, let size, let languages, let speakers):
            let file = try place(id, type), name = "\(id) \(size) \(languages) \(speakers ?? 0)"
            // The iPhone may have been away for a while. Then the transcript is done already, or still being made.
            if let running = transcripts[name] { activity = tr("Transcribing"); return .segments(try await running.value) }
            activity = tr("Receiving a recording")
            try await wire.send(HandoffReply.needsAudio)
            try await wire.receive(file: file, size: size)
            activity = tr("Transcribing")
            inUse.insert(file)
            defer { inUse.remove(file) }
            let made = Task { [work] in
                var shown = -1
                return try await work.transcribe(file, languages, speakers) { stage in
                    guard case .listening(let part?) = stage else { return }
                    let percent = Int(part * 100)
                    if percent > shown { shown = percent; Task { try? await wire.send(HandoffReply.progress(part)) } }
                }
            }
            if transcripts.count > 30 { transcripts.removeAll() }
            transcripts[name] = made
            do { return .segments(try await made.value) } catch { transcripts[name] = nil; throw error }
        case .write(let segments, let template, let language):
            activity = tr("Writing a summary")
            return .draft(try await work.write(segments, template, language))
        case .answer(let rules, let prompt):
            activity = tr("Answering a question")
            return .text(try await work.answer(rules, prompt))
        case .keep(let note, let size):
            let file = try place(note.key, note.type)
            if work.hasAudio(note.key) { try work.keep(note, nil); return .done }
            // It may still be here from transcribing.
            if (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) != size {
                activity = tr("Receiving a recording")
                try await wire.send(HandoffReply.needsAudio)
                try await wire.receive(file: file, size: size)
            }
            try work.keep(note, file)
            if !inUse.contains(file) { try? FileManager.default.removeItem(at: file) }
            return .done
        }
    }

    /// The name comes from the other side, so it may only be a plain name.
    private func place(_ id: String, _ type: String) throws -> URL {
        func plain(_ text: String) -> Bool { !text.isEmpty && text.count < 100 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }
        guard plain(id), plain(type) else { throw AppError(tr("That recording has no valid name.")) }
        return received.appending(path: "\(id).\(type)")
    }
}
