import Observation
import SwiftUI
import UIKit

/// The first page of a tab with the open pages in a pile over it. Every page is a layer of its own
/// that UIKit moves, so SwiftUI has no part in the motion and no page is evaluated during it.
struct CardPile<Root: View>: View {
    let stack: CardStack
    /// Whether the tab is on screen.
    let shown: Bool
    @ViewBuilder let root: Root

    @Environment(AppModel.self) private var app
    @Environment(\.unseen) private var unseen
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { box in
            let insets = box.safeAreaInsets
            let screen = CardScreen(
                size: CGSize(
                    width: box.size.width + insets.leading + insets.trailing,
                    height: box.size.height + insets.top + insets.bottom),
                top: insets.top, bottom: insets.bottom)
            PileHost(
                app: app, stack: stack, around: Around(screen: screen, shown: shown, unseen: unseen, phase: phase), root: root
            )
            .ignoresSafeArea()
        }
    }
}

/// What the pages of a pile have to know about the app around them.
private struct Around: Equatable {
    var screen = CardScreen()
    var shown = false
    var unseen = false
    var phase = ScenePhase.active
}

/// Hands changes of the surroundings to the pages, each of which reads only what it needs.
@MainActor
@Observable
private final class Surroundings {
    var screen = CardScreen()
    var unseen = false
    var phase = ScenePhase.active
}

private struct PileHost<Root: View>: UIViewControllerRepresentable {
    let app: AppModel
    let stack: CardStack
    let around: Around
    let root: Root

    func makeUIViewController(context: Context) -> Pile {
        let pile = Pile(app: app, stack: stack, root: AnyView(root))
        pile.surround(around)
        return pile
    }

    func updateUIViewController(_ pile: Pile, context: Context) { pile.surround(around) }
}

/// Holds the pages of a tab on top of each other and draws them where their cards stand.
private final class Pile: UIViewController, CardTable {
    private let app: AppModel
    private let stack: CardStack
    private let surroundings = Surroundings()
    private var around = Around()
    private let root: PageLayer
    private var pages: [UUID: PageLayer] = [:]

