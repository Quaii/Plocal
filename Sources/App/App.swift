import SwiftData
import SwiftUI

@main
struct LocalPlaudApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var recorder = Recorder()
    @State private var processor = NoteProcessor(models: SpeechModels())
    @State private var notifications = Notifications()
    @Environment(\.scenePhase) private var phase
    private static let opened = Result { try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, Chat.self) }
    /// Why the library couldn't be opened. The app then shows only this and touches nothing.
    private static let problem: String? = { if case .failure(let error) = opened { DiskSpace.explain(error) ?? "\(error)" } else { nil } }()
    private let library: ModelContainer = {
        if let library = try? opened.get() { return library }
        do { return try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, Chat.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)) } catch { fatalError("\(error)") }
    }()
    @AppStorage("theme") private var theme = Theme.system
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @AppStorage(Accent.key) private var accent = Accent.none

    init() {
        // Before anything is shown, or the first screen would name the wrong one.
        guard !Self.isTesting else { return }
        Account.takeOverOldAccount()
        Choices.restore()
    }

    var body: some Scene {
        WindowGroup {
            if let problem = Self.problem {
                ContentUnavailableView("Your library couldn't be opened", systemImage: "externaldrive.badge.exclamationmark", description: Text(problem + "\n\n" + tr("Your notes and recordings are still there.")))
            } else { page }
        }
        .modelContainer(library)
    }

    private var page: some View {
            RootView()
                .id(language) // Starts the screens over, so every text follows a new language.
                .sheet(isPresented: $recorder.needsSignIn) { PlaudSignIn { recorder.signedIn($0) } }
                .sheet(isPresented: Binding(get: { recorder.choices != nil }, set: { if !$0 { recorder.choices = nil } })) { SerialSheet() }
                .sheet(isPresented: Binding(get: { if case .join = recorder.fast { true } else { false } }, set: { if !$0, case .join = recorder.fast { recorder.stopSync() } })) { JoinSheet() }
                .sheet(item: Binding(get: { MacLink.shared.offered }, set: { MacLink.shared.offered = $0 })) { PairSheet(pairing: $0) }
                // After the sheets, or they would open without them: the app closes when a sheet misses its data.
                .tint(accent.color ?? .primary).environment(\.accent, accent.color).environment(\.accentText, accent.text)
                .environment(recorder)
                .environment(processor)
                .environment(processor.models)
                .environment(notifications)
                .onOpenURL { if let pairing = Pairing(link: $0) { MacLink.shared.offered = pairing } }
                .task {
                    guard !Self.isTesting else { return }
                    RecordingControls.stop = { [recorder] in await recorder.reach(); if recorder.live != nil { await recorder.stopRecording() } }
                    RecordingControls.togglePause = { [recorder] in await recorder.reach(); await recorder.togglePause() }
                    let models = processor.models
                    RecordingControls.stopPhone = { PhoneRecorder.shared.stop() }
                    RecordingControls.togglePhonePause = { PhoneRecorder.shared.togglePause() }
                    ProgressControls.togglePause = { models.setPaused(!models.isPaused) }
                    ProgressControls.stopDownload = { models.cancelAll() }
                    ProgressControls.stopCopy = { [recorder] in recorder.stopSync() }
                    processor.finished = { [notifications] note in
                        if UIApplication.shared.applicationState != .active { notifications.noteIsReady(key: note.key, title: note.title) }
                        MacLink.shared.send(note)
                        Task { await notifications.planReminders(library.mainContext) }
                    }
                    processor.bringBack = { [recorder] in await recorder.bringBack($0) }
                    processor.start(library: library.mainContext)
                    PhoneRecorder.shared.start(library: library.mainContext) { processor.added($0) }
                    recorder.start(library: library.mainContext) { processor.added($0) }
                }
                .task(id: finishedOnboarding) {
                    guard !Self.isTesting else { return }
                    await notifications.start()
                    guard finishedOnboarding else { return }
                    await notifications.planReminders(library.mainContext)
                    await recorder.activate()
                }
                // For notes whose sound has to be copied again.
                .onChange(of: recorder.isConnected) { if recorder.isConnected, !Self.isTesting { processor.resume() } }
                .onChange(of: phase) {
                    guard !Self.isTesting, finishedOnboarding else { return }
                    if phase == .active {
                        recorder.resumeFast()
                        processor.resume() // For notes that were waiting for the Mac.
                        Task { await recorder.activate() }
                        Task { await notifications.readStatus() }
                        Task { await MacLink.shared.sendWaiting(library.mainContext) }
                    }
                    // Tasks may have been ticked off since the reminders were planned.
                    if phase == .background { Task { await notifications.planReminders(library.mainContext) } }
                }
                .task(id: phase) {
                    guard !Self.isTesting, phase == .active else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(15))
                        if !Task.isCancelled { await recorder.check() }
                    }
                }
                .preferredColorScheme(theme.scheme)
                .environment(\.locale, language.locale).environment(\.layoutDirection, language.layoutDirection)
    }

    /// Unit tests run inside the app, which must not start working on its own then.
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}

enum Theme: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"
    var label: LocalizedStringKey { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
    var scheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("finishedOnboarding") private var finishedOnboarding = false
    @AppStorage(Accent.key) private var accent = Accent.none

    var body: some View {
        Group {
            if finishedOnboarding { Shell() } else { OnboardingView { finishedOnboarding = true } }
        }
        .modifier(HomeIconFollower(accent: accent, isReady: finishedOnboarding))
        .task {
            let used = ((try? context.fetch(FetchDescriptor<Recording>())) ?? []).compactMap(\.folder)
            Folder.ensure(used, in: context)
        }
    }
}
