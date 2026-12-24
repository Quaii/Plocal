import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import LocalPlaud

@MainActor
private final class FakeConnection: RecorderConnection {
    var events = RecorderEvents()
    var isSignedIn = true, isPaired = true, isOpen = false, isWaiting = false
    var openError: Error?
    var copyErrors: [String: Error] = [:]
    var list: [RecorderFile] = []
    var copied: [String] = []
    var details = RecorderInfo(name: "Test", serial: "8810123456789012", battery: 50, batteryMode: 0, findMy: false)
    var keepsFindMy = true
    var recordError: Error?
    var usedSerial: String?

    func signIn(token: String) { isSignedIn = true }
    func signOut() { isSignedIn = false; isPaired = false }
    func use(serial: String) { usedSerial = serial; openError = nil }
    func open() async throws { if let openError { throw openError }; isOpen = true }
    func close() { isOpen = false }
    func waitForRecorder(_ waiting: Bool) { isWaiting = waiting }
    func info() async throws -> RecorderInfo { details }
    func files() async throws -> [RecorderFile] { list }
    var marked: [Date] = []
    func marks(since: Date) async throws -> [Date] { marked }
    func set(_ setting: RecorderSetting, to value: UInt32) async throws -> UInt32? { value }
    func setFindMy(_ on: Bool) async throws -> Bool? { keepsFindMy ? on : false }
    func rename(_ name: String) async throws -> String { name }
    func stopCopy() {}
    var erased: [String] = [], keepsFiles = false
    func delete(_ file: RecorderFile) async throws { erased.append(file.id); if !keepsFiles { list.removeAll { $0.id == file.id } } }
    var usedWiFi = false
    func openWiFi() async throws -> RecorderNetwork { RecorderNetwork(name: "Plaud0001", password: "12345678") }
    func waitForWiFi() async throws { usedWiFi = true }
    func resumeWiFi() {}
    var closedWiFi = false
    func closeWiFi() async { closedWiFi = true }
    func stopRecording() async throws { details.recordingSince = nil; list.insert(RecorderFile(id: "plaud-9", date: .now, duration: 5, size: 10), at: 0) }
    func setPaused(_ paused: Bool) async throws {}
    func copy(_ file: RecorderFile, progress: @escaping (Double) -> Void) async throws -> String {
        if let error = copyErrors[file.id] { throw error }
        copied.append(file.id)
        return "\(file.id).ogg"
    }
}

@MainActor @Suite(.serialized)
struct RecorderTests {
    private let link = FakeConnection()
    private static var open: [ModelContainer] = []
    private let container: ModelContainer
    private let recorder: Recorder

