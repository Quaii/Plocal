import ActivityKit
import SwiftUI
import WidgetKit

/// A running download, or a copy from the recorder, on the Lock Screen and in the Dynamic Island.
struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ProgressAttributes.self) { context in
            ProgressCard(show: ProgressShow(attributes: context.attributes, state: context.state, isStale: context.isStale))
                .activityBackgroundTint(.black.opacity(0.85)).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let show = ProgressShow(attributes: context.attributes, state: context.state, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { show.tile(44).padding(.leading, 6).padding(.top, 6) }
                DynamicIslandExpandedRegion(.center, priority: 1) {
                    // iOS makes both sides equally wide, which would leave a gap after the picture.
                    show.texts.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, -14).padding(.top, 4).spoken(context.attributes.locale, context.attributes.layoutDirection)
                }
                DynamicIslandExpandedRegion(.trailing) { show.amount.font(.title3.weight(.semibold)).frame(width: 66, height: 44, alignment: .trailing).padding(.trailing, 6).padding(.top, 6) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        show.bar
                        if show.isGoing { show.buttons(isRound: false) }
                    }
                    .padding(.horizontal, 6).padding(.top, 2).spoken(context.attributes.locale, context.attributes.layoutDirection)
                }
            } compactLeading: { show.symbol.padding(.leading, 3) } compactTrailing: {
                show.amount.font(.footnote.weight(.semibold)).foregroundStyle(show.color).frame(maxWidth: 48)
            } minimal: {
                if context.state.phase == .running, context.state.estimate == nil { ProgressView(value: context.state.part).progressViewStyle(.circular).tint(show.color) } else { show.symbol }
            }
            .keylineTint(show.color)
        }
    }
}

struct ProgressCard: View {
    let show: ProgressShow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                show.tile(48)
                show.texts
                Spacer(minLength: 0)
                if show.isGoing { show.buttons(isRound: true) }
            }
            if show.isGoing { HStack(spacing: 12) { show.bar; show.amount.font(.footnote.weight(.semibold)) } }
        }
        .activityCard().spoken(show.attributes.locale, show.attributes.layoutDirection)
    }
}

/// The parts that both places share.
struct ProgressShow {
    let attributes: ProgressAttributes, state: ProgressAttributes.ContentState, isStale: Bool

    var look: ActivityLook { ActivityLook(accent: attributes.accent) }
    /// Whether there is something to stop.
    var isGoing: Bool { state.phase == .running || state.phase == .paused }
    /// Only trouble has a color of its own.
    var color: Color { state.phase == .failed ? .orange : look.color }

    private var name: String {
        switch state.phase {
        case .done: "checkmark"
        case .failed: "exclamationmark"
        case .paused: "pause.fill"
        default: attributes.kind == .download ? "arrow.down" : "waveform"
        }
    }

    var symbol: some View { Image(systemName: name).fontWeight(.semibold).foregroundStyle(color).accessibilityHidden(true) }

    @ViewBuilder func tile(_ size: CGFloat) -> some View {
        if let picture = attributes.picture { RecorderTile(picture: picture, size: size) }
        else { SolidTile(symbol: name, look: state.phase == .failed ? ActivityLook(accent: "FF9F0A") : look, size: size) }
    }

    var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Group {
                if isStale, state.phase == .running || state.phase == .preparing { Text("Open the app to continue") }
                else if let amount = state.amount, state.estimate == nil, isGoing { Text(verbatim: "\(state.detail), \(amount)") }
                else { Text(state.detail) }
            }
            .font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    /// The percentage while the app reports it, otherwise about how long it still takes.
    @ViewBuilder var amount: some View {
        if isGoing, !isStale {
            if let end = state.estimate?.upperBound, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).multilineTextAlignment(.trailing).frame(maxWidth: 66, alignment: .trailing)
            } else if state.estimate == nil { Text(state.part, format: .percent.precision(.fractionLength(0))).monospacedDigit().lineLimit(1).fixedSize() }
        }
    }

    @ViewBuilder var bar: some View {
        if isGoing {
            if let estimate = state.estimate { ProgressView(timerInterval: estimate, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }.tint(color) }
            else { ProgressView(value: state.part).tint(color) }
        }
    }

    func buttons(isRound: Bool) -> some View {
        HStack(spacing: 10) {
            if attributes.kind == .download {
                let isPaused = state.phase == .paused
                ActivityButton(title: isPaused ? "Resume" : "Pause", symbol: isPaused ? "play.fill" : "pause.fill", isRound: isRound, height: 36, action: PauseDownloadIntent())
                ActivityButton(title: "Stop", symbol: "xmark", isRound: isRound, height: 36, action: StopDownloadIntent())
            } else { ActivityButton(title: "Stop copying", symbol: "stop.fill", isRound: isRound, height: 36, action: StopCopyIntent()) }
        }
    }
}
