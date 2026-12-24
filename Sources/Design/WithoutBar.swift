import SwiftUI

extension View {
    /// For Home, which has a header of its own. iOS sometimes leaves the bar of the page before behind, with a back button that leads nowhere
    /// and an empty piece of glass. Hiding it in SwiftUI doesn't help then, because SwiftUI believes it is hidden already.
    func withoutNavigationBar() -> some View {
        toolbar(.hidden, for: .navigationBar).background { BarRemover().allowsHitTesting(false).accessibilityHidden(true) }
    }
}

private struct BarRemover: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Watcher { Watcher() }
    func updateUIViewController(_ watcher: Watcher, context: Context) { watcher.check() }

    final class Watcher: UIViewController {
        private var isWaiting = false

        override func loadView() { view = UIView(); view.isUserInteractionEnabled = false }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            check()
            #if DEBUG
            // Puts a bar there, to see that it goes away again.
            if ProcessInfo.processInfo.environment["LEFTOVER_BAR"] != nil {
                Task { [weak self] in try? await Task.sleep(for: .seconds(3)); print("LEFTOVER_BAR shown"); self?.navigationController?.setNavigationBarHidden(false, animated: false) }
            }
            #endif
        }
        /// A bar that appears takes its place from the page, so this is called for each one.
        override func viewSafeAreaInsetsDidChange() { super.viewSafeAreaInsetsDidChange(); check() }

        /// Looks a moment later, when iOS is done with what it is doing, and never while pages are moving.
        func check() {
            guard !isWaiting else { return }
            isWaiting = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                isWaiting = false
                guard let bars = navigationController, !bars.isNavigationBarHidden || !bars.navigationBar.isHidden, isOnTop(of: bars) else { return }
                if let moving = bars.transitionCoordinator { moving.animate(alongsideTransition: nil) { [weak self] _ in self?.check() }; return }
                PlaudLog.write("a leftover bar on Home was removed")
                // Told twice, because iOS ignores it when it already counts the bar as hidden.
                if bars.isNavigationBarHidden { bars.setNavigationBarHidden(false, animated: false) }
                bars.setNavigationBarHidden(true, animated: false)
            }
        }

        private func isOnTop(of bars: UINavigationController) -> Bool {
            guard viewIfLoaded?.window != nil, let top = bars.topViewController else { return false }
            var one: UIViewController? = self
            while let here = one { if here === top { return true }; one = here.parent }
            return false
        }
    }
}
