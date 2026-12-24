#if targetEnvironment(simulator)
import Foundation

/// Stands in for a recorder in the simulator, which has no Bluetooth. It isn't part of the app on an iPhone.
/// Its recordings are real audio files, so everything after copying is the real thing.
@MainActor
final class DemoConnection: RecorderConnection {
    private struct Sample: Decodable { let id: String, daysAgo: Int, hour: Int, duration: Double }

    var events = RecorderEvents()
    let isSignedIn = true, isPaired = true
    private(set) var isOpen = false
    private var stopped = false
    /// Recorded with the Record button. They contain sample speech, because nothing is really listening.
    private var made: [RecorderFile] = []
    private var erased: Set<String> = []
    private var current = RecorderInfo(name: "Demo recorder", serial: "Demo", firmware: "Demo", battery: 82, freeBytes: 60_900_000_000,
                                       totalBytes: 64_000_000_000, batteryMode: 0, autoPowerOff: 0, ambientLevel: 15, callLevel: 10, findMy: false, hasWiFi: true)

    func signIn(token: String) {}
    func signOut() {}
    func use(serial: String) {}
    func open() async throws {
        try await Task.sleep(for: .milliseconds(600))
        isOpen = true
        // Launched with -demoRecording YES, a recording is running already.
        if UserDefaults.standard.bool(forKey: "demoRecording"), made.isEmpty { current.recordingSince = .now }
    }
    func close() { isOpen = false }
    func waitForRecorder(_ waiting: Bool) {}
    func info() -> RecorderInfo { current }

    private var samples: [Sample] {
        guard let url = Bundle.main.url(forResource: "samples", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Sample].self, from: data)) ?? []
    }

    func files() -> [RecorderFile] {
        (made + samples.filter { !erased.contains($0.id) }.map { sample in
            let day = Calendar.current.date(byAdding: .day, value: -sample.daysAgo, to: .now) ?? .now
            let date = Calendar.current.date(bySettingHour: sample.hour, minute: 0, second: 0, of: day) ?? day
            return RecorderFile(id: sample.id, date: date > .now ? date.addingTimeInterval(-86_400) : date, duration: sample.duration)
        }).sorted { $0.date > $1.date }
    }

    func marks(since: Date) -> [Date] { files().first { $0.id == "sample-standup" }.map { [$0.date.addingTimeInterval(14)] } ?? [] }

    func set(_ setting: RecorderSetting, to value: UInt32) -> UInt32? {
        if setting == .batteryMode { current.batteryMode = value } else { current.autoPowerOff = value }
        return value
    }

    func setFindMy(_ on: Bool) -> Bool? { current.findMy = on; return on }
    func rename(_ name: String) -> String { current.name = name; return name }
    func stopCopy() { stopped = true }
    func delete(_ file: RecorderFile) { made.removeAll { $0.id == file.id }; erased.insert(file.id) }
    func openWiFi() async throws -> RecorderNetwork { try await Task.sleep(for: .seconds(1)); stopped = false; return RecorderNetwork(name: "Plaud0000", password: "demo1234") }
    func waitForWiFi() async throws { for _ in 0..<40 { if stopped { throw BLEError.cancelled }; try await Task.sleep(for: .milliseconds(100)) } }
    func resumeWiFi() {}
    func closeWiFi() async {}

    func setPaused(_ paused: Bool) {}
    func stopRecording() {
        if let since = current.recordingSince { made.append(RecorderFile(id: "demo-\(Int(since.timeIntervalSince1970))", date: since, duration: 15)) }
        current.recordingSince = nil
    }

    func copy(_ file: RecorderFile, progress: @escaping (Double) -> Void) async throws -> String {
        stopped = false
        for step in 0...20 {
            if stopped { throw BLEError.cancelled }
            progress(Double(step) / 20)
            try await Task.sleep(for: .milliseconds(60))
        }
        guard let bundled = Bundle.main.url(forResource: made.contains(file) ? samples.first?.id : file.id, withExtension: "m4a") else { throw CocoaError(.fileNoSuchFile) }
        try AudioFiles.copy(bundled, as: "\(file.id).m4a")
        return "\(file.id).m4a"
    }
}
#endif
