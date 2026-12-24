import CoreBluetooth
import Foundation
import NetworkExtension
import Observation
import SwiftData
import UIKit

/// The recorder as the screens see it. It connects by itself once a recorder has been set up, copies what is new, and hands each recording on.
@MainActor @Observable
final class Recorder {
    enum State: Equatable { case disconnected, connecting, connected, syncing(done: Int, total: Int, progress: Double) }
    #if targetEnvironment(simulator)
    static let isDemo = true
    #else
    static let isDemo = false
    #endif

    private(set) var state = State.disconnected { didSet { if state != oldValue { showCopying(before: oldValue); if state == .disconnected { recordingOutOfSight() } } } }
    private(set) var status = ""
    var error: String?
    private(set) var info: RecorderInfo?
    /// Also known while the recorder is away, from the last time it was connected.
    private(set) var space = RecorderSpace.saved
    private(set) var files: [RecorderFile] = []
    private(set) var isSaving = false
    private(set) var isSignedIn = false
    private(set) var isPaired = false
    /// The recording running on the recorder now, whether it was started here or with the recorder's button.
    private(set) var live: LiveRecording? { didSet { if live != oldValue { showActivity() } } }
    /// Shows Plaud's sign-in page.
    var needsSignIn = false
    /// Set when the user has to say which recorder this is. Holds the ones Plaud knows, which may be none.
    var choices: [AccountRecorder]?
    var connectsAutomatically: Bool {
        didSet { UserDefaults.standard.set(connectsAutomatically, forKey: "connectsAutomatically"); link.waitForRecorder(connectsAutomatically && state == .disconnected) }
    }
    /// Erases a recording on the recorder once it is safely in the library.
    var deletesAfterCopying: Bool { didSet { UserDefaults.standard.set(deletesAfterCopying, forKey: "deletesAfterCopying") } }
    var copiesAutomatically: Bool { didSet { UserDefaults.standard.set(copiesAutomatically, forKey: "copiesAutomatically"); copyNew() } }

    private(set) var model = RecorderModel(rawValue: UserDefaults.standard.string(forKey: "recorderModel") ?? "") ?? .notepro
    private var savedColor = UserDefaults.standard.string(forKey: "recorderColor") ?? ""
    var color: String { model.colors.contains(savedColor) ? savedColor : model.colors[0] }
    var name: String { info.map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? model.name }
    var battery: Int { info?.battery ?? 0 }
    var isConnected: Bool { switch state { case .connected, .syncing: true; default: false } }
    var isSyncing: Bool { if case .syncing = state { true } else { false } }
    var isBusy: Bool { isSyncing || isSaving || state == .connecting }

    @ObservationIgnored private var link: any RecorderConnection
    @ObservationIgnored private var library: ModelContext?
    @ObservationIgnored private var added: (Recording) -> Void = { _ in }
    /// Automatic attempts that failed in a row. After three, the user has to tap Connect.
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var closedByUser = false
    @ObservationIgnored private var newWhileBusy = false
    /// Being read in the background. Not part of `isBusy`, so buttons don't flicker each time.
    @ObservationIgnored private var isReading = false
    private var isTalking: Bool { isBusy || isReading }
    /// When another app took the recorder away.
    @ObservationIgnored private var takeovers: [Date] = []
    /// The Plaud app is competing for the recorder, so the user should know how to stop that.
    private(set) var hasRival = false
    static var rivalAdvice: String { tr("The Plaud app keeps taking over your recorder. Open the Settings app, find Plaud under Apps and turn off Bluetooth for it. You can keep the Plaud app installed.") }
    /// Copied over Wi-Fi and to be deleted once Bluetooth is free again.
    @ObservationIgnored private var toDelete: [RecorderFile] = []
    @ObservationIgnored private var marks = RecorderMarks.load() { didSet { if marks != oldValue { marks.save() } } }
    /// Marked moments as the recorder reported them last.
    @ObservationIgnored private var readMarks: [Date] = []
    /// Record was tapped, so copying has to wait.
    @ObservationIgnored private var holdsCopies = false
    /// Set while recordings are being copied over the recorder's own Wi-Fi.
    enum FastTransfer: Equatable { case opening, join(RecorderNetwork), copying }
    private(set) var fast: FastTransfer?
    /// How long a running recording stays on screen after the connection is gone. Most breaks are over sooner.
    @ObservationIgnored var forgetsRecordingAfter = Duration.seconds(15)
    @ObservationIgnored private var forgetting: Task<Void, Never>?
    /// When the recording started that the user was told about last, so a weak connection doesn't announce it again and again.
    @ObservationIgnored private var announced: Date?
    /// Nil in tests, which must not put anything on the Lock Screen.
    @ObservationIgnored private let activity: RecordingActivity?