    init() throws {
        for key in ["connectsAutomatically", "copiesAutomatically", "deletesAfterCopying", "deletedNotes", "recorderMarks", "recorderColor", "recorderModel"] { UserDefaults.standard.removeObject(forKey: key) }
        container = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        // The recorder may still finish some work when a test ends. In the app the library is always open.
        Self.open.append(container)
        recorder = Recorder(link: link)
        link.list = [3, 2, 1].map { RecorderFile(id: "plaud-\($0)", date: Date(timeIntervalSince1970: Double($0)), duration: 5, size: 10) }
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done())
    }

    @Test func asksForTheSerialNumberAndConnectsWithIt() async throws {
        let mine = [AccountRecorder(serial: "8810A00000000005", name: "Office"), AccountRecorder(serial: "8810A00000000006")]
        link.openError = RecorderError.serialNeeded(mine)
        recorder.connect()
        try await wait { recorder.choices == mine }
        recorder.choose(serial: "8810A00000000006")
        try await wait { recorder.state == .connected }
        #expect(link.usedSerial == "8810A00000000006")
        #expect(recorder.choices == nil)
    }

    @Test func doesNotAskForTheSerialNumberInTheMiddleOfTheIntroduction() async throws {
        let before = UserDefaults.standard.object(forKey: "finishedOnboarding")
        defer { UserDefaults.standard.set(before, forKey: "finishedOnboarding") }
        UserDefaults.standard.set(false, forKey: "finishedOnboarding")
        link.openError = RecorderError.serialNeeded([])
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.error != nil }
        #expect(recorder.choices == nil)
        recorder.connect()
        try await wait { recorder.choices != nil }
    }

    @Test func findsSerialNumbersInTheAccountsDeviceList() {
        let reply: [String: Any] = ["status": 0, "request_id": "abc", "data_devices": [["sn": "8810a00000000005", "name": "My Note Pro", "model": "881"], ["info": ["device": "8880A1B2C3D4E5F607"]]]]
        #expect(AccountRecorder.all(in: reply) == [AccountRecorder(serial: "8810A00000000005", name: "My Note Pro"), AccountRecorder(serial: "8880A1B2C3D4E5F607")])
        #expect(AccountRecorder.clean(serial: "8810 A000 0000 0005") == "8810A00000000005")
        #expect(AccountRecorder.clean(serial: "1234567890123456") == nil)
        #expect(!AccountRecorder.fields(in: reply).contains("Note Pro"))
    }

    @Test(arguments: [("8810A00000000005", "notepro", "black"), ("8811A00000000005", "notepro", "silver"), ("8819A00000000005", "notepro", "black"), ("8831A00000000000", "notepro", "silver"),
                      ("8820A00000000000", "notepins", "black"), ("8821A00000000000", "notepins", "silver"), ("8802A00000000000", "notepin", "rose"),
                      ("8881100000000000", "note", "black"), ("8881200000000000", "note", "silver"), ("8881300000000000", "note", "rose"), ("8881400000000000", "note", "blue")])
    func readsModelAndColorFromTheSerialNumber(serial: String, model: String, color: String) {
        let kind = RecorderKind(serial: serial)
        #expect(kind?.model.rawValue == model && kind?.color == color)
        #expect(kind.map { $0.model.colors.contains($0.color) } == true)
    }

    @Test func showsTheRecorderInItsOwnColor() async throws {
        #expect(RecorderKind(serial: "Demo") == nil && RecorderKind(serial: "") == nil && RecorderKind(serial: "9990000000000000") == nil)
        recorder.copiesAutomatically = false
        recorder.choose(.note, color: "blue")
        link.details.serial = "8811A00000000005"
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        #expect(recorder.model == .notepro && recorder.color == "silver")
    }

    @Test func copiesSoundAgainThatIsMissing() async throws {
        link.list = [RecorderFile(id: "plaud-77", date: .now, duration: 5, size: 10)]
        let note = Recording(key: "plaud-77", title: "Lost", date: .now, duration: 5, fileName: "old.ogg", source: .recorder)
        container.mainContext.insert(note)
        #expect(await !recorder.bringBack(note), "Not without the recorder")
        recorder.connect()
        for _ in 0..<300 where recorder.state != .connected || recorder.files.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        link.copied = []
        #expect(await recorder.bringBack(note))
        #expect(link.copied == ["plaud-77"] && note.fileName == "plaud-77.ogg" && recorder.state == .connected)
        link.copyErrors["plaud-77"] = RecorderError.message("damaged")
        #expect(await !recorder.bringBack(note))
        #expect(recorder.state == .connected)
    }

    private func makeSound(_ keys: [String]) throws { for key in keys { try Data([1]).write(to: AudioFiles.folder.appending(path: "\(key).ogg")) } }
    private func removeSound(_ keys: [String]) { for key in keys { try? FileManager.default.removeItem(at: AudioFiles.folder.appending(path: "\(key).ogg")) } }

    @Test func deletesOnlyWhatIsSafelyCopied() async throws {
        // The sound of the third one is missing on the iPhone, so it has to stay on the recorder.
        try makeSound(["plaud-1", "plaud-2"])
        defer { removeSound(["plaud-1", "plaud-2"]) }
        recorder.deletesAfterCopying = true
        recorder.start(library: container.mainContext) { _ in }
        try await wait { link.erased.count == 2 && !recorder.isBusy }
        #expect(link.erased == ["plaud-1", "plaud-2"])
        #expect(recorder.files.map(\.id) == ["plaud-3"])
        #expect(recorder.error == nil)
    }

    @Test func keepsRecordingsUnlessAskedAndSaysWhenTheRecorderKeepsThem() async throws {
        try makeSound(["plaud-1", "plaud-2", "plaud-3"])
        defer { removeSound(["plaud-1", "plaud-2", "plaud-3"]) }
        recorder.start(library: container.mainContext) { _ in }
        try await wait { link.copied.count == 3 && recorder.state == .connected }
        #expect(link.erased.isEmpty)
        let all = try container.mainContext.fetch(FetchDescriptor<Recording>())
        #expect(recorder.deletable(all).count == 3)
        link.keepsFiles = true
        await recorder.delete([link.list[0]])
        #expect(recorder.error != nil && recorder.files.count == 3)
    }

    @Test func readsTheRecordersAnswerAboutMarks() throws {
        let packet = Data([1, 38, 0, 9, 9, 9, 9, 2, 0, 0, 0, 0x10, 0, 0, 0, 1, 1, 0, 0, 0x20, 0x01, 0, 0, 1, 1, 0, 0])
        let page = try #require(MarkPage(packet))
        #expect(page.total == 2 && page.times == [16, 288])
        #expect(MarkPage(Data([1, 38, 0])) == nil)
        #expect(MarkPage(packet.prefix(11))?.times == [])
    }

    @Test func givesEachMarkToItsNoteOnlyOnce() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var marks = RecorderMarks()
        let read = [start.addingTimeInterval(30), start.addingTimeInterval(31), start.addingTimeInterval(900), start.addingTimeInterval(-50)]
        #expect(marks.take(for: "a", startedAt: start, duration: 60, read: read) == [30])
        #expect(marks.take(for: "a", startedAt: start, duration: 60, read: read) == [])
        // After a pause only the marks seen live are in the right place.
        let now = Date.now
        marks.add(20, startedAt: now.addingTimeInterval(3))
        #expect(marks.take(for: "b", startedAt: now, duration: 60, read: [now.addingTimeInterval(45)]) == [20])
    }

    @Test func marksOfARunningRecordingReachItsNote() async throws {
        recorder.copiesAutomatically = false
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected && !recorder.isBusy }
        let start = Date.now.addingTimeInterval(-40)
        link.events.recording(.started(start))
        link.events.recording(.marked(start))
        link.events.recording(.marked(start))
        #expect(recorder.live?.marks?.count == 1)
        let file = RecorderFile(id: "plaud-77", date: start, duration: 50, size: 10)
        link.list = [file]
        await recorder.sync([file])
        let note = try #require(try container.mainContext.fetch(FetchDescriptor<Recording>()).first { $0.key == "plaud-77" })
        #expect(note.pins.count == 1 && abs(note.pins[0] - 40) < 2)
        note.segments = [Segment(start: 1, end: 20, speaker: "A", text: "One"), Segment(start: 30, end: 48, speaker: "A", text: "Two")]
        #expect(note.markedLines == [1] && note.starredSegments[1].text == "★ Two")
        note.toggleMark(line: 1)
        #expect(note.pins.isEmpty)
    }

    @Test func accentColorsStayReadable() {
        for item in Accent.named + [Accent(.white), Accent(.black)] {
            let light = Accent.readable(item.picked!, UITraitCollection(userInterfaceStyle: .light)), dark = Accent.readable(item.picked!, UITraitCollection(userInterfaceStyle: .dark))
            #expect(Accent.brightness(light) <= 0.48 && Accent.brightness(dark) >= 0.17)
        }
        #expect(Accent(Color(red: 1, green: 0.5, blue: 0)).rawValue == "FF8000" && Accent(.white).isOwn && !Accent.none.isOwn)
    }

    @Test func takesTheRecorderBackButNotForever() async throws {
        recorder.copiesAutomatically = false
        recorder.start(library: container.mainContext) { _ in }
        for _ in 0..<3 {
            try await wait { recorder.state == .connected }
            link.isOpen = false
            link.events.takenOver()
            #expect(recorder.hasRival && recorder.state == .disconnected)
        }
        try await wait { recorder.state == .connected }
        link.isOpen = false
        link.events.takenOver()
        try await Task.sleep(for: .milliseconds(1_300))
        #expect(recorder.state == .disconnected)
        recorder.connect()
        try await wait { recorder.state == .connected }
    }

    @Test func findsWhatTheRecorderDidNotReport() async throws {
        link.list = []
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        link.list = [RecorderFile(id: "plaud-9", date: .now, duration: 5, size: 10)]
        await recorder.check()
        try await wait { link.copied == ["plaud-9"] }
    }

    @Test func noticesAnotherAppsUnlock() throws {
        let key = Data(repeating: 1, count: 32), other = Data(repeating: 2, count: 32), nonce = Data(repeating: 3, count: 12)
        let mine = Session(key: key, nonce: nonce, aad: Data()), recorderSide = Session(key: key, nonce: nonce, aad: Data()), rival = Session(key: other, nonce: nonce, aad: Data())
        let packet = try recorderSide.seal(Data([1, 2, 3]))
        #expect(mine.open(packet) != nil)
        // A repeated packet is no sign of another app.
        for _ in 0..<5 { #expect(mine.open(packet) == nil); #expect(!mine.wasReplaced(by: packet)) }
        let unlock = Proto.feChunk(Proto.FE12, total: 3, index: 0, Data(repeating: 5, count: 100))
        #expect(mine.open(unlock) == nil)
        #expect(mine.wasReplaced(by: unlock))
        #expect(mine.open(try recorderSide.seal(Data([4]))) != nil)
        for n in 1...3 { let foreign = try rival.seal(Data([1])); _ = mine.open(foreign); #expect(mine.wasReplaced(by: foreign) == (n == 3)) }
    }

    @Test func copiesOverWiFiAndSwitchesItOff() async throws {
        recorder.copiesAutomatically = false
        recorder.start(library: container.mainContext) { _ in }
        recorder.connect()
        try await wait { recorder.state == .connected }
        await recorder.syncFast()
        #expect(link.usedWiFi && link.closedWiFi)
        #expect(link.copied == ["plaud-1", "plaud-2", "plaud-3"])
        #expect(recorder.fast == nil && recorder.state == .connected)
    }

    @Test func connectsAndCopiesByItself() async throws {
        var arrived: [String] = []
        recorder.start(library: container.mainContext) { arrived.append($0.key) }
        try await wait { arrived.count == 3 && recorder.state == .connected }
        #expect(arrived == ["plaud-1", "plaud-2", "plaud-3"])
        #expect(recorder.model == .notepro)
        await recorder.refresh()
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.copied.count == 3)
    }

    @Test func leavesDeletedNotesAlone() async throws {
        DeletedNotes.remember("plaud-2")
        recorder.start(library: container.mainContext) { _ in }
        try await wait { link.copied.count == 2 && recorder.state == .connected }
        #expect(!link.copied.contains("plaud-2"))
    }

    @Test func oneBrokenRecordingDoesNotStopTheRest() async throws {
        link.copyErrors["plaud-2"] = RecorderError.message("damaged")
        recorder.start(library: container.mainContext) { _ in }
        try await wait { link.copied.count == 2 && recorder.state == .connected }
        #expect(recorder.error == "damaged")
    }

    @Test func copiesWhatIsRecordedWhileConnected() async throws {
        link.list = []
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        link.list = [RecorderFile(id: "plaud-9", date: .now, duration: 5, size: 10)]
        link.events.newRecording()
        try await wait { link.copied == ["plaud-9"] }
    }

    @Test func waitsQuietlyWhenOutOfRangeAndConnectsWhenNear() async throws {
        link.openError = RecorderError.notFound
        recorder.start(library: container.mainContext) { _ in }
        try await wait { link.isWaiting }
        #expect(recorder.state == .disconnected && recorder.error == nil)
        link.openError = nil
        link.events.nearby()
        try await wait { recorder.isConnected }
    }

    @Test func reconnectsAfterLossButNotAfterDisconnect() async throws {
        recorder.copiesAutomatically = false
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        link.isOpen = false
        link.events.lost()
        #expect(recorder.state == .disconnected && link.isWaiting)
        link.events.nearby()
        try await wait { recorder.state == .connected }
        recorder.disconnect()
        #expect(!link.isWaiting)
        link.events.nearby()
        #expect(recorder.state == .disconnected)
    }

    @Test func asksForSignInWhenThereIsNone() {
        link.isSignedIn = false
        recorder.connect()
        #expect(recorder.needsSignIn && recorder.state == .disconnected)
    }

    @Test func showsWhatTheRecorderKept() async throws {
        recorder.copiesAutomatically = false
        link.keepsFindMy = false
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        recorder.setFindMy(true)
        try await wait { recorder.error != nil && !recorder.isSaving }
        #expect(recorder.info?.findMy == false)
        recorder.setBatteryMode(2)
        try await wait { recorder.info?.batteryMode == 2 }
    }

    @Test func recordsPausesStopsAndCopies() async throws {
        link.list = []
        var arrived: [String] = []
        recorder.start(library: container.mainContext) { arrived.append($0.key) }
        try await wait { recorder.state == .connected }
        link.events.recording(.started(.now))
        #expect(recorder.live?.isPaused == false)
        await recorder.togglePause()
        let paused = try #require(recorder.live?.pausedAfter)
        try await Task.sleep(for: .milliseconds(60))
        #expect(recorder.live?.elapsed == paused)
        await recorder.togglePause()
        #expect(abs((recorder.live?.elapsed ?? 99) - paused) < 0.05)
        await recorder.stopRecording()
        #expect(recorder.live == nil)
        try await wait { arrived == ["plaud-9"] }
    }

    @Test func followsTheRecordersOwnButton() async throws {
        recorder.copiesAutomatically = false
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        link.events.recording(.started(.now.addingTimeInterval(-10)))
        #expect(abs((recorder.live?.elapsed ?? 0) - 10) < 0.5)
        link.events.recording(.running(40))
        #expect(abs((recorder.live?.elapsed ?? 0) - 40) < 0.5)
        link.events.lost()
        #expect(recorder.live?.inRange == false)
        link.details.recordingSince = .now.addingTimeInterval(-60)
        link.events.nearby()
        try await wait { recorder.state == .connected }
        #expect(recorder.live?.inRange == true)
        link.events.recording(.stopped)
        #expect(recorder.live == nil)
    }

    @Test func stopsShowingARecordingItCannotSee() async throws {
        recorder.copiesAutomatically = false
        recorder.forgetsRecordingAfter = .milliseconds(200)
        recorder.start(library: container.mainContext) { _ in }
        try await wait { recorder.state == .connected }
        let start = Date.now.addingTimeInterval(-60)
        link.events.recording(.started(start))
        link.isOpen = false
        link.events.lost()
        #expect(recorder.live?.inRange == false)
        try await wait { recorder.live == nil }
        // Back in range and still recording: it returns with the right time.
        link.details.recordingSince = start
        link.events.nearby()
        try await wait { recorder.state == .connected }
        #expect(abs((recorder.live?.elapsed ?? 0) - 60) < 2 && recorder.live?.inRange == true)
        recorder.disconnect()
        #expect(recorder.live == nil)
    }
}
