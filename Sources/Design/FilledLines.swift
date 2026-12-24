import Foundation

extension String {
    /// For text over several lines: every line takes as many words as fit. By itself, iOS moves a word down so that the last line is never
    /// a single word, which leaves a gap in narrow cards. SwiftUI has no switch for that, but iOS takes characters without a width for more text.
    var filled: String { isEmpty ? self : self + String(repeating: "\u{200B}", count: 16) }
}