    init(link: (any RecorderConnection)? = nil) {
        activity = link == nil ? RecordingActivity() : nil
        #if targetEnvironment(simulator)
        self.link = link ?? DemoConnection()
        #else
        self.link = link ?? PlaudConnection()
        #endif
        connectsAutomatically = UserDefaults.standard.object(forKey: "connectsAutomatically") as? Bool ?? true
        deletesAfterCopying = UserDefaults.standard.bool(forKey: "deletesAfterCopying")
        copiesAutomatically = UserDefaults.standard.object(forKey: "copiesAutomatically") as? Bool ?? true
        self.link.events = RecorderEvents(
            status: { [weak self] in self?.status = $0 },
            lost: { [weak self] in self?.linkLost() },
            nearby: { [weak self] in self?.connect(quietly: true) },
            takenOver: { [weak self] in self?.takenOver() },
            newRecording: { [weak self] in self?.newRecordingFound() },
            recording: { [weak self] in self?.recordingChanged($0) }
        )
        updateAccount()
    }

    /// Called once the library is open. Connects right away when a recorder has been set up before.
    func start(library: ModelContext, added: @escaping (Recording) -> Void) {
        guard self.library == nil else { return }
        self.library = library
        self.added = added
        // Left over from before the app was closed. It goes away unless the recorder is found and is still recording.
        activity?.markOutOfRange()
        if activity != nil { ProgressActivity.copies.end(nil) }
        forgetRecordingSoon()
        if connectsAutomatically, link.isPaired, Self.mayUseBluetooth { connect(quietly: true) }
    }

    /// The key to the recorder stays on the iPhone when the app is deleted, so a fresh start may know a recorder already.
    /// Connecting then would bring up iOS's question about Bluetooth before the introduction explains it.
    static var mayUseBluetooth: Bool { isDemo || CBCentralManager.authorization != .notDetermined }

    private func showCopying(before: State) {
        guard activity != nil else { return }
        if case .syncing(let done, let total, let part) = state {
            ProgressActivity.copies.picture = islandPicture
            ProgressActivity.copies.show(name, tr("Copying \(min(done + 1, total)) of \(total)"), part: (Double(done) + part) / Double(max(1, total)))
        } else if case .syncing(let done, let total, let part) = before {
            let isWhole = done + 1 >= total && part > 0.99 && UIApplication.shared.applicationState != .active
            ProgressActivity.copies.end(isWhole ? .init(title: name, detail: tr("Recordings copied"), part: 1, phase: .done) : nil)
        }
    }

    private func updateAccount() { isSignedIn = link.isSignedIn; isPaired = link.isPaired }

    // MARK: Connecting

    /// Which pictures to show. A real recorder's serial number decides this by itself.
    func choose(_ model: RecorderModel, color: String) {
        guard !isBusy else { return }
        self.model = model
        savedColor = color
        UserDefaults.standard.set(model.rawValue, forKey: "recorderModel")
        UserDefaults.standard.set(color, forKey: "recorderColor")
    }

    func toggleConnection() { isConnected ? disconnect() : connect() }

    func disconnect() {
        guard !isBusy else { return }
        closedByUser = true
        link.waitForRecorder(false)
        link.close()
        state = .disconnected
        live = nil
    }

    /// Without a connection nobody knows whether the recorder is still recording, so the app must not go on saying so.
    /// When it comes back, it reports the recording again, with the right time.
    private func recordingOutOfSight() {
        guard live != nil else { return }
        live?.inRange = false
        forgetRecordingSoon()
    }