    init(app: AppModel, stack: CardStack, root content: AnyView) {
        (self.app, self.stack) = (app, stack)
        root = PageLayer(content, card: nil, stack: stack, app: app, surroundings: surroundings)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() { view = PileView() }

    /// Takes in the screen and whether the tab shows. The first call builds the pages.
    func surround(_ next: Around) {
        guard next != around else { return }
        around = next
        if surroundings.screen != next.screen { surroundings.screen = next.screen }
        if surroundings.unseen != (next.unseen || !next.shown) { surroundings.unseen = next.unseen || !next.shown }
        if surroundings.phase != next.phase { surroundings.phase = next.phase }
        loadViewIfNeeded()
        stack.screen = next.screen
        root.fit(next.screen)
        pages.values.forEach { $0.fit(next.screen) }
        if stack.table == nil {
            root.join(self)
            stack.table = self
        }
        dealt()
    }

    func dealt() {
        guard isViewLoaded, around.screen.size.width > 0 else { return }
        let cards = stack.cards
        for (id, page) in pages where !cards.contains(where: { $0.id == id }) {
            let kept = stack.kept.contains { $0.id == id }
            if !kept { pages[id] = nil }
            if !kept || page.joined { page.leave(kept: kept) }
        }
        for card in cards where pages[card.id]?.joined != true {
            let page = pages[card.id] ?? PageLayer(
                AnyView(RoutePage(route: card.route)), card: card, stack: stack, app: app, surroundings: surroundings)
            pages[card.id] = page
            page.fit(around.screen)
            page.draw(card, on: around.screen)
            page.join(self)
        }
        let (covered, top) = (stack.covered, stack.top)
        for (index, page) in ([root] + cards.compactMap { pages[$0.id] }).enumerated() {
            let card = page.card
            page.view.isHidden = index < covered
            page.host.view.isUserInteractionEnabled = card === top
            // A page read out while it moves would keep the frames of that moment.
            page.view.accessibilityElementsHidden = !around.shown || card !== top || card?.moving == true
            // What moves by itself wakes only once nothing is over the page any more, not while the
            // page above sets off.
            if index < covered { page.sleep(true) } else if index == cards.count { page.sleep(false) }
            let over = index < cards.count ? cards[index] : nil
            if over?.moving != true { page.view.transform = .identity }
        }
    }

    func draw(_ card: PageCard) {
        guard let page = pages[card.id], let index = stack.cards.firstIndex(where: { $0 === card }) else { return }
        page.draw(card, on: around.screen)
        let under = index == 0 ? root : pages[stack.cards[index - 1].id]
        let width = max(1, around.screen.size.width)
        let far = min(1, max(0, (card.pose.centre.x - width / 2) / width))
        let shift = card.manner == .slide && card.moving && card.pose.opacity == 1 ? -0.28 * width * (1 - far) : 0
        under?.view.transform = CGAffineTransform(translationX: shift, y: 0)
    }
}

/// Lets a touch that no page wants through to whatever is around the pile.
private class PileView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// The view of an opened page. While the page is on its way in, a touch anywhere reaches what will
/// be there once it has arrived, so its list scrolls from the first moment.
private final class CardView: PileView {
    /// The content of a page on its way in, or nil for any other.
    var page: () -> UIView? = { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let page = page(), bounds.contains(point) else { return super.hitTest(point, with: event) }
        return page.hitTest(point, with: event)
    }
}

/// One page of the pile: its content in a view of its own, cut and placed the way its card stands,
/// with the dark over the pages beneath and the cover it turns into.
@MainActor
private final class PageLayer {
    let view: PileView
    let host: UIHostingController<HostedPage>
    let card: PageCard?
    private let state: PageState
    private let shade = UIView()
    private let slab = SlabView()
    private var cover: UIHostingController<LandingCover>?
    private var drags: [NSObject] = []
    /// Whether the page is in the pile. A closed one that is kept is not.
    private(set) var joined = false

    init(_ content: AnyView, card: PageCard?, stack: CardStack, app: AppModel, surroundings: Surroundings) {
        self.card = card
        view = card == nil ? PileView() : CardView()
        let state = PageState()
        self.state = state
        host = UIHostingController(
            rootView: HostedPage(content: content, card: card, stack: stack, app: app, surroundings: surroundings, state: state))
        // The page gets the insets of the screen from its surroundings. The system's own would change
        // with every step of the page and lay it out again.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        shade.backgroundColor = .black
        shade.isUserInteractionEnabled = false
        shade.isHidden = card == nil
        slab.card = card
        (view as? CardView)?.page = { [weak card, unowned host] in card?.leaving == false && card?.moving == true ? host.view : nil }
        slab.clipsToBounds = true
        slab.addSubview(host.view)
        view.addSubview(shade)
        view.addSubview(slab)
        guard let card else { return }
        let pans = [CardPan.Way.down, .edge, .bezel].map { CardPan(card: card, way: $0) }
        let touch = CardCatch(card: card)
        pans.forEach { slab.addGestureRecognizer($0.recognizer) }
        slab.addGestureRecognizer(touch.recognizer)
        drags = pans + [touch]
    }

    /// Puts the page on top of the pile, a new one or one that was closed before.
    func join(_ pile: UIViewController) {
        joined = true
        // One that was closed a moment ago has not left the pile yet.
        if host.parent != nil { rewind() }
        view.isHidden = false
        view.transform = .identity
        sleep(false)
        if host.parent == nil {
            pile.addChild(host)
            pile.view.addSubview(view)
            host.didMove(toParent: pile)
        } else {
            pile.view.bringSubviewToFront(view)
        }
        // The first frame has the page in it, and its large cover has told where it is.
        host.view.layoutIfNeeded()
        if state.returns { state.returns = false }
    }

