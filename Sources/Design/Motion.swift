import SwiftUI

// How things move in the app. Every animation is one of these, so everything moves alike.

extension Animation {
    /// Answers a touch: a tick, a choice, a row that comes or goes.
    static var quick: Animation { .snappy(duration: 0.28) }
    /// Something travels or changes its shape: panels, the side panel, pills that grow.
    static var move: Animation { Motion.isReduced ? .fade : .spring(duration: 0.42, bounce: 0.14) }
    /// Content is replaced where it stands.
    static var fade: Animation { .smooth(duration: 0.3) }
    /// Follows a value that is reported in steps, such as progress.
    static var steady: Animation { .linear(duration: 0.3) }
}

extension AnyTransition {
    /// One text or picture gives way to another in the same place.
    static var swap: AnyTransition { Motion.isReduced ? .opacity : AnyTransition(.blurReplace) }
    /// A panel grows out of the button that opened it.
    static func unfold(from anchor: UnitPoint) -> AnyTransition { Motion.isReduced ? .opacity : .scale(scale: 0.5, anchor: anchor).combined(with: .opacity) }
    /// Something new rises into its place.
    static var rise: AnyTransition { Motion.isReduced ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 18)), removal: .opacity) }
}

private enum Motion {
    static var isReduced: Bool {
        #if os(iOS)
        UIAccessibility.isReduceMotionEnabled
        #else
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }
}

/// Cards give way a little under the finger.
struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.quick, value: configuration.isPressed)
    }
}
