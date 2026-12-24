import SwiftData
import SwiftUI

/// The pages that open from Home and from the sidebar. Notes and settings have values of their own.
enum AppPage: Hashable {
    case tasks, trash, chats
    /// The notes in a folder, or all of them.
    case notes(folder: String?)
    case ask(AskStart)
}

/// How Ask begins.
enum AskStart: Hashable { case idle, typing, question(String), chat(UUID) }

/// Home with the sidebar behind its leading edge. Pulling Home aside uncovers the sidebar.
struct Shell: View {
    @Environment(\.modelContext) private var context
    @Environment(\.layoutDirection) private var direction
    @Environment(Notifications.self) private var notifications
    @State private var path = NavigationPath()
    @State private var isOpen = false
    /// How far a finger has pulled Home from where it rests.
    @State private var pulled: CGFloat = 0
    @State private var screen: CGFloat = 390

    private var width: CGFloat { min(340, screen * 0.84) }
    private var shift: CGFloat { min(max((isOpen ? width : 0) + pulled, 0), width) }
    private var part: CGFloat { shift / width }
    private var side: CGFloat { direction == .rightToLeft ? -1 : 1 }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.homePage.ignoresSafeArea()
            Sidebar(isOpen: isOpen, go: go).frame(width: width)
                .offset(x: (part - 1) * 60) // iOS mirrors shifts by itself where text is read from right to left.
                .accessibilityHidden(!isOpen)
            HomeView(path: $path) { move(open: true) }
                // Pages with a text field make room for the keyboard themselves. When Home did so too, Ask never stopped laying itself out.
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .overlay { cover }
                .clipShape(PageShape(radius: 44 * min(part * 4, 1)))
                .offset(x: shift)
                .accessibilityHidden(isOpen)
        }
        .background { SidebarSwipe(isOpen: isOpen, isEnabled: path.isEmpty, side: side) { pulled = $0 } ended: { distance, speed in
            move(open: (isOpen ? width : 0) + distance + speed * 0.15 > width / 2)
        } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screen = $0 }
        .haptic(.impact(weight: .light), trigger: isOpen)
        .onChange(of: notifications.target, initial: true) { openTarget() }
    }

    /// Dims Home and lets a tap bring it back.
    @ViewBuilder private var cover: some View {
        if part > 0 {
            PageShape(radius: 44 * min(part * 4, 1)).fill(Color.primary.opacity(0.07 * part))
                .overlay { PageShape(radius: 44 * min(part * 4, 1)).stroke(Color.primary.opacity(0.12), lineWidth: 1) }
                .contentShape(.rect).onTapGesture { move(open: false) }
        }
    }

    private func move(open: Bool) { withAnimation(.move) { isOpen = open; pulled = 0 } }

    /// Puts the page in place without a second animation, then slides it in front.
    private func go(_ page: any Hashable) {
        var new = NavigationPath()
        new.append(page)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { path = new }
        move(open: false)
    }

    /// Shows what a tapped notification is about.
    private func openTarget() {
        guard let target = notifications.target else { return }
        notifications.target = nil
        switch target {
        case .tasks: go(AppPage.tasks)
        case .note(let key):
            let found = try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.key == key && !$0.isTrashed })).first
            if let found { go(found) }
        }
    }
}

/// The whole screen with rounded corners. It reaches past the view's own frame, which ends at the safe area.
private struct PageShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat { get { radius } set { radius = newValue } }

    func path(in rect: CGRect) -> Path {
        let insets = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets ?? .zero
        let full = CGRect(x: rect.minX, y: rect.minY - insets.top, width: rect.width, height: rect.height + insets.top + insets.bottom)
        return Path(roundedRect: full, cornerRadius: radius, style: .continuous)
    }
}

/// Listens for a swipe from the edge of the screen, and for one that closes the sidebar again.
/// A UIKit gesture is used because it wins over scrolling and over the calendar's own swipes. iOS's own edge gesture
/// only hears swipes from the outermost few points, which is too little for the only way into the sidebar.
private struct SidebarSwipe: UIViewRepresentable {
    let isOpen: Bool, isEnabled: Bool, side: CGFloat
    let moved: (CGFloat) -> Void
    let ended: (_ distance: CGFloat, _ speed: CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.entered = { [weak coordinator = context.coordinator] in coordinator?.listen(in: $0) }
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) { context.coordinator.swipe = self; context.coordinator.update() }
    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) { coordinator.listen(in: nil) }

    final class Anchor: UIView {
        var entered: (UIWindow?) -> Void = { _ in }
        override func didMoveToWindow() { super.didMoveToWindow(); entered(window) }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var swipe: SidebarSwipe
        private static let strip: CGFloat = 28
        private let opening = UIPanGestureRecognizer(), closing = UIPanGestureRecognizer()

        init(_ swipe: SidebarSwipe) {
            self.swipe = swipe
            super.init()
            for gesture in [opening, closing] { gesture.addTarget(self, action: #selector(pan)); gesture.delegate = self; gesture.maximumNumberOfTouches = 1 }
            update()
        }

        func listen(in window: UIWindow?) {
            for gesture in [opening, closing] { gesture.view?.removeGestureRecognizer(gesture); window?.addGestureRecognizer(gesture) }
        }

        func update() {
            // Changing this during a swipe would cancel it, and the sidebar only changes when a swipe is over.
            if opening.isEnabled != (swipe.isEnabled && !swipe.isOpen) { opening.isEnabled.toggle() }
            if closing.isEnabled != swipe.isOpen { closing.isEnabled.toggle() }
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            let distance = gesture.translation(in: gesture.view).x * swipe.side
            switch gesture.state {
            case .changed: swipe.moved(distance)
            case .ended: swipe.ended(distance, gesture.velocity(in: gesture.view).x * swipe.side)
            case .cancelled, .failed: swipe.ended(0, 0)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            // A sheet lies in the same window.
            guard let pan = gesture as? UIPanGestureRecognizer, let window = pan.view as? UIWindow, window.rootViewController?.presentedViewController == nil else { return false }
            let speed = pan.velocity(in: window)
            return speed.x * swipe.side * (pan === closing ? -1 : 1) > 0 && abs(speed.x) > abs(speed.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gesture === opening, let window = gesture.view else { return true }
            let x = touch.location(in: window).x
            return (swipe.side > 0 ? x : window.bounds.width - x) <= Self.strip
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
}
