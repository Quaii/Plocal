import ActivityKit
import Foundation

/// Keeps the Lock Screen and the Dynamic Island in step with a recording: the one on the recorder, or the iPhone's own.
@MainActor
final class RecordingActivity {
    static let onKey = "showsLiveActivity", buttonsKey = "liveActivityButtons"
    private static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    private static var hasButtons: Bool { UserDefaults.standard.object(forKey: buttonsKey) as? Bool ?? true }

    enum Problem: Equatable {
        case turnedOff, missing, refused(String)
        var text: String {
            switch self {
            case .turnedOff: tr("Live Activities are turned off for Plocal. Turn them on in the Settings app.")
            case .missing: tr("The part of the app that draws this is missing. The tool you installed the app with has removed it. Install it again and keep the app extensions.")
            case .refused(let why): tr("iOS didn't show it: \(why)")
            }
        }
    }

    private static var refusal: String?
    /// Why nothing would show up.
    static var problem: Problem? {
        let parts = Bundle.main.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        if !parts.contains(where: { $0.pathExtension == "appex" }) { return .missing }
        if !ActivityAuthorizationInfo().areActivitiesEnabled { return .turnedOff }
        return refusal.map(Problem.refused)
    }

    private let isPhone: Bool
    private var last: Task<Void, Never>?

    init(isPhone: Bool = false) { self.isPhone = isPhone }

    /// The real ones of one kind.
    private static func running(isPhone: Bool) -> [Activity<RecordingAttributes>] { Activity<RecordingAttributes>.activities.filter { !$0.attributes.isTest && ($0.attributes.isPhone ?? false) == isPhone } }

    /// iOS only lets an app start a live activity while it is on screen. Later changes work from the background too.
    func show(_ live: LiveRecording?, recorder: String, picture: String, again: Bool = false) {
        last = Task { [last, isPhone] in
            await last?.value
            var running = Self.running(isPhone: isPhone)
            guard let live, Self.isOn else {
                for activity in running { await activity.end(nil, dismissalPolicy: .immediate) }
                return
            }
            if again {
                for activity in running { await activity.end(nil, dismissalPolicy: .immediate) }
                running = []
            }
            if let activity = running.first {
                // Said again from time to time, so that iOS can tell when the app has stopped following the recorder.
                let isOld = activity.content.staleDate.map { $0.timeIntervalSinceNow < Self.freshFor - 300 } ?? true
                if activity.content.state != live || isOld { await activity.update(Self.content(live)) }
            }
            else { Self.start(live, recorder: recorder, picture: picture, isPhone: isPhone) }
        }
    }

    /// After this time without a word from the app, the Lock Screen no longer claims that a recording is running.
    private static let freshFor: TimeInterval = 1_800
    private static func content(_ live: LiveRecording) -> ActivityContent<LiveRecording> { ActivityContent(state: live, staleDate: .now.addingTimeInterval(freshFor), relevanceScore: 100) }

    /// The app is being closed for good, so nothing could end these later. It waits, because iOS stops the app right after this.
    nonisolated static func endAllNow() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for activity in Activity<RecordingAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            // iOS stops the downloads, too, when the user closes the app.
            for activity in Activity<ProgressAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    private static func start(_ live: LiveRecording, recorder: String, picture: String, isTest: Bool = false, isPhone: Bool = false) {
        let look = RecordingAttributes(recorder: recorder, picture: picture, language: AppLanguage.current.rawValue, hasButtons: hasButtons && !isTest, isTest: isTest, accent: Accent.onBlack, isPhone: isPhone)
        do {
            _ = try Activity.request(attributes: look, content: Self.content(live))
            refusal = nil
        } catch ActivityAuthorizationError.visibility { PlaudLog.write("live activity: the app is in the background") } catch {
            refusal = error.localizedDescription
            PlaudLog.write("live activity refused: \(error)")
        }
    }

    static func showTest(recorder: String, picture: String) { start(LiveRecording(clockStart: .now), recorder: recorder, picture: picture, isTest: true) }

    static func endTest() {
        for activity in Activity<RecordingAttributes>.activities where activity.attributes.isTest { Task { await activity.end(nil, dismissalPolicy: .immediate) } }
    }

    /// Whether a recording that starts now would go unseen, because the app is in the background.
    static var isShowing: Bool { !isOn || !running(isPhone: false).isEmpty }

    /// After a restart of the app, until the recorder answers again.
    func markOutOfRange() {
        Self.endTest()
        for activity in Self.running(isPhone: isPhone) {
            var state = activity.content.state
            state.inRange = false
            Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
        }
    }
}
