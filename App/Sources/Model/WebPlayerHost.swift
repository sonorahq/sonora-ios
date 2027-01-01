import UIKit
import WebKit

/// Holds the hidden web view that plays the Apple Music songs the phone's own player cannot (see
/// `SystemPlayerHost`). Apple's own web player runs in it, signed in as the listener, and the core
/// drives that player with scripts. This only opens the page, runs what the core sends, passes the
/// page's reports back and lends the page the audio output.
///
/// The core calls it from its own threads, one call at a time.
final class WebPlayerHost: WebPlayer, @unchecked Sendable {
    private weak var core: Sonora?
    private let page: Page

    @MainActor
    init(core: Sonora) {
        self.core = core
        page = Page(core: core)
    }

    func openPage(page wanted: WebPlayerPage) {
        DispatchQueue.main.async { [page] in page.open(wanted) }
    }

    func run(script: String) {
        DispatchQueue.main.async { [page] in page.run(script) }
    }

    func closePage() {
        DispatchQueue.main.async { [page] in page.close() }
    }

    func output(needed: AppleOutput) {
        LentOutput.shared.lend(needed)
    }
}

/// The web view itself, on the main actor.
@MainActor
private final class Page: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private weak var core: Sonora?
    private var view: WKWebView?

    init(core: Sonora) {
        self.core = core
    }

    func open(_ page: WebPlayerPage) {
        close()
        guard let url = URL(string: page.url), let window = Self.window else {
            core?.webPlayerLost(why: "the app has no window to open it in")
            return
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // A bare web view leaves Safari out of its name, and Apple's page tells browsers by it.
        configuration.applicationNameForUserAgent =
            "Version/\(UIDevice.current.systemVersion) Mobile/15E148 Safari/604.1"
        let content = configuration.userContentController
        content.add(Relay(self), name: "sonora")
        content.addUserScript(WKUserScript(source: page.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 300), configuration: configuration)
        view.navigationDelegate = self
        // A view outside any window has its scripts throttled, so it sits in the window where
        // nobody can see or touch it.
        view.alpha = 0.011
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        window.insertSubview(view, at: 0)
        self.view = view

        let cookie = HTTPCookie(properties: [
            .name: page.cookie, .value: page.token, .domain: page.cookieDomain, .path: "/", .secure: "TRUE",
            .expires: Date().addingTimeInterval(180 * 24 * 60 * 60),
        ])
        guard let cookie else {
            lose("its cookie could not be made")
            return
        }
        configuration.websiteDataStore.httpCookieStore.setCookie(cookie) { [weak view] in
            view?.load(URLRequest(url: url))
        }
    }

    func run(_ script: String) {
        view?.evaluateJavaScript(script) { _, error in
            if let error { NSLog("the web player refused a call: %@", String(describing: error)) }
        }
    }

    func close() {
        guard let view else { return }
        self.view = nil
        view.navigationDelegate = nil
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.stopLoading()
        view.removeFromSuperview()
    }

    private func lose(_ why: String) {
        close()
        core?.webPlayerLost(why: why)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let text = message.body as? String else { return }
        core?.webPlayerSaid(message: text)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // a page that sends the view on to another address cancels its own load
        guard (error as? URLError)?.code != .cancelled else { return }
        lose(error.localizedDescription)
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        lose("the system ended its process")
    }

    private static var window: UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    /// The content controller keeps its handler alive, and the view the controller. This keeps the
    /// page out of that circle.
    private final class Relay: NSObject, WKScriptMessageHandler {
        private weak var page: Page?

        init(_ page: Page) {
            self.page = page
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            page?.userContentController(controller, didReceive: message)
        }
    }
}
