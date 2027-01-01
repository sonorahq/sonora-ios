import SafariServices
import SwiftUI
import WebKit

/// A service's page inside a sheet, with a word where it could not load.
///
/// The web view forgets everything when it closes. Given a cookie sign-in, `done` gets the
/// `Cookie` header the provider signs in with, once the cookies for the service's domain carry
/// one of the proof names.
struct WebPage: View {
    let address: String
    var web: WebSignIn?
    /// What runs before the scripts of every page it loads.
    var script: String?
    var done: (String) -> Void = { _ in }

    @Environment(\.sheetRoute) private var route
    @State private var state = WebState()

    var body: some View {
        ZStack {
            WebSurface(address: address, web: web, script: script, turns: route == nil, state: state, done: done)
                .opacity(state.phase == .shown ? 1 : 0)
            switch state.phase {
            case .loading: Waiting()
            case .failed:
                Notice(
                    icon: "wifi-off", title: Words.pageFailed,
                    action: (Words.troubleRetry, { state.reload() }))
            case .shown: EmptyView()
            }
        }
        .animation(.easeOut(duration: 0.25), value: state.phase)
    }
}

/// How far a sheet's web page is.
@MainActor
@Observable
private final class WebState {
    enum Phase: Equatable {
        case loading
        case shown
        case failed
    }

    var phase = Phase.loading
    @ObservationIgnored var load: () -> Void = {}

    func reload() {
        phase = .loading
        load()
    }
}

private struct WebSurface: UIViewRepresentable {
    let address: String
    let web: WebSignIn?
    let script: String?
    /// Whether a swipe from the edge turns the pages of the site, where it cannot leave the page.
    let turns: Bool
    let state: WebState
    let done: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(web: web, state: state, done: done)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let web, let style = web.style {
            configuration.userContentController.addUserScript(
                WKUserScript(
                    source: Self.styling(style, domain: web.domain), injectionTime: .atDocumentStart,
                    forMainFrameOnly: true))
        }
        if let script {
            configuration.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        // An agent that names a Mac goes with the desktop site, where WebKit names a Mac as its platform too.
        // Without it the page finds a phone behind the agent, and an anti-bot check may refuse that.
        if web?.agent?.contains("Macintosh") == true {
            configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = web?.agent
        view.isOpaque = false
        view.backgroundColor = UIColor(Theme.surface)
        view.allowsBackForwardNavigationGestures = turns
        let coordinator = context.coordinator
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        coordinator.view = view
        if web != nil { configuration.websiteDataStore.httpCookieStore.add(coordinator) }
        // Some providers name their page as one types it, without the scheme.
        let address = address.contains("://") ? address : "https://\(address)"
        state.load = { [weak view] in
            if let url = URL(string: address) { view?.load(URLRequest(url: url)) }
        }
        state.load()
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    /// The script that lays the provider's sign-in style over pages of its own domain only.
    private static func styling(_ style: String, domain: String) -> String {
        let host = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        let quoted = { (text: String) -> String in
            let data = try? JSONSerialization.data(withJSONObject: [text])
            let list = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
            return String(list.dropFirst().dropLast())
        }
        return """
            (() => {
              const host = \(quoted(host));
              if (location.hostname !== host && !location.hostname.endsWith('.' + host)) return;
              const style = document.createElement('style');
              style.textContent = \(quoted(style));
              const place = () => (document.head ?? document.documentElement).append(style);
              if (document.documentElement) place(); else document.addEventListener('readystatechange', place, { once: true });
            })();
            """
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        private let web: WebSignIn?
        private let state: WebState
        private let done: (String) -> Void
        private var finished = false
        weak var view: WKWebView?

        init(web: WebSignIn?, state: WebState, done: @escaping (String) -> Void) {
            self.web = web
            self.state = state
            self.done = done
        }

        func cookiesDidChange(in store: WKHTTPCookieStore) {
            check(store)
        }

        func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
            // A page may keep loading for long after it can be read, and is bare right after it
            // starts.
            guard view === self.view else { return }
            Task { [state] in
                try? await Task.sleep(for: .seconds(3))
                if state.phase == .loading { state.phase = .shown }
            }
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            if view === self.view { state.phase = .shown }
            check(view.configuration.websiteDataStore.httpCookieStore)
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // A page that moves on before it loaded reports the first address as cancelled, and
            // WebKit has a code of its own for a load a policy cut short.
            let code = (error as NSError).code
            guard view === self.view, state.phase == .loading, code != NSURLErrorCancelled, code != 102 else { return }
            state.phase = .failed
        }

        /// Opens the window a page asks for, such as another company's sign-in, over the page that
        /// asked, which can then still talk to it.
        func webView(
            _ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            let window = WKWebView(frame: view.bounds, configuration: configuration)
            window.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.customUserAgent = view.customUserAgent
            window.navigationDelegate = self
            window.uiDelegate = self
            view.addSubview(window)
            return window
        }

        func webViewDidClose(_ view: WKWebView) {
            if view !== self.view { view.removeFromSuperview() }
        }

        /// Reads the cookies a browser would send to the service's domain and finishes once one
        /// of the proof cookies has a value.
        private func check(_ store: WKHTTPCookieStore) {
            guard let web, !finished else { return }
            store.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                let domain = Self.bare(web.domain)
                let sent = cookies.filter { cookie in
                    let stored = Self.bare(cookie.domain)
                    return stored == domain || stored.hasSuffix("." + domain)
                }
                let proven = sent.contains { cookie in
                    web.proof.contains(cookie.name) && !cookie.value.trimmingCharacters(in: .whitespaces).isEmpty
                }
                guard proven else { return }
                self.finished = true
                self.view?.stopLoading()
                self.done(sent.map { "\($0.name)=\($0.value)" }.joined(separator: "; "))
            }
        }

        private static func bare(_ domain: String) -> String {
            domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        }
    }
}