    private func forgetRecordingSoon() {
        guard forgetting == nil else { return }
        // In the background, iOS would put the app to sleep before the time is up.
        let grace = BackgroundTime()
        forgetting = Task {
            try? await Task.sleep(for: forgetsRecordingAfter)
            forgetting = nil
            if !isConnected { live = nil; showActivity() }
            grace.end()
        }
    }

    func connect() { closedByUser = false; failures = 0; takeovers = []; connect(quietly: false) }

    /// The app came to the front: read what is new, or connect again.
    func activate() async {
        if state == .connected { return await refresh() }
        guard state == .disconnected, connectsAutomatically, !closedByUser, link.isPaired, Self.mayUseBluetooth else { return }
        failures = 0; takeovers = []
        // Connects at once when the recorder is in range. Only if that brings nothing, it searches.
        link.waitForRecorder(true)
        try? await Task.sleep(for: .seconds(3))
        if state == .disconnected { connect(quietly: true) }
    }

    /// Runs every few seconds while the app is open, because the recorder doesn't report everything.
    func check() async {
        if hasRival, !isFoughtOver { hasRival = false }
        guard state == .connected, !isTalking else { return }
        if live != nil { return await refresh() }
        await read { let new = try await self.link.files(); if new != self.files { self.files = new } }
    }

    private var isFoughtOver: Bool { takeovers.contains { $0 > .now.addingTimeInterval(-300) } }
    /// After three times it stops fighting back, or both apps would go on forever.
    private var hasLost: Bool { takeovers.count { $0 > .now.addingTimeInterval(-300) } > 3 }

    private func takenOver() {
        takeovers.append(.now)
        hasRival = true
        PlaudLog.write("taken over by another app, \(takeovers.count) times")
        // While connecting or copying, that code connects again itself.
        guard state == .connected else { return }
        state = .disconnected
        Task { try? await Task.sleep(for: .seconds(1)); connect(quietly: true) }
    }

    private func connect(quietly: Bool) {
        guard state == .disconnected, !closedByUser, !(quietly && hasLost) else { return }
        if !quietly { error = nil }
        guard link.isSignedIn else { if !quietly { needsSignIn = true }; return }
        state = .connecting
        Task {
            do {
                try await link.open()
                try await readEverything(justConnected: true)
                failures = 0; error = nil; state = .connected
                updateAccount()
                copyNew()
                catchUp()
            } catch { connectFailed(error, quietly: quietly) }
        }
    }

    private func connectFailed(_ error: Error, quietly: Bool) {
        PlaudLog.write("connect failed: \(error)")
        link.close()
        state = .disconnected
        updateAccount()
        if case RecorderError.signInNeeded = error { self.error = tr("\(error)"); return }
        if case RecorderError.serialNeeded(let mine) = error {
            self.error = tr("\(error)")
            // During the introduction it would cover the questions about permissions. There, the Connect button asks for it.
            if !quietly || UserDefaults.standard.bool(forKey: "finishedOnboarding") { choices = mine }
            return
        }
        // Out of range is normal for an automatic attempt, so it isn't an error.
        if case RecorderError.notFound = error, quietly { return waitIfWanted() }
        if quietly { failures += 1 }
        if !quietly || failures >= 3 { self.error = tr("\(error)") }
        waitIfWanted()
    }

    private func waitIfWanted() { if connectsAutomatically, !closedByUser, failures < 3, !hasLost, link.isPaired { link.waitForRecorder(true) } }

    private func linkLost() {
        // While connecting or copying, that code notices the loss itself and tries again.
        guard state == .connected else { return }
        state = .disconnected
        waitIfWanted()
    }

    func signedIn(_ token: String) {
        do { try link.signIn(token: token); updateAccount(); connect() } catch { self.error = tr("\(error)") }
    }

    func choose(serial: String) { choices = nil; link.use(serial: serial); connect() }

    func signOut() {
        guard !isBusy else { return }
        link.signOut()
        state = .disconnected; info = nil; files = []; error = nil; live = nil
        updateAccount()
    }

    // MARK: Reading

