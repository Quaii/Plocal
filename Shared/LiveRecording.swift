import ActivityKit
import AppIntents
import SwiftUI

/// A recording that is running on the recorder. The app, the Lock Screen and the Dynamic Island all show this.
struct LiveRecording: Codable, Hashable {
    /// When the clock would have started without any pauses.
    var clockStart: Date
    /// How much was recorded when it was paused. Nil while it runs.
    var pausedAfter: Double?
    /// False when the iPhone lost the recorder, which goes on recording by itself.
    var inRange = true
    /// When the recorder says it began.
    var began: Date?
    /// The seconds marked as important. Optional, because a Lock Screen display from an older version doesn't have them.
    var marks: [Double]?

    var isPaused: Bool { pausedAfter != nil }
    var elapsed: Double { pausedAfter ?? max(0, Date.now.timeIntervalSince(clockStart)) }

    mutating func pause() { pausedAfter = elapsed }
    mutating func resume() { clockStart = .now.addingTimeInterval(-elapsed); pausedAfter = nil }
}

struct RecordingAttributes: ActivityAttributes {
    typealias ContentState = LiveRecording
    let recorder: String
    /// The picture of the recorder in the widget's asset catalog.
    let picture: String
    /// The language chosen in the app. Empty means the iPhone's.
    var language = ""
    var hasButtons = true
    var isTest = false
    /// The accent color, as in ActivityLook. Both are optional for displays from an older version.
    var accent: String?
    /// Recorded with the iPhone's own microphone.
    var isPhone: Bool?

    var locale: Locale { language.isEmpty ? .autoupdatingCurrent : Locale(identifier: language) }
    var layoutDirection: LayoutDirection { .reading(language) }
}

/// Counts by itself, so neither the app nor the Lock Screen has to be updated every second.
struct RecordingTime: View {
    let live: LiveRecording

    var body: some View {
        if !live.inRange {
            // Nobody knows whether it is still running, so nothing may count.
            Text(verbatim: "–")
        } else if let paused = live.pausedAfter {
            Text(Duration.seconds(paused), format: .time(pattern: paused >= 3600 ? .hourMinuteSecond : .minuteSecond))
        } else {
            Text(timerInterval: live.clockStart...live.clockStart.addingTimeInterval(86_400), countsDown: false)
        }
    }
}

/// A purple line, as on the recorder's own display, and how many moments were marked.
struct MarkCount: View {
    let live: LiveRecording

    var body: some View {
        if let marks = live.marks, !marks.isEmpty {
            HStack(spacing: 4) {
                Capsule().fill(.purple).frame(width: 3, height: 13)
                Text(marks.count, format: .number).monospacedDigit().contentTransition(.numericText())
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Marked moments").accessibilityValue(marks.count.formatted())
        }
    }
}

/// What the buttons on the Lock Screen do. iOS runs them inside the app, which fills these in when it starts.
@MainActor
enum RecordingControls {
    static var stop: () async -> Void = {}
    static var togglePause: () async -> Void = {}
    static var stopPhone: () -> Void = {}
    static var togglePhonePause: () -> Void = {}
}

struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop recording"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { await RecordingControls.stop(); return .result() }
}

struct PauseRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume recording"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { await RecordingControls.togglePause(); return .result() }
}

struct StopPhoneRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop recording"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { RecordingControls.stopPhone(); return .result() }
}

struct PausePhoneRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume recording"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { RecordingControls.togglePhonePause(); return .result() }
}

// Lets iOS switch the microphone on again from the Lock Screen.
@available(iOS 18, *) extension PausePhoneRecordingIntent: AudioRecordingIntent {}