    /// Takes the page off the screen now and out of the pile once no list scrolls, since that takes
    /// longer than a frame. One that is not `kept` goes for good then.
    func leave(kept: Bool) {
        joined = false
        view.isHidden = true
        view.accessibilityElementsHidden = true
        RunLoop.main.perform(inModes: [.default]) { [self] in
            MainActor.assumeIsolated {
                guard !joined, host.parent != nil else { return }
                if kept {
                    rewind()
                    host.view.layoutIfNeeded()
                }
                host.willMove(toParent: nil)
                view.removeFromSuperview()
                host.removeFromParent()
            }
        }
    }

    /// Gets a closed page ready for the next time, which begins at its top as every page does.
    private func rewind() {
        card?.tidies()
        state.returns = true
        sleep(true)
        guard let list = CardPan.mainList(in: slab) else { return }
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: false)
    }

    func sleep(_ asleep: Bool) { if state.asleep != asleep { state.asleep = asleep } }

    func fit(_ screen: CardScreen) {
        let whole = CGRect(origin: .zero, size: screen.size)
        (view.bounds, view.center) = (whole, screen.middle)
        shade.frame = whole
        host.view.frame = whole
        if card == nil { slab.frame = whole }
    }

    func draw(_ card: PageCard, on screen: CardScreen) {
        let pose = card.pose
        let whole = CGRect(origin: .zero, size: screen.size)
        let core = card.core
        // The page closes in around its cover before it lands and opens only after it has left.
        let near = segment(pose.shrunk, 0, 0.88)
        let away = hypot(pose.centre.x - screen.middle.x, pose.centre.y - screen.middle.y)
        // Any gap between a card and the edges of the screen shows round corners.
        let loose = card.manner == .slide ? 0 : min(1, away / 30 + abs(1 - pose.scale) * 14)
        let part = mix(whole, core, near)
        let landed = card.source.map { $0.round ? core.width * pose.scale / 2 : $0.radius } ?? 0
        let radius = mix((screen.top > 30 ? 55 : 14) * loose, landed, near)

        slab.bounds = part
        slab.center = pose.centre
        slab.transform = CGAffineTransform(scaleX: pose.scale, y: pose.scale)
        slab.layer.cornerRadius = radius / max(0.01, pose.scale)
        slab.layer.cornerCurve = card.source?.round == true && near > 0.9 ? .circular : .continuous
        slab.alpha = pose.opacity
        let depth = card.manner == .slide ? 0.35 : 0.5 * (1 - min(1, max(0, pose.shrunk)))
        shade.alpha = pose.opacity * depth * max(0, 1 - away / max(1, screen.size.width))

        guard card.moving, let source = card.source, pose.shrunk > 0 else {
            cover?.view.isHidden = true
            return
        }
        land(card, on: source, core: card.face, part: part)
    }

    /// Lays the cover of the list over the page's own one.
    private func land(_ card: PageCard, on source: CardSource, core: CGRect, part: CGRect) {
        let side = max(1, source.view?.bounds.width ?? core.width)
        let face = LandingCover(
            address: card.route.cover, picture: card.picture, radius: card.keepsCover ? source.radius : 0,
            round: source.round && card.keepsCover, icon: source.round ? "user-round" : "music", side: side)
        if let cover {
            if cover.rootView != face { cover.rootView = face }
        } else {
            let made = UIHostingController(rootView: face)
            made.safeAreaRegions = []
            made.view.backgroundColor = .clear
            made.view.isUserInteractionEnabled = false
            made.view.accessibilityElementsHidden = true
            slab.addSubview(made.view)
            cover = made
        }
        guard let view = cover?.view else { return }
        view.isHidden = false
        let wanted = card.keepsCover ? core.width : max(part.width, part.height)
        view.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        view.center = CGPoint(x: core.midX, y: core.midY)
        view.transform = CGAffineTransform(scaleX: wanted / side, y: wanted / side)
        view.alpha = card.keepsCover ? segment(card.pose.shrunk, 0.4, 0.8) : segment(card.pose.shrunk, 0.02, 0.4)
    }
}

