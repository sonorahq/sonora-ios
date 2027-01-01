import SwiftUI

/// Shows the listener the page a service wants a person to get past, such as a captcha, before it takes a comment
/// or a like. The core's call waits meanwhile and goes on with the cookies the page left.
@MainActor
final class CheckHost {
    /// How often a page on screen is asked whether the call behind it gave up.
    private static let beat = Duration.seconds(1)

    private let core: Sonora

    init(core: Sonora) {
        self.core = core
    }

    /// Runs for the life of the app and sleeps in the core until a check is asked for.
    func run() async {
        while !Task.isCancelled {
            await core.checkAsked()
            guard let check = core.checkWanted() else { continue }
            core.checkAnswer(cookies: await answer(to: check))
        }
    }

    /// The cookies the page left, or nil when it was closed before that.
    private func answer(to check: BrowserCheck) async -> String? {
        guard let top = await Self.top() else { return nil }
        return await withCheckedContinuation { waiting in
            let page = CheckController(check: check) { waiting.resume(returning: $0) }
            top.present(page, animated: true)
            // What refuses to present it never lets it disappear either.
            if page.presentingViewController == nil { page.finish(nil) }
            Task { [core, weak page] in
                while let open = page, !open.answered {
                    if core.checkOver() { open.finish(nil) }
                    try? await Task.sleep(for: Self.beat)
                }
            }
        }
    }

    /// The controller of the sheet on top, or of the app itself. One that is on its way in or out is waited for,
    /// since nothing can be presented over it.
    private static func top() async -> UIViewController? {
        for _ in 0..<20 {
            let window = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)
            guard var top = window?.rootViewController else { return nil }
            while let next = top.presentedViewController { top = next }
            if !top.isBeingPresented, !top.isBeingDismissed { return top }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
}

/// The sheet with the page. It answers once, with nil when it leaves the screen in any other way.
private final class CheckController: UIHostingController<AnyView> {
    private var answer: ((String?) -> Void)?
    var answered: Bool { answer == nil }

    init(check: BrowserCheck, answer: @escaping (String?) -> Void) {
        self.answer = answer
        super.init(rootView: AnyView(EmptyView()))
        rootView = AnyView(
            SheetPage(title: Words.challengeWindowTitle(provider: check.service), tall: true, close: { [weak self] in self?.finish(nil) }) {
                WebPage(address: check.web.url, web: check.web, script: check.script) { [weak self] in self?.finish($0) }
            }
            .font(.inter(16))
            .tint(Theme.title))
    }

    @available(*, unavailable)
    required dynamic init?(coder: NSCoder) { fatalError() }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        finish(nil)
    }

    func finish(_ cookies: String?) {
        guard let answer else { return }
        self.answer = nil
        answer(cookies)
        if presentingViewController != nil, !isBeingDismissed { dismiss(animated: true) }
    }
}
