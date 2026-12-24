import ActivityKit
import UIKit

/// Shows how far a download or a copy is on the Lock Screen and in the Dynamic Island.
@MainActor
final class ProgressActivity {
    typealias State = ProgressAttributes.ContentState
    static let onKey = "showsProgress"
    static let downloads = ProgressActivity(.download), copies = ProgressActivity(.copy)
    private static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }

    private let kind: ProgressAttributes.Kind
    /// The recorder that is copied from.
    var picture: String?
    private var state: State?
    private var mayAppear = true
    private var sent: (state: State, at: Date)?
    /// How far it was at which time, for the speed of the last seconds.
    private var samples: [(at: Date, part: Double)] = []
    private var last: Task<Void, Never>?

    private init(_ kind: ProgressAttributes.Kind) {
        self.kind = kind
        for (name, isAway) in [(UIApplication.didEnterBackgroundNotification, true), (UIApplication.willEnterForegroundNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.moved(isAway) } }
        }
    }

    func show(_ title: String, _ detail: String, part: Double, amount: String? = nil, phase: ProgressAttributes.Phase = .running, mayAppear: Bool = true) {
        self.mayAppear = mayAppear
        let now = Date.now
        if part < state?.part ?? 0 || phase != .running { samples = [] }
        samples = samples.filter { now.timeIntervalSince($0.at) < 20 } + [(now, part)]
        let new = State(title: title, detail: detail, part: part, phase: phase, amount: amount)
        let isNews = new.phase != sent?.state.phase || new.title != sent?.state.title || new.detail != sent?.state.detail
        state = new
        // iOS allows only so many changes, so small steps are left out.
        guard isNews || part - (sent?.state.part ?? 0) >= 0.01 && now.timeIntervalSince(sent?.at ?? .distantPast) > 1 else { return }
        send(isAway: UIApplication.shared.applicationState == .background)
    }

    /// Without `mayAppear` only a display that is there already is kept up to date. A new one appears only while something is running, not when it is paused or being prepared.
    static func appears(_ phase: ProgressAttributes.Phase, mayAppear: Bool) -> Bool { mayAppear && phase == .running }

    /// Nil takes it away at once, for example because the user stopped it.
    func end(_ final: State?) {
        state = nil; samples = []; sent = nil
        let kind = kind
        last = Task { [last] in
            await last?.value
            for activity in Self.running(kind) { await activity.end(final.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: final == nil ? .immediate : .after(.now + 300)) }
        }
    }

    private static func running(_ kind: ProgressAttributes.Kind) -> [Activity<ProgressAttributes>] {
        Activity<ProgressAttributes>.activities.filter { $0.attributes.kind == kind && [.active, .stale].contains($0.activityState) }
    }

    private func moved(_ isAway: Bool) {
        guard state != nil else { return }
        let time = isAway ? BackgroundTime() : nil // Long enough to hand the estimate over.
        send(isAway: isAway)
        Task { [last] in await last?.value; time?.end() }
    }

    private func send(isAway: Bool) {
        guard Self.isOn, var new = state else { return }
        if isAway, new.phase == .running { new.estimate = Self.estimate(samples, now: .now) }
        sent = (new, .now)
        let look = ProgressAttributes(kind: kind, picture: picture, language: AppLanguage.current.rawValue, accent: Accent.onBlack)
        // When the app hasn't said anything for so long, the display no longer claims that something is running.
        let content = ActivityContent(state: new, staleDate: new.phase == .paused ? nil : max(new.estimate?.upperBound ?? .now, .now + 600), relevanceScore: 10)
        let appears = Self.appears(new.phase, mayAppear: mayAppear)
        last = Task { [last] in
            await last?.value
            if let activity = Self.running(look.kind).first { return await activity.update(content) }
            // iOS only lets an app start one while it is on screen.
            guard appears, UIApplication.shared.applicationState != .background else { return }
            do { _ = try Activity.request(attributes: look, content: content) } catch { PlaudLog.write("progress activity refused: \(error)") }
        }
    }

    /// When it would have started and will end at the speed of the last seconds.
    nonisolated static func estimate(_ samples: [(at: Date, part: Double)], now: Date) -> ClosedRange<Date>? {
        guard let first = samples.first, let last = samples.last, last.part > first.part, last.at.timeIntervalSince(first.at) >= 2 else { return nil }
        let speed = (last.part - first.part) / last.at.timeIntervalSince(first.at)
        return now.addingTimeInterval(-last.part / speed)...now.addingTimeInterval(max(1, (1 - last.part) / speed))
    }
}

/// A little time to finish something after the app was left. iOS closes apps that don't give it back in time.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
