import SwiftUI
import WebKit

/// Plaud's own sign-in page. The app reads one cookie after you sign in, and nothing else from the page.
struct PlaudSignIn: View {
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PlaudPage { token in done(token); dismiss() }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Sign in to Plaud").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .interactiveDismissDisabled()
    }

    /// Forgets the sign-in inside this app. Otherwise a refused one would be picked up again at once.
    static func forget() {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records.filter { $0.displayName.hasSuffix("plaud.ai") }) {}
        }
    }
}

private struct PlaudPage: UIViewRepresentable {
    let found: (String) -> Void

    @MainActor
    final class Coordinator: NSObject, WKHTTPCookieStoreObserver, WKUIDelegate {
        var found: ((String) -> Void)?

        func cookiesDidChange(in store: WKHTTPCookieStore) { check(store) }

        func check(_ store: WKHTTPCookieStore) {
            store.getAllCookies { [weak self] cookies in
                guard let self, let token = cookies.first(where: { $0.name == "pld_ut" && ($0.domain == "plaud.ai" || $0.domain.hasSuffix(".plaud.ai")) && !$0.value.isEmpty })?.value else { return }
                let report = self.found
                self.found = nil
                report?(token)
            }
        }

        /// Signing in with Google or Apple opens a second window, which has to stay linked to the first.
        func webView(_ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            let popup = WKWebView(frame: web.bounds, configuration: configuration)
            popup.customUserAgent = web.customUserAgent
            popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            popup.uiDelegate = self
            web.addSubview(popup)
            return popup
        }

        func webViewDidClose(_ web: WKWebView) { web.removeFromSuperview() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.preferences.javaScriptCanOpenWindowsAutomatically = true
        let web = WKWebView(frame: .zero, configuration: settings)
        web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
        web.uiDelegate = context.coordinator
        context.coordinator.found = found
        let cookies = settings.websiteDataStore.httpCookieStore
        cookies.add(context.coordinator)
        context.coordinator.check(cookies)
        web.load(URLRequest(url: URL(string: "https://web.plaud.ai/")!))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
}
