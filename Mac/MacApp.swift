import SwiftData
import SwiftUI

@main
struct LocalPlaudMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var desk = Desk()
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system

    var body: some Scene {
        Window("Plocal", id: "main") {
            MacRootView().id(language)
                .environment(desk).environment(desk.processor).environment(desk.processor.models)
                .frame(minWidth: 820, minHeight: 520)
                .environment(\.locale, language.locale).environment(\.layoutDirection, language.layoutDirection)
        }
        .modelContainer(desk.library)
        .defaultSize(width: 1100, height: 720)

        Settings {
            MacSettingsView().environment(desk).environment(desk.processor).environment(desk.processor.models).environment(\.locale, language.locale).environment(\.layoutDirection, language.layoutDirection)
        }
        .modelContainer(desk.library)

        MenuBarExtra("Plocal", systemImage: desk.server.activity == nil ? "waveform" : "waveform.badge.magnifyingglass") { MenuContent().environment(desk).environment(\.locale, language.locale).environment(\.layoutDirection, language.layoutDirection) }
    }

    /// The iPhone can send work while the window is closed.
    final class Delegate: NSObject, NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    }
}

private struct MenuContent: View {
    @Environment(Desk.self) private var desk
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(desk.server.activity ?? desk.server.problem ?? (desk.server.isRunning ? tr("Ready for your iPhone") : tr("Starting")))
        Divider()
        Button("Open Plocal") { openWindow(id: "main"); NSApp.activate() }
        SettingsLink()
        Button("Quit Plocal") { NSApp.terminate(nil) }
    }
}

/// Everything the Mac app keeps running: the library, the note queue and the server for the iPhone.
@MainActor @Observable
final class Desk {
    let library: ModelContainer
    let processor: NoteProcessor
    private(set) var pairing: Pairing
    @ObservationIgnored private(set) var server: MacServer!
    @ObservationIgnored private var awake: NSObjectProtocol?

    init() {
        Choices.restore()
        do { library = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, configurations: ModelConfiguration(url: AppFolder.url.appending(path: "Library.store"))) }
        catch { fatalError("The library couldn't be opened: \(error)") }
        processor = NoteProcessor(models: SpeechModels())
        let name = Host.current().localizedName ?? "Mac"
        pairing = Keychain.load("pairing").flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) } ?? Pairing(code: Pairing.makeCode(), name: name)
        pairing.name = name
        let processor = processor, library = library.mainContext
        server = MacServer(work: HandoffWork(
            name: name,
            transcribe: { file, languages, speakers, progress in
                guard processor.transcriber.isReady else { throw AppError(tr("There is no speech model yet. Download one in Plocal's settings on the Mac.")) }
                defer { if !processor.isWorking { processor.transcriber.unload() } }
                return try await processor.transcriber.transcribe(file, languages: languages, speakers: speakers, progress: progress)
            },
            write: { try await NoteWriter.write($0, template: $1, language: $2) },
            answer: { try await Assistant.write(rules: $0, prompt: $1) },
            hasAudio: { key in Self.find(key, in: library).map { FileManager.default.fileExists(atPath: $0.fileURL.path) } ?? false },
            keep: { try Self.keep($0, sound: $1, in: library) }
        ))
        // macOS slows apps down when their window is hidden, and then the iPhone wouldn't find this one.
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Waiting for the iPhone")
        processor.start(library: library)
        save()
        server.start(pairing)
    }

    /// Locks out every iPhone that used the old code.
    func makeNewCode() { pairing.code = Pairing.makeCode(); save(); server.start(pairing) }

    private func save() { do { try Keychain.save(JSONEncoder().encode(pairing), as: "pairing") } catch { PlaudLog.write("pairing not saved: \(error)") } }

    func add(_ files: [URL]) async -> String? {
        var problem: String?
        for file in files {
            do {
                let note = try await AudioFiles.importFile(file)
                library.mainContext.insert(note)
                processor.added(note)
            } catch { problem = tr("“\(file.lastPathComponent)” couldn't be opened as audio.") }
        }
        return problem
    }

    // MARK: Notes from the iPhone

    private static func find(_ key: String, in library: ModelContext) -> Recording? {
        try? library.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.key == key })).first
    }

    private static func keep(_ copy: NoteCopy, sound: URL?, in library: ModelContext) throws {
        let old = find(copy.key, in: library)
        let note = old ?? Recording(key: copy.key, title: copy.title, date: copy.date, duration: copy.duration, fileName: "\(copy.key).\(copy.type)", source: RecordingSource(rawValue: copy.source) ?? .recorder)
        if let sound { try AudioFiles.copy(sound, as: note.fileName) }
        if old == nil { library.insert(note) }
        note.title = copy.title; note.folder = copy.folder; note.summary = copy.summary; note.templateID = copy.templateID
        note.points = copy.points; note.sections = copy.sections; note.segments = copy.segments
        // A task ticked off on either side stays ticked off.
        let done = Set(note.tasks.filter(\.done).map(\.title))
        for task in note.tasks { library.delete(task) }
        for (order, task) in copy.tasks.enumerated() {
            let new = TaskItem(title: task.title, order: order, done: task.done || done.contains(task.title))
            library.insert(new)
            new.recording = note
        }
        if let folder = copy.folder { Folder.ensure([folder], in: library) }
        try library.save()
    }
}
