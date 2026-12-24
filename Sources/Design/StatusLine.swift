import SwiftUI

/// One line that says what the app is doing. Light passes over the words while it works.
struct StatusLine: View {
    let text: String
    var works = true
    /// Counts the seconds from here.
    var since: Date?

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) { Shimmer(text: text, isOn: works).fontWeight(.semibold).id(text).transition(.swap) }
            if works, let since {
                TimelineView(.periodic(from: since, by: 1)) { time in Text(Self.length(time.date.timeIntervalSince(since))).monospacedDigit() }
                    .fontWeight(.medium).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .font(.callout).lineLimit(1).minimumScaleFactor(0.7)
        .animation(.fade, value: text)
        .accessibilityElement(children: .combine)
    }

    /// Such as 4s or 1m 5s.
    static func length(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds.rounded(.down))).formatted(.units(allowed: [.minutes, .seconds], width: .narrow).locale(AppLanguage.current.locale))
    }
}

/// Gray words with a bright spot that travels over them.
private struct Shimmer: View {
    let text: String, isOn: Bool
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isOn, !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 40)) { time in
                // The gradient is wider than the words, so the light starts and ends outside them.
                let start = 1.5 * (time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6) - 1.5
                Text(text).foregroundStyle(LinearGradient(stops: [.init(color: .secondary, location: 0.38), .init(color: accent ?? .primary, location: 0.5), .init(color: .secondary, location: 0.62)],
                                                          startPoint: UnitPoint(x: start, y: 0.5), endPoint: UnitPoint(x: start + 2.5, y: 0.5)))
            }
        } else { Text(text).foregroundStyle(.secondary) }
    }
}