    private func readEverything(justConnected: Bool = false) async throws {
        let new = try await link.info()
        files = try await link.files()
        info = new
        if let oldest = files.map(\.date).min() {
            do { readMarks = try await link.marks(since: oldest); giveMarks() } catch { PlaudLog.write("marks not read: \(error)") }
        }
        if new.totalBytes > 0 { space = RecorderSpace(free: min(new.freeBytes, new.totalBytes), total: new.totalBytes, readAt: .now); RecorderSpace.saved = space }
        // A paused recording may not be reported as running, so while connected only the recorder's stop message ends it.
        if let since = new.recordingSince { if live == nil { recordingChanged(.started(since)) } } else if justConnected || live?.isPaused != true { live = nil }
        live?.inRange = true
        showActivity()
        if let kind = RecorderKind(serial: new.serial), kind.model != model || kind.color != color {
            model = kind.model; savedColor = kind.color
            UserDefaults.standard.set(kind.model.rawValue, forKey: "recorderModel")
            UserDefaults.standard.set(kind.color, forKey: "recorderColor")
            if live != nil { showActivity(again: true) }
        }
    }

    /// Adds marks to notes that were copied before the marks could be read.
    private func giveMarks() {
        guard let library, let all = try? library.fetch(FetchDescriptor<Recording>()) else { return }
        let there = Set(files.map(\.id))
        for note in all where there.contains(note.key) { note.mark(marks.take(for: note.key, startedAt: note.date, duration: note.duration, read: readMarks)) }
        try? library.save()
    }

    /// Reads everything about the recorder again.
    func refresh() async { await read { try await self.readEverything() } }

    private func read(_ work: () async throws -> Void) async {
        guard state == .connected else { return }
        guard !isTalking else { newWhileBusy = true; return }
        isReading = true
        do { try await work(); isReading = false; copyNew(); catchUp() } catch {
            isReading = false
            PlaudLog.write("reading failed: \(error)")
            // Nobody asked for this, so it connects again without a message.
            guard state == .connected else { return }
            link.close()
            state = .disconnected
            connect(quietly: true)
        }
    }

    private func newRecordingFound() {
        if isTalking { newWhileBusy = true } else { Task { await refresh() } }
    }

    /// Looks for news that came while something else was going on.
    private func catchUp() {
        guard newWhileBusy, state == .connected, !isTalking else { return }
        newWhileBusy = false
        Task { await refresh() }
    }

    /// Waits until nothing else is talking to the recorder. False when it isn't connected then.
    private func idle() async -> Bool {
        for _ in 0..<150 where isTalking { try? await Task.sleep(for: .milliseconds(100)) }
        return state == .connected && !isTalking
    }

    private func commandFailed(_ error: Error) {
        PlaudLog.write("error: \(error)")
        guard !closedByUser else { state = .disconnected; return }
        self.error = DiskSpace.explain(error) ?? (link.isOpen ? "\(error)" : hasRival ? Self.rivalAdvice : tr("The connection to the recorder was lost. Try again in a moment."))
        if case BLEError.timeout = error { link.close() }
        state = link.isOpen ? .connected : .disconnected
        if state == .disconnected { waitIfWanted() }
    }

    // MARK: Recording

    /// There is no small picture of the blue one.
    var islandPicture: String { "island-\(model.rawValue)-\(color == "blue" ? "silver" : color)" }
    func showActivity(again: Bool = false) { activity?.show(live, recorder: name, picture: islandPicture, again: again) }

    private func recordingChanged(_ change: RecordingChange) {
        switch change {
        case .started(let date):
            let isNew = live == nil
            let known = marks.seconds(startedAt: date)
            live = LiveRecording(clockStart: min(date, .now), began: date, marks: known.isEmpty ? nil : known)
            // iOS won't show a live activity that starts now, so the user gets something to tap.
            let isKnown = announced.map { abs($0.timeIntervalSince(date)) < 15 } ?? false
            announced = date
            if isNew, !isKnown, activity != nil, UIApplication.shared.applicationState == .background, !RecordingActivity.isShowing { Notifications.recordingStarted(on: name) }
        case .paused: if live?.isPaused == false { live?.pause() }
        case .resumed: if live?.isPaused == true { live?.resume() }
        case .running(let seconds):
            // Small differences are left alone, so the clock on screen doesn't jump.
            if let live, live.isPaused || abs(live.elapsed - seconds) < 3 { return showActivity() }
            let start = Date.now.addingTimeInterval(-seconds)
            live = LiveRecording(clockStart: start, began: live?.began ?? start, marks: live?.marks)
        case .marked(let date):
            if live == nil { recordingChanged(.started(date)) }
            live?.began = date
            mark()
        case .stopped:
            // Also when the start was missed: there is a new recording to copy either way.
            live = nil
            Task { await fetchFinished() }
        }
    }

