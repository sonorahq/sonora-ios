import SwiftUI
import UIKit

/// Hosts the pages under the bar and the player, so that the whole of them can step back as one
/// layer. SwiftUI never hears of it, which keeps their safe areas and with them their layout.
struct Underlay<Content: View>: UIViewControllerRepresentable {
    /// Whether the pages are light or dark, whatever lies over them.
    let style: UIUserInterfaceStyle
    @ViewBuilder let content: Content

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.legibilityWeight) private var weight
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var still

    private var outside: Outside {
        Outside(phase: phase, type: type, weight: weight, contrast: contrast, still: still)
    }

    func makeUIViewController(context: Context) -> UnderlayController {
        let props = StageProps(app, outside)
        let host = UIHostingController(rootView: Hosted(props: props) { content.modifier(Beneath()) })
        // The keyboard lies over the pages and moves nothing.
        host.safeAreaRegions = .container
        let under = UnderlayController(props: props, hosting: host)
        app.shell.motion.pages = under.pages
        under.overrideUserInterfaceStyle = style
        return under
    }

    func updateUIViewController(_ under: UnderlayController, context: Context) {
        under.props.take(outside)
        if under.overrideUserInterfaceStyle != style { under.overrideUserInterfaceStyle = style }
    }
}

/// Tells the pages whether the player hides them.
private struct Beneath: ViewModifier {
    @Environment(Shell.self) private var shell

    func body(content: Content) -> some View { content.environment(\.unseen, shell.covered) }
}

final class UnderlayController: UIViewController {
    let props: StageProps
    let pages = PagesView()

    init(props: StageProps, hosting: UIViewController) {
        self.props = props
        super.init(nibName: nil, bundle: nil)
        addChild(hosting)
        hosting.view.backgroundColor = .clear
        pages.insertSubview(hosting.view, at: 0)
        pages.hosted = hosting.view
        hosting.didMove(toParent: self)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() { view = pages }
}

/// The pages with the dark that falls on them and the round corners of the sheet they are while they
/// stand back. The corners are black pieces laid on top, since cutting the pages round would have
/// the whole screen drawn twice.
final class PagesView: UIView {
    let shade = UIView()
    let corners = CALayer()
    fileprivate weak var hosted: UIView?

    init() {
        super.init(frame: .zero)
        shade.backgroundColor = .black
        shade.isUserInteractionEnabled = false
        shade.alpha = 0
        addSubview(shade)
        corners.opacity = 0
        corners.zPosition = 1
        layer.addSublayer(corners)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        hosted?.frame = bounds
        // A little past the edges, where a scaled edge would let a line of the page through.
        shade.frame = bounds.insetBy(dx: -1, dy: -1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        corners.frame = shade.frame
        let radius: CGFloat = safeAreaInsets.top > 30 ? 55 : 14
        let cut = Self.corner(radius)
        corners.contents = cut.cgImage
        corners.contentsScale = cut.scale
        corners.contentsCenter = CGRect(x: 0.5, y: 0.5, width: 0, height: 0)
        CATransaction.commit()
    }

    /// A black square with a round hole that reaches its edges. Its middle is stretched over the page.
    private static func corner(_ radius: CGFloat) -> UIImage {
        // The smooth corners the system draws take about one and a half times their radius.
        let side = (radius * 1.6).rounded(.up) * 2
        let area = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: area.size).image { context in
            UIColor.black.setFill()
            context.fill(area)
            context.cgContext.setBlendMode(.clear)
            UIBezierPath(roundedRect: area.insetBy(dx: 1, dy: 1), cornerRadius: radius).fill(with: .clear, alpha: 1)
        }
    }
}