/// The part of a page that shows.
private final class SlabView: UIView {
    weak var card: PageCard?

    /// Takes the colour of the pages, and is called again when that is another one.
    @available(iOS 26, *)
    override func updateProperties() {
        super.updateProperties()
        backgroundColor = card == nil ? .clear : UIColor(Theme.background)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        card?.passes != true && super.point(inside: point, with: event)
    }

    override func accessibilityPerformEscape() -> Bool {
        guard let card else { return false }
        card.close()
        return true
    }
}

@MainActor
@Observable
private final class PageState {
    /// Whether another page covers this one, or it is closed.
    var asleep = false
    /// Whether the page is closed and kept. What changed meanwhile is there as it returns, without a motion.
    var returns = false
}

/// The content of a page with everything it would have had from the views around the pile.
private struct HostedPage: View {
    let content: AnyView
    let card: PageCard?
    let stack: CardStack
    let app: AppModel
    let surroundings: Surroundings
    let state: PageState

    var body: some View {
        let screen = surroundings.screen
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaPadding(EdgeInsets(top: screen.top, leading: 0, bottom: screen.bottom, trailing: 0))
            .background {
                if !Glazing.liquid, card != nil { Theme.background }
            }
            .coordinateSpace(.named(CardSpace.page))
            .environment(\.card, card)
            .environment(\.cards, stack)
            .environment(\.tab, stack.tab)
            .environment(\.unseen, surroundings.unseen || state.asleep)
            .environment(\.scenePhase, surroundings.phase)
            .font(.inter(16))
            .foregroundStyle(Theme.body)
            .tint(Theme.title)
            .modifier(Recoloured())
            .modifier(Returning(state: state))
            .environment(app)
            .environment(app.player)
            .environment(app.shell)
    }
}

/// Fades the colours of the page when another song brings its own.
private struct Recoloured: ViewModifier {
    @Environment(Player.self) private var player

    func body(content: Content) -> some View {
        content.animation(.easeInOut(duration: 0.6), value: player.palette)
    }
}

/// Keeps a page that is opened again from moving to what changed while it was closed.
private struct Returning: ViewModifier {
    let state: PageState

    func body(content: Content) -> some View {
        let still = state.returns
        content.transaction { if still { $0.disablesAnimations = true } }
    }
}

/// Lets VoiceOver's escape gesture close a page. The gesture does not find its way out of a scroll
/// view, so what scrolls needs this as well as the page around it.
private struct ClosedByEscape: ViewModifier {
    let card: PageCard?

    func body(content: Content) -> some View {
        content.accessibilityElement(children: .contain).accessibilityAction(.escape) { card?.close() }
    }
}

extension View {
    func closedByEscape(_ card: PageCard?) -> some View { modifier(ClosedByEscape(card: card)) }
}

enum CardSpace: Hashable { case page }

/// The very cover of the list at its size there, so that the card a page becomes and the card in
/// the list are the same picture.
private struct LandingCover: View, Equatable {
    let address: String?
    let picture: UIImage?
    let radius: CGFloat
    let round: Bool
    let icon: String
    let side: CGFloat

    var body: some View {
        Cover(address: address, held: picture, radius: radius, icon: icon, round: round).frame(width: side, height: side)
    }
}

/// The drags that take a page off its place. A page with a cover to go back into comes down from
/// the top of its list. From the left edge of the screen every page goes to the right, whatever is
/// under the finger. A page on its way in can be taken from anywhere.
@MainActor
private final class CardPan: NSObject, UIGestureRecognizerDelegate {
    enum Way {
        case down
        /// From the strip along the edge.
        case edge
        /// From the bezel, as the system tells it. A quick finger is first seen further in than it
        /// came down, often past the strip.
        case bezel
    }

    let recognizer: UIPanGestureRecognizer
    private let card: PageCard
    private let way: Way
    private var edge: Bool { way != .down }

    /// The width of the left edge. A drag that starts between it and the title of a song does nothing,
    /// so that one that just misses the edge does not like the song.
    private static let strip: CGFloat = 44

