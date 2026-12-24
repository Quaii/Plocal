import SwiftUI

/// Whether the app answers touches with a small tap. On unless the user turns it off.
enum Haptics {
    static let key = "haptics"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

extension View {
    /// Like `sensoryFeedback`, but silent when the user has turned it off.
    func haptic<Trigger: Equatable>(_ feedback: SensoryFeedback, trigger: Trigger) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in Haptics.isOn ? feedback : nil }
    }
}