    /// Marks this moment of the running recording as important. One press can arrive twice.
    func mark() {
        guard let now = live, now.marks?.last.map({ now.elapsed - $0 >= 1 }) ?? true else { return }
        live?.marks = (now.marks ?? []) + [now.elapsed]
        marks.add(now.elapsed, startedAt: now.began ?? now.clockStart)
    }

    /// The recorder needs a moment to close a recording and doesn't always say when it is done.
    private func fetchFinished() async {
        // Stopping from the Lock Screen leaves the app in the background, where it would be put to sleep.
        let grace = BackgroundTime()
        defer { grace.end() }
        let before = Set(files.map(\.id))
        for _ in 0..<8 {
            try? await Task.sleep(for: .seconds(1))
            guard state != .disconnected, live == nil else { return }
            await refresh()
            if files.contains(where: { !before.contains($0.id) }) { return }
        }
    }

    /// Runs a recording command once nothing else is talking to the recorder. When the connection breaks in the middle, it is
    /// tried once more, unless the recorder turns out to have done it already.
    private func control(isDone: () -> Bool = { false }, again: Bool = true, _ command: () async throws -> Void) async {
        guard await idle() else { error = tr("The recorder is busy or not connected. Try again in a moment."); return }
        error = nil; isSaving = true
        do { try await command(); isSaving = false; catchUp() } catch {
            isSaving = false
            commandFailed(error)
            guard again, state == .disconnected else { return }
            await reach()
            guard isConnected else { return }
            self.error = nil
            if !isDone() { await control(isDone: isDone, again: false, command) }
        }
    }

    func togglePause() async {
        guard let paused = live?.isPaused else { return }
        await control { try await self.link.setPaused(!paused); self.recordingChanged(paused ? .resumed : .paused) }
    }

    func stopRecording() async { await control(isDone: { self.live == nil }) { try await self.link.stopRecording(); self.recordingChanged(.stopped) } }

    /// For the buttons on the Lock Screen, which also work after the app was closed.
    func reach() async {
        if state == .disconnected { connect(quietly: true) }
        for _ in 0..<150 where state == .connecting { try? await Task.sleep(for: .milliseconds(100)) }
    }

    // MARK: Changing settings

    /// Writes a setting and shows the value the recorder kept, which may not be the one asked for.
    private func change(_ write: @escaping (inout RecorderInfo) async throws -> Void) {
        Task {
            guard await idle(), var new = info else { return }
            error = nil; isSaving = true
            do { try await write(&new); info = new; isSaving = false; catchUp() } catch { isSaving = false; commandFailed(error) }
        }
    }

    func setBatteryMode(_ value: UInt32) { change { $0.batteryMode = try await self.link.set(.batteryMode, to: value) } }
    func setAutoPowerOff(_ value: UInt32) { change { $0.autoPowerOff = try await self.link.set(.autoPowerOff, to: value) } }

    func setFindMy(_ on: Bool) {
        change { new in
            new.findMy = try await self.link.setFindMy(on)
            if new.findMy != on { self.error = tr("The recorder didn't keep the Find My change. Turn it on once in the Plaud app, which gives the recorder its Find My key.") }
        }
    }

    func rename(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        guard clean.utf8.count <= 32 else { error = tr("That name is too long for the recorder."); return }
        change { $0.name = try await self.link.rename(clean) }
    }

    // MARK: Copying recordings

    /// Recordings that aren't in the library. Notes the user deleted for good count as seen, so they don't come back.
    func pending(_ library: [Recording]) -> [RecorderFile] {
        let have = Set(library.map(\.key)), deleted = DeletedNotes.keys
        return files.filter { !have.contains($0.id) && !deleted.contains($0.id) }
    }