    /// Whether every list under the finger stood at its top as it came down.
    private var atTop = false
    /// When the page's list last moved, and how fast the finger has been at most.
    private var ran = 0.0
    private var watch: (list: UIScrollView, sight: NSKeyValueObservation)?
    private var fastest: CGFloat = 0

    /// How long a list has to stand at its top before a pull takes the page. Someone who scrolls up
    /// flick after flick would throw the page away with the last one.
    private static let pause = 0.3

    init(card: PageCard, way: Way) {
        (self.card, self.way) = (card, way)
        if way == .bezel {
            let bezel = UIScreenEdgePanGestureRecognizer()
            bezel.edges = .left
            recognizer = bezel
        } else {
            recognizer = UIPanGestureRecognizer()
        }
        super.init()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = self
        recognizer.addTarget(self, action: #selector(moved))
    }

    @objc private func moved(_ pan: UIPanGestureRecognizer) {
        let (way, speed) = (pan.translation(in: nil), pan.velocity(in: nil))
        switch pan.state {
        case .began:
            pan.setTranslation(.zero, in: nil)
            fastest = 0
            card.grab(at: pan.location(in: nil), pulling: !edge && abs(speed.y) > abs(speed.x))
        case .changed:
            fastest = max(fastest, speed.y)
            card.drag(by: CGSize(width: way.x, height: way.y))
        case .ended:
            card.release(
                by: CGSize(width: way.x, height: way.y), speed: CGVector(dx: speed.x, dy: speed.y),
                slowing: speed.y < fastest * 0.6)
        case .cancelled, .failed: card.release(by: .zero, speed: .zero)
        default: break
        }
    }

    /// Notes where a finger comes down. A drag that starts while the list still runs is meant for the
    /// list, even if that reaches its top before the drag has a direction.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !edge else { return way == .bezel || touch.location(in: nil).x < Self.strip }
        guard recognizer.numberOfTouches == 0, let view = recognizer.view else { return true }
        let lists = lists(around: touch.view, in: view)
        // The bars of a page and its gaps belong to no list, so the page's own always counts.
        let main = Self.mainList(in: view)
        let upright = lists.filter { $0.contentSize.height > $0.bounds.height } + [main].compactMap { $0 }
        if let main, watch?.list !== main { follow(main) }
        atTop = CACurrentMediaTime() - ran > Self.pause && upright.allSatisfy { Self.isAtTop($0) && !$0.isDragging && !$0.isDecelerating }
        return true
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard !card.leaving, let pan = recognizer as? UIPanGestureRecognizer else { return false }
        let speed = pan.velocity(in: nil)
        // The system has seen for itself where the finger goes, and tells no distance yet.
        if way == .bezel { return true }
        if edge {
            // The whole way since the touch counts, as a thumb draws an arc and its speed swings about.
            let way = pan.translation(in: nil)
            return way.x > 0 && abs(way.y) < way.x * 1.2
        }
        if abs(speed.y) > abs(speed.x) { return speed.y > 0 && atTop && card.folds }
        return speed.x > 0 && card.moving && !card.near
    }

    /// Lists keep still until this drag has decided whether the page is its own, and at the edge so
    /// does every other drag.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        if (other.delegate as? CardPan)?.edge == true { return false }
        return other is UIPanGestureRecognizer && (edge || other.view is UIScrollView)
    }

    /// A control on the page with a drag of its own goes first, except at the edge.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer
    ) -> Bool {
        !edge && other.delegate is AxisPan.Coordinator
    }

    /// Notes whenever the list moves. Every scroll starts with a touch, so it is followed in time.
    private func follow(_ list: UIScrollView) {
        let sight = list.observe(\.contentOffset, options: [.old, .new]) { [weak self] _, change in
            guard change.oldValue != change.newValue else { return }
            MainActor.assumeIsolated { self?.ran = CACurrentMediaTime() }
        }
        watch = (list, sight)
    }

    /// A list that swings back from past its top is not there yet, and does not count as decelerating.
    private static func isAtTop(_ list: UIScrollView) -> Bool {
        abs(list.contentOffset.y + list.adjustedContentInset.top) <= 1
    }

    /// The lists around the touched view, up to the page's own.
    private func lists(around touched: UIView?, in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        var next = touched
        while let here = next, here !== view {
            if let list = here as? UIScrollView { found.append(list) }
            next = here.superview
        }
        return found
    }

    /// The list that fills the page, or nil on a page without one.
    static func mainList(in view: UIView) -> UIScrollView? {
        var row = [view]
        while !row.isEmpty {
            for case let list as UIScrollView in row where list.bounds.height > view.bounds.height / 2 { return list }
            row = row.flatMap(\.subviews)
        }
        return nil
    }
}

