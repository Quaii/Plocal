import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LocalPlaudWidgets: WidgetBundle { var body: some Widget { RecordingWidget(); ProgressWidget() } }

/// The running recording on the Lock Screen and in the Dynamic Island.
struct RecordingWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            RecordingCard(show: RecordingShow(context.attributes, context.state, isStale: context.isStale))
                .activityBackgroundTint(.black.opacity(0.85)).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let show = RecordingShow(context.attributes, context.state, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { show.tile(44).padding(.leading, 6).padding(.top, 6) }
                DynamicIslandExpandedRegion(.center, priority: 1) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: show.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        show.status.font(.footnote)
                    }
                    // iOS makes both sides equally wide, which would leave a gap after the picture.
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, -18).padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingTime(live: show.live).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .multilineTextAlignment(.trailing).frame(width: show.live.elapsed >= 3600 ? 96 : 72, height: 44, alignment: .trailing).padding(.trailing, 6).padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if show.hasButtons { show.buttons(isRound: false).padding(.horizontal, 6).padding(.top, 6).spoken(context.attributes.locale, context.attributes.layoutDirection) }
                }
            } compactLeading: { show.symbol.padding(.leading, 3) } compactTrailing: {
                // The counting text claims all the width it can get, so it needs a limit.
                RecordingTime(live: show.live).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(show.live.isPaused || !show.live.inRange ? AnyShapeStyle(.secondary) : AnyShapeStyle(show.look.color))
                    .multilineTextAlignment(.trailing).frame(maxWidth: show.live.elapsed >= 3600 ? 56 : 42)
            } minimal: { show.symbol }
            .keylineTint(show.look.color)
        }
    }
}

struct RecordingCard: View {
    let show: RecordingShow

    var body: some View {
        HStack(spacing: 14) {
            show.tile(56)
            VStack(alignment: .leading, spacing: 1) {
                RecordingTime(live: show.live).font(.title.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                show.status.font(.footnote.weight(.medium))
            }
            Spacer(minLength: 0)
            if show.hasButtons { show.buttons(isRound: true) }
        }
        .activityCard().spoken(show.attributes.locale, show.attributes.layoutDirection)
    }
}

/// The parts that both places share.
struct RecordingShow {
    let attributes: RecordingAttributes, live: LiveRecording

    /// Only what can honestly be shown. When the app hasn't been heard of for long, the recording counts as out of sight.
    init(_ attributes: RecordingAttributes, _ state: LiveRecording, isStale: Bool) {
        self.attributes = attributes
        var live = state
        if isStale { live.inRange = false }
        self.live = live
    }

    var look: ActivityLook { ActivityLook(accent: attributes.accent) }
    var name: String { attributes.recorder }
    var hasButtons: Bool { live.inRange && attributes.hasButtons }
    private var isPhone: Bool { attributes.isPhone == true }

    @ViewBuilder func tile(_ size: CGFloat) -> some View {
        if isPhone { SolidTile(symbol: "mic.fill", look: look, size: size) } else { RecorderTile(picture: attributes.picture, size: size) }
    }

    /// The app's mark while it records.
    @ViewBuilder var symbol: some View {
        if !live.inRange { Image(systemName: "mic.slash.fill").foregroundStyle(.secondary).accessibilityLabel("Not connected") }
        else if live.isPaused { Image(systemName: "pause.fill").foregroundStyle(look.color).accessibilityLabel("Recording paused") }
        else { SoundMark(sound: look.color, letter: .white, size: 19).accessibilityHidden(false).accessibilityLabel("Recording") }
    }

    var status: some View {
        HStack(spacing: 6) {
            Circle().fill(live.inRange && !live.isPaused ? look.color : .gray).frame(width: 7, height: 7).accessibilityHidden(true)
            Group { if attributes.isTest { Text("Test") } else if !live.inRange { Text("Not connected") } else if live.isPaused { Text("Paused") } else { Text("Recording") } }.foregroundStyle(.secondary)
            MarkCount(live: live).padding(.leading, 3)
        }
        .lineLimit(1).minimumScaleFactor(0.8).spoken(attributes.locale, attributes.layoutDirection)
    }

    func buttons(isRound: Bool) -> some View {
        HStack(spacing: 10) {
            let title: LocalizedStringKey = live.isPaused ? "Resume" : "Pause", symbol = live.isPaused ? "play.fill" : "pause.fill"
            if isPhone {
                ActivityButton(title: title, symbol: symbol, isRound: isRound, action: PausePhoneRecordingIntent())
                ActivityButton(title: "Stop", symbol: "stop.fill", look: look, isRound: isRound, action: StopPhoneRecordingIntent())
            } else {
                ActivityButton(title: title, symbol: symbol, isRound: isRound, action: PauseRecordingIntent())
                ActivityButton(title: "Stop", symbol: "stop.fill", look: look, isRound: isRound, action: StopRecordingIntent())
            }
        }
    }
}