    func isCopied(_ file: RecorderFile, in library: [Recording]) -> Bool { library.contains { $0.key == file.id } }

    private func copyNew() {
        guard copiesAutomatically, state == .connected, !isTalking, live == nil, !holdsCopies, let library, let all = try? library.fetch(FetchDescriptor<Recording>()) else { return }
        // Oldest first, so an interrupted copy leaves no gaps behind.
        let new = Array(pending(all).reversed())
        if !new.isEmpty { Task { await sync(new) } }
    }

    func stopSync() { link.stopCopy() }

    /// Copies everything new over the recorder's Wi-Fi, which is far faster than Bluetooth. A copy that is running continues there.
    func syncFast() async {
        guard isConnected, live == nil, fast == nil, !holdsCopies else { return }
        holdsCopies = true // Keeps a new Bluetooth copy from starting.
        if isSyncing { link.stopCopy() }
        let isFree = await idle()
        holdsCopies = false
        guard isFree, let library, let all = try? library.fetch(FetchDescriptor<Recording>()) else { return }
        let new = Array(pending(all).reversed())
        guard !new.isEmpty else { return }
        error = nil
        fast = .opening
        state = .syncing(done: 0, total: new.count, progress: 0)
        var problem: String?
        // Joining may take the user to the Settings app for a moment.
        let grace = BackgroundTime()
        defer { grace.end() }
        do {
            let network = try await link.openWiFi()
            fast = .join(network)
            if !Self.isDemo { Self.join(network) }
            try await link.waitForWiFi()
            fast = .copying
        } catch BLEError.cancelled { fast = nil } catch { problem = tr("\(error)"); fast = nil }
        let isJoined = fast == .copying
        state = link.isOpen ? .connected : .disconnected
        if isJoined { state = .connected; await sync(new) }
        await link.closeWiFi()
        fast = nil
        let copied = toDelete
        toDelete = []
        if state == .connected, link.isOpen, !copied.isEmpty { await delete(copied) }
        if let problem { error = problem }
        if state == .connected, !link.isOpen { state = .disconnected }
        if state == .disconnected { waitIfWanted() }
    }

    /// Joins by itself where the app was signed with the right to do so. Otherwise the user joins in the Settings app.
    private static func join(_ network: RecorderNetwork) {
        let wanted = NEHotspotConfiguration(ssid: network.name, passphrase: network.password, isWEP: false)
        wanted.joinOnce = true
        NEHotspotConfigurationManager.shared.apply(wanted) { if let error = $0 { PlaudLog.write("wifi: can't join by itself: \(error.localizedDescription)") } }
    }

    func resumeFast() { if fast != nil { link.resumeWiFi() } }

