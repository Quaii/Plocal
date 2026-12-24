import Foundation

struct RecorderFile: Identifiable, Hashable {
    var id: String
    var date: Date
    var duration: Double
    var size: UInt32 = 0
}

/// What the recorder reports about itself. A nil setting means this recorder didn't answer for it.
struct RecorderInfo: Equatable {
    var name = "", serial = "", firmware = ""
    var battery = 0, charging = false
    var freeBytes: UInt64 = 0, totalBytes: UInt64 = 0
    var batteryMode, autoPowerOff, ambientLevel, callLevel: UInt32?
    var findMy: Bool?
    var hasWiFi = false
    /// When the recording that is running now began.
    var recordingSince: Date?
}

/// How full the recorder is.
struct RecorderSpace: Codable, Equatable {
    var free: UInt64, total: UInt64, readAt: Date

    static var saved: RecorderSpace? {
        get { UserDefaults.standard.data(forKey: "recorderSpace").flatMap { try? JSONDecoder().decode(RecorderSpace.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "recorderSpace") }
    }
}

/// The recorder's settings by their number in its protocol. Only numbers a Note Pro is known to accept are ever written.
enum RecorderSetting: UInt16 {
    case callLevel = 19, ambientLevel = 20, autoPowerOff = 23, findMy = 27, batteryMode = 32

    static var batteryModes: [(value: UInt32, name: String)] { [(0, tr("Enhance")), (1, tr("Adaptive")), (2, tr("Endurance"))] }
    /// Value 1 is left out: the original app calls it "shut down now".
    static var powerOffTimes: [(value: UInt32, name: String)] { [(0, tr("Never")), (2, tr("15 minutes")), (3, tr("30 minutes")), (4, tr("1 hour")), (5, tr("5 hours"))] }
}

enum RecorderError: Error, CustomStringConvertible {
    /// Plaud has to be asked for this recorder's key, and it wants a new sign-in for that.
    case signInNeeded(String)
    case notFound
    /// Several recorders fit, or none. The user picks one or types its serial number.
    case serialNeeded([AccountRecorder])
    case message(String)

    var description: String {
        switch self {
        case .signInNeeded(let why): why
        case .notFound: tr("The recorder wasn't found. Check that it is on, nearby, and not connected to the Plaud app.")
        case .serialNeeded: tr("Choose your recorder to finish connecting.")
        case .message(let text): text
        }
    }
}

/// Everything the app needs from a recorder. `PlaudConnection` talks to a real one. The simulator, which has no Bluetooth, uses `DemoConnection`.
@MainActor
protocol RecorderConnection: AnyObject {
    var events: RecorderEvents { get set }
    var isSignedIn: Bool { get }
    /// True once a recorder has been unlocked with this app before.
    var isPaired: Bool { get }
    var isOpen: Bool { get }

    func signIn(token: String) throws
    func signOut()
    func use(serial: String)
    func open() async throws
    func close()
    /// Keeps a standing request with iOS to connect as soon as the paired recorder is in range.
    func waitForRecorder(_ waiting: Bool)

    func info() async throws -> RecorderInfo
    /// Finished recordings only. One that is still running would be copied cut off.
    func files() async throws -> [RecorderFile]
    /// When the button was pressed to mark something important, in any recording since then.
    func marks(since: Date) async throws -> [Date]
    /// Each of these returns what the recorder kept, which may differ from what was asked for.
    func set(_ setting: RecorderSetting, to value: UInt32) async throws -> UInt32?
    func setFindMy(_ on: Bool) async throws -> Bool?
    func rename(_ name: String) async throws -> String

    func stopRecording() async throws
    func setPaused(_ paused: Bool) async throws

    /// Copies one recording into the app's audio folder and returns its file name.
    func copy(_ file: RecorderFile, progress: @escaping (Double) -> Void) async throws -> String
    func stopCopy()
    /// Erases a recording on the recorder for good.
    func delete(_ file: RecorderFile) async throws

    /// Switches on the recorder's own Wi-Fi. Once the iPhone has joined it, `copy` uses it instead of Bluetooth.
    func openWiFi() async throws -> RecorderNetwork
    func waitForWiFi() async throws
    /// The app was in the background and may have to start listening again.
    func resumeWiFi()
    func closeWiFi() async
}

@MainActor
struct RecorderEvents {
    var status: (String) -> Void = { _ in }
    var lost: () -> Void = {}
    var nearby: () -> Void = {}
    /// Another app unlocked the recorder, so this connection is dead.
    var takenOver: () -> Void = {}
    var newRecording: () -> Void = {}
    /// Something happened to the running recording without the app asking for it.
    var recording: (RecordingChange) -> Void = { _ in }
}

enum RecordingChange {
    case started(Date), paused, resumed, stopped
    /// The recorder's own count, in seconds.
    case running(Double)
    /// Something important was marked in the recording that began then.
    case marked(Date)
}
