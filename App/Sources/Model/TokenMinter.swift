import UIKit
import WebKit

/// Mints YouTube's proof-of-origin tokens in a hidden web view, the way the desktop app does in a
/// hidden window. YouTube refuses some streams without a token only a real browser engine can
/// produce. The core says when its YouTube client waits for one, a page on youtube.com mints it
/// and leaves it in a cookie, and the core files what this reads there.
@MainActor
final class TokenMinter {
    /// How long a fresh page gets to attest and mint, and how long an attested one gets per ask.
    private static let patience: TimeInterval = 45
    private static let answer: TimeInterval = 10
    /// How long a fresh page may keep answering that it is not ready. A slow phone attests
    /// slower than the page's own patience allows for.
    private static let warmup: TimeInterval = 150
    /// How long a page stays open after its last answer, for a skip or two that ask again.
    private static let linger: TimeInterval = 20

    private let core: Sonora
    private var page: WKWebView?
    private var warm = false
    private var asked: (ask: MintAsk, at: Date)?
    private var used = Date()
    private var opened = Date()

    init(core: Sonora) {
        self.core = core
    }

    /// Runs for the life of the app. It sleeps in the core until a token is asked for, then steps
    /// ten times a second while a page is open.
    func run() async {
        while !Task.isCancelled {
            if page == nil {
                await core.mintAsked()
            } else {
                try? await Task.sleep(for: .milliseconds(100))
            }
            await step()
        }
    }

    private func step() async {
        guard let page else {
            open()
            return
        }
        guard let asked else {
            next(page)
            return
        }
        let cookies = (try? await page.evaluateJavaScript("document.cookie")) as? String ?? ""
        switch core.mintAnswer(binding: asked.ask.binding, cookies: cookies) {
        case .minted:
            warm = true
            self.asked = nil
            used = Date()
        case .notReady:
            guard !warm, Date().timeIntervalSince(opened) < Self.warmup else {
                close(failed: true, why: "the minting client never became ready")
                return
            }
            _ = try? await page.evaluateJavaScript(asked.ask.again)
            self.asked = (asked.ask, Date())
        case .failed:
            close(failed: true, why: nil)
        case .waiting:
            let limit = warm ? Self.answer : Self.patience
            if Date().timeIntervalSince(asked.at) > limit {
                close(failed: true, why: "the minting page did not answer in \(Int(limit)) s")
            }
        }
    }

    /// Opens a page for whatever the client waits on.
    private func open() {
        guard let ask = core.mintWanted(), let url = URL(string: ask.url) else { return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        // The desktop app mints on the desktop page, so the phone asks for the same one.
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.addUserScript(
            WKUserScript(source: core.mintScript(), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 300), configuration: configuration)
        // A view outside any window has its scripts throttled, so it sits in the window where
        // nobody can see or touch it.
        view.alpha = 0.011
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        guard let window = Self.window else {
            core.mintClosed(failed: true, why: "the app has no window to mint in")
            return
        }
        window.insertSubview(view, at: 0)
        view.load(URLRequest(url: url))
        page = view
        warm = false
        asked = (ask, Date())
        used = Date()
        opened = Date()
    }

    /// Hands an attested page the next ask, or closes it once nothing asked for a while.
    private func next(_ page: WKWebView) {
        if Date().timeIntervalSince(used) > Self.linger {
            close(failed: false, why: nil)
            return
        }
        guard let ask = core.mintWanted() else { return }
        page.evaluateJavaScript(ask.call)
        asked = (ask, Date())
    }

    private func close(failed: Bool, why: String?) {
        page?.stopLoading()
        page?.removeFromSuperview()
        page = nil
        asked = nil
        warm = false
        core.mintClosed(failed: failed, why: why)
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
}