    func sync(_ wanted: [RecorderFile]) async {
        guard await idle(), let library else { return }
        // Something else may have copied them while this was waiting.
        let have = Set(((try? library.fetch(FetchDescriptor<Recording>())) ?? []).map(\.key))
        let wanted = wanted.filter { !have.contains($0.id) }
        guard !wanted.isEmpty else { return }
        // Each recording is needed twice for a moment, once as it arrives and once decrypted.
        guard DiskSpace.has(Int64(wanted.map(\.size).max() ?? 0) * 2 + 50_000_000) else { error = DiskSpace.full; return }
        var copied: [RecorderFile] = []
        error = nil
        state = .syncing(done: 0, total: wanted.count, progress: 0)
        UIApplication.shared.isIdleTimerDisabled = true
        let grace = BackgroundTime()
        defer { UIApplication.shared.isIdleTimerDisabled = false; grace.end() }
        var damaged: String?
        for (index, file) in wanted.enumerated() {
            do {
                let name = try await link.copy(file) { self.state = .syncing(done: index, total: wanted.count, progress: $0) }
                let recording = Recording(key: file.id, title: tr("Recording \(file.date.formatted(.inApp.day().month(.abbreviated).year().hour().minute()))"), date: file.date,
                                          duration: await AudioFiles.duration(of: AudioFiles.folder.appending(path: name)) ?? file.duration, fileName: name, source: .recorder)
                recording.hasPlaceholderTitle = true
                recording.mark(marks.take(for: file.id, startedAt: file.date, duration: recording.duration, read: readMarks))
                library.insert(recording)
                do { try library.save() } catch {
                    // It is still on the recorder, so it is simply copied again once saving works.
                    library.delete(recording)
                    try? FileManager.default.removeItem(at: AudioFiles.folder.appending(path: name))
                    throw error
                }
                DeletedNotes.forget(file.id)
                copied.append(file)
                added(recording)
            } catch BLEError.cancelled { break } catch let error as RecorderError {
                // One recording that can't be read must not hold up the others.
                PlaudLog.write("\(file.id): \(error)")
                damaged = "\(error)"
                guard link.isOpen else { return commandFailed(error) }
            } catch let error as CryptoError {
                PlaudLog.write("\(file.id): \(error)")
                damaged = "A recording couldn't be decrypted, so it was left on the recorder. \(error)"
            } catch { return commandFailed(error) }
        }
        error = damaged
        state = .connected
        if deletesAfterCopying {
            // Bluetooth is busy with the Wi-Fi while that is on.
            if fast != nil { toDelete = copied.filter { isSafe($0) } } else { await delete(copied.filter { isSafe($0) }) }
        }
        catchUp()
    }

    // MARK: Deleting

    /// Copied recordings that are still on the recorder.
    /// Copies the sound of a note once more, for when its file is gone.
    func bringBack(_ note: Recording) async -> Bool {
        guard note.source == .recorder, await idle(), let file = files.first(where: { $0.id == note.key }) else { return false }
        state = .syncing(done: 0, total: 1, progress: 0)
        let grace = BackgroundTime()
        defer { grace.end() }
        do {
            let name = try await link.copy(file) { self.state = .syncing(done: 0, total: 1, progress: $0) }
            state = .connected
            guard note.modelContext != nil else { try? FileManager.default.removeItem(at: AudioFiles.folder.appending(path: name)); return false }
            note.fileName = name
            try? note.modelContext?.save()
            return true
        } catch BLEError.cancelled { state = .connected } catch let error as RecorderError where link.isOpen {
            PlaudLog.write("\(file.id) not brought back: \(error)")
            state = .connected
        } catch { commandFailed(error) }
        return false
    }

    func deletable(_ library: [Recording]) -> [RecorderFile] {
        let safe = Set(library.filter { Self.hasSound($0) }.map(\.key))
        return files.filter { safe.contains($0.id) }
    }

    /// The sound was checked when it was copied. Here it only has to still be there.
    private static func hasSound(_ note: Recording) -> Bool { AudioFiles.isThere(note.fileURL) }

    private func isSafe(_ file: RecorderFile) -> Bool {
        let key = file.id
        return (try? library?.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.key == key })).first).map { Self.hasSound($0) } ?? false
    }

    /// Erases recordings on the recorder, then reads its list again to see whether they are really gone.
    func delete(_ wanted: [RecorderFile]) async {
        guard !wanted.isEmpty else { return }
        guard await idle() else { error = tr("The recorder is busy or not connected. Try again in a moment."); return }
        let earlier = error
        error = nil; isSaving = true
        do {
            let there = Set(try await link.files().map(\.id))
            for file in wanted where there.contains(file.id) { try await link.delete(file) }
            try await readEverything()
            isSaving = false
            let kept = files.filter { file in wanted.contains { $0.id == file.id } }.count
            error = kept > 0 ? tr("Not everything was deleted. Still on the recorder: \(kept). Try again in a moment.") : earlier
            catchUp()
        } catch { isSaving = false; commandFailed(error) }
    }
}

/// Recordings the user deleted for good. They may still be on the recorder and must not be copied again by themselves.
enum DeletedNotes {
    static var keys: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "deletedNotes") ?? []) }
    static func remember(_ key: String) { UserDefaults.standard.set(Array(keys.union([key])), forKey: "deletedNotes") }
    static func forget(_ key: String) { UserDefaults.standard.set(Array(keys.subtracting([key])), forKey: "deletedNotes") }
}
