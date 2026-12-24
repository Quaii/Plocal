import ActivityKit
import AppIntents
import Foundation
import SwiftUI

/// A download or a copy that is running, for the Lock Screen and the Dynamic Island.
struct ProgressAttributes: ActivityAttributes {
    enum Kind: String, Codable { case download, copy }
    enum Phase: String, Codable { case running, paused, preparing, done, failed }

    struct ContentState: Codable, Hashable {
        /// All texts are already in the language of the app.
        var title: String, detail: String
        var part: Double
        var phase = Phase.running
        /// For example 210 of 652 MB.
        var amount: String?
        /// iOS pauses the app while it is away, so nothing reports how far it is. This is worked out from the measured speed instead.
        var estimate: ClosedRange<Date>?
    }

    let kind: Kind
    /// The picture of the recorder that is copied from, in the widget's asset catalog.
    var picture: String?
    /// The language chosen in the app. Empty means the iPhone's.
    var language = ""
    /// The accent color, as in ActivityLook. Optional for displays from an older version.
    var accent: String?
    var locale: Locale { language.isEmpty ? .autoupdatingCurrent : Locale(identifier: language) }
    var layoutDirection: LayoutDirection { .reading(language) }
}

/// What the buttons of a download or a copy do. iOS runs them inside the app, which fills these in when it starts.
@MainActor
enum ProgressControls {
    static var togglePause: () -> Void = {}
    static var stopDownload: () -> Void = {}
    static var stopCopy: () -> Void = {}
}

struct PauseDownloadIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume download"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { ProgressControls.togglePause(); return .result() }
}

struct StopDownloadIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop download"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { ProgressControls.stopDownload(); return .result() }
}

struct StopCopyIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop copying"
    static let isDiscoverable = false
    @MainActor func perform() async throws -> some IntentResult { ProgressControls.stopCopy(); return .result() }
}