/// Shows `address` in the system's browser over the view it stands behind, for a sign-in a service
/// finishes on its own site. The app stays in front, so the core can wait on the phone for the
/// browser to be sent back to it. Google and passkeys work here, which they refuse to do in a
/// plain web view. The browser closes with its own button, so it is not a sheet of SwiftUI's:
/// that button would take the sheet below down with it.
struct Browser: UIViewControllerRepresentable {
    @Binding var address: String?

    /// Drops the cookies of a finished sign-in, so the next one can be of another account.
    static func forget() {
        SFSafariViewController.DataStore.default.clearWebsiteData()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        context.coordinator.closed = { address = nil }
        context.coordinator.show(address, over: host)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency SFSafariViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
        var closed: () -> Void = {}
        private weak var page: SFSafariViewController?

        func show(_ address: String?, over host: UIViewController) {
            guard let address else {
                page?.dismiss(animated: true)
                page = nil
                return
            }
            // The browser throws on anything but a web address.
            guard page == nil, let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased())
            else { return }
            let page = SFSafariViewController(url: url)
            page.dismissButtonStyle = .close
            page.modalPresentationStyle = .pageSheet
            page.delegate = self
            page.presentationController?.delegate = self
            self.page = page
            // The host is not in a window yet while the view it belongs to is being built.
            DispatchQueue.main.async { host.present(page, animated: true) }
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            page = nil
            closed()
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            page = nil
            closed()
        }
    }
}

/// Keeps the app running for the half minute the system grants after the listener leaves it, as
/// for a code in the mail. A sign-in that waits for the browser would stop with the app.
private struct StaysAwake: ViewModifier {
    let active: Bool
    @Environment(\.scenePhase) private var phase
    @State private var grant = UIBackgroundTaskIdentifier.invalid

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, phase in
                switch phase {
                case .background where active: hold()
                case .active: release()
                default: break
                }
            }
            .onDisappear(perform: release)
    }

    private func hold() {
        guard grant == .invalid else { return }
        grant = UIApplication.shared.beginBackgroundTask(withName: "sign-in") { release() }
    }

    private func release() {
        guard grant != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grant)
        grant = .invalid
    }
}

extension View {
    /// Asks the system for more time in the background while `active`.
    func staysAwake(_ active: Bool) -> some View {
        modifier(StaysAwake(active: active))
    }
}