/// Catches a page on its way out at the first touch, before the finger has moved at all.
@MainActor
private final class CardCatch: NSObject, UIGestureRecognizerDelegate {
    let recognizer = UILongPressGestureRecognizer()
    private let card: PageCard
    /// The path of the finger, since a press does not measure its own speed.
    private var path: [(point: CGPoint, time: TimeInterval)] = []
    private var start = CGPoint.zero

    init(card: PageCard) {
        self.card = card
        super.init()
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        recognizer.delegate = self
        recognizer.addTarget(self, action: #selector(pressed))
    }

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: nil)
        switch press.state {
        case .began:
            start = point
            path = [(point, CACurrentMediaTime())]
            card.grab(at: point)
        case .changed:
            let now = CACurrentMediaTime()
            path.append((point, now))
            path.removeAll { now - $0.time > 0.1 }
            card.drag(by: travel)
        case .ended: card.release(by: travel, speed: speed)
        case .cancelled, .failed: card.release(by: .zero, speed: .zero)
        default: break
        }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { card.leaving && !card.passes }

    private var travel: CGSize {
        guard let last = path.last?.point else { return .zero }
        return CGSize(width: last.x - start.x, height: last.y - start.y)
    }

    /// Points a second over the last tenth of a second, or nothing when the finger had stopped.
    private var speed: CGVector {
        guard let first = path.first, let last = path.last, last.time - first.time > 0.01,
            CACurrentMediaTime() - last.time < 0.06
        else { return .zero }
        let time = last.time - first.time
        return CGVector(dx: (last.point.x - first.point.x) / time, dy: (last.point.y - first.point.y) / time)
    }
}

/// Reports where a cover stands without costing anything while its list scrolls: the card asks this
/// view for its place when it needs it.
struct CardMark: UIViewRepresentable {
    let source: CardSource

    func makeUIView(context: Context) -> CardMarkView {
        let view = CardMarkView()
        view.isUserInteractionEnabled = false
        mark(view)
        return view
    }

    func updateUIView(_ view: CardMarkView, context: Context) { mark(view) }

    private func mark(_ view: CardMarkView) {
        view.source = source
        source.view = view
    }
}

/// The place of a cover, which knows whose cover it is once a list hands it on.
final class CardMarkView: UIView {
    weak var source: CardSource?
}

private struct CardKey: EnvironmentKey {
    static let defaultValue: PageCard? = nil
}

private struct CardsKey: EnvironmentKey {
    static let defaultValue: CardStack? = nil
}

private struct CardSourceKey: EnvironmentKey {
    static let defaultValue: CardSource? = nil
}

extension EnvironmentValues {
    /// The open page a view is on, or nil on the first page of a tab.
    var card: PageCard? {
        get { self[CardKey.self] }
        set { self[CardKey.self] = newValue }
    }

    /// The pile of pages of the tab a view is in.
    var cards: CardStack? {
        get { self[CardsKey.self] }
        set { self[CardsKey.self] = newValue }
    }

    /// The link a cover is part of, which a page may grow out of.
    var cardSource: CardSource? {
        get { self[CardSourceKey.self] }
        set { self[CardSourceKey.self] = newValue }
    }
}
