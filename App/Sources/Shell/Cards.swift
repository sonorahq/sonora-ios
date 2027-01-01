import Observation
import SwiftUI
import UIKit

/// One cover that a page can grow out of and shrink back into. The link around the cover owns it,
/// and it lives only as long as the link is part of its list.
@MainActor
@Observable
final class CardSource {
    /// Whether a page holds this cover at the moment, which leaves its place in the list empty.
    fileprivate(set) var lifted = false
    /// The page the cover opens. A list that changes may give the same place to another page.
    @ObservationIgnored var route: Route?
    @ObservationIgnored var radius: CGFloat = 0
    @ObservationIgnored var round = false
    @ObservationIgnored weak var view: CardMarkView?
    /// The page the cover is on, or nil on the first page of a tab.
    @ObservationIgnored var page: UUID?
    @ObservationIgnored var tab: TabID?

    /// Where the cover is drawn on the screen right now, or nil once it is gone. A lazy list may
    /// have given the view to another cover by now.
    fileprivate var frame: CGRect? {
        guard let view, view.source === self, view.window != nil, view.bounds.width > 1 else { return nil }
        return view.convert(view.bounds, to: nil)
    }
}

/// The screen a card moves on.
struct CardScreen: Equatable {
    var size = CGSize.zero
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
}

/// How a page stands between its cover and the whole screen.
struct CardPose: Equatable {
    /// The middle of the visible part, on the screen.
    var centre = CGPoint.zero
    var scale: CGFloat = 1
    /// 0 is the whole page, 1 nothing but its cover.
    var shrunk: CGFloat = 0
    /// Fades the page where the phone asks for less motion.
    var opacity: CGFloat = 1

    fileprivate typealias Numbers = SIMD8<Double>

    fileprivate var numbers: Numbers {
        get { Numbers(centre.x, centre.y, scale, shrunk, opacity, 0, 0, 0) }
        set {
            centre = CGPoint(x: newValue[0], y: newValue[1])
            (scale, shrunk, opacity) = (newValue[2], newValue[3], newValue[4])
        }
    }
}

/// Draws the pages of a stack. The cards tell it where they stand once a frame.
@MainActor
protocol CardTable: AnyObject {
    var view: UIView! { get }
    /// Called when pages came or went, or one of them set off or came to rest.
    func dealt()
    func draw(_ card: PageCard)
}

/// An open page and its place on the screen. One with a cover to go back into holds on to its place
/// like a magnet and jumps to the finger once that has pulled far enough. Any other stays under the
/// finger. A spring takes over with the finger's speed, a step a frame, so the page can be caught
/// wherever it is drawn.
@MainActor
final class PageCard: Identifiable {
    /// How a page moves. One with its cover in sight shrinks into it and follows a finger anywhere.
    /// One without moves sideways at its full size, as pages do elsewhere on the phone.
    enum Manner { case card, slide }

    let id = UUID()
    /// The link the page was opened by last. Links to a page may name it differently.
    private(set) var route: Route
    private(set) var pose = CardPose()
    /// Settled when the page leaves its place and kept until it is back or gone.
    private(set) var manner = Manner.card
    /// Whether the page is anywhere but at rest over the whole screen.
    private(set) var moving = true
    /// Whether the page is on its way out. The pages under it already answer the finger. One on its
    /// way in answers it as if it had arrived.
    private(set) var leaving = false
    /// Whether it turns into its own cover, or into the whole visible page made a picture when the
    /// cover has scrolled away.
    private(set) var keepsCover = true

    /// Where the page's large cover is on the screen of the page, which its header reports as it
    /// scrolls.
    var hero: CGRect?
    private(set) var source: CardSource?
    /// Whether the page is worth keeping once it is closed. One that did not load is made anew instead.
    var keeps = true
    /// Called when a closed page is opened again, before it is drawn, to take in what changed meanwhile.
    var returns: () -> Void = {}
    /// Called once the page is closed and out of sight, to end what nobody expects to find again.
    var tidies: () -> Void = {}
    /// When the page was closed. The clock on the wall counts, since the others stand still while a phone sleeps.
    fileprivate(set) var closed = Date.distantPast
    /// The picture of the cover it came from. A long page can push it out of the store's memory,
    /// and the card needs it the moment it goes back.
    private(set) var picture: UIImage?
    fileprivate weak var stack: CardStack?
    private var below: UUID?
    fileprivate let tab: TabID

    /// A finger on the page and how the page follows it.
    private struct Hold {
        /// Where the page was drawn as the finger took hold.
        let pose: CardPose
        let finger: CGPoint
        let pulls: Bool
        /// Whether the magnet holds the page, which takes a card at rest. One caught on its way is loose.
        let magnet: Bool
        /// Whether the magnet has let go.
        var loose: Bool
        /// How far the finger takes the page, and how much of that is drawn.
        var wanted = SIMD2<Double>()
        var drawn = SIMD2<Double>()
        var speed = SIMD2<Double>()
    }

    private enum Goal { case rest, source, away, fade }
    private var goal = Goal.rest
    /// Where the page goes. A cover in a list that scrolls takes this along.
    private var end = CardPose.Numbers()
    /// What is left of the way there. Only this is on the spring, so a list that scrolls under a
    /// landing page moves it at once and in full.
    private var way = CardPose.Numbers()
    private var speed = CardPose.Numbers()
    /// The seconds since the page set off.
    private var flown = 0.0
    /// When it set off. A phone that draws few frames would keep it on its way for seconds, since a
    /// late frame moves it by a little only.
    private var began = 0.0
    private var landed = false
    private var held: Hold?
    /// The furthest a finger has pulled the page down since it took hold.
    private var furthest: CGFloat = 0
    private var clock: CardClock?
    private var waited = 0
    private var started = false
    /// Whether the page has come within a few points of its place, or been there.
    private(set) var near = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// A page is on its cover after this long, whatever the list with the cover does meanwhile.
    private static let longest = 0.4
    /// How much of the finger's way a page makes while the magnet holds it.
    private static let give: CGFloat = 0.42
    /// The spring that draws a held card after the finger. It lags by a few hundredths of a second and
    /// swings a little past the finger when the magnet lets go.
    private static let (chase, chaseDamping) = (1300.0, 52.0)
    /// How far a page has to be taken to leave, which is also where the magnet lets go of it.
    private static let reach: CGFloat = 105
    /// How far a finger comes back from there before the magnet has the page again.
    private static let grip: CGFloat = 24
    /// A page pulled down barely moves for about this many points.
    private static let pullHold: CGFloat = 36
    /// How far down a page has to be pulled to leave.
    private static let pullReach: CGFloat = 90
    /// How far and how fast it has to be thrown to leave sooner.
    private static let (throwReach, throwSpeed): (CGFloat, CGFloat) = (45, 700)
    /// How far up a finger comes again before it means to keep the page.
    private static let pullTurn: CGFloat = 16
    /// A page is where it goes after this long by the clock on the wall, however few frames there were.
    private static let latest = 0.8
    /// The desktop's spring for everything a hand sets off.
    private static let (stiffness, damping) = (360.0, 38.0)

    fileprivate init(route: Route, tab: TabID) {
        self.route = route
        self.tab = tab
    }

    /// Puts the page where every page starts, whether it is new or was closed before.
    fileprivate func start(on route: Route, from source: CardSource?, over below: UUID?) {
        (self.route, self.source, self.below) = (route, source, below)
        picture = ImageStore.shared.ready(route.cover) ?? picture
        pose = CardPose()
        pose.opacity = 0
        (manner, moving, leaving, keepsCover, near) = (.card, true, false, true, false)
        (held, grown, speed, waited, started) = (nil, nil, .zero, 0, false)
    }

    /// Lets go of a page that is not opened again. What it told its card holds on to the page.
    fileprivate func discard() { (returns, tidies) = ({}, {}) }

    private var screen: CardScreen { stack?.screen ?? CardScreen() }
    /// The page at rest.
    private var rest: CardPose { CardPose(centre: screen.middle) }

    /// The square of the page that ends up on the cover it came from, on the page's own screen. An
    /// opening page grows out of where its cover stood at first, so a list that is scrolled
    /// meanwhile moves inside it.
    var core: CGRect { leaving ? face : grown ?? face }
    private var grown: CGRect?

    /// Where the page shows its cover at this moment.
    var face: CGRect {
        let middle = screen.middle
        guard keepsCover else {
            return CGRect(x: 0, y: middle.y - middle.x, width: screen.size.width, height: screen.size.width)
        }
        return hero ?? CGRect(x: middle.x - 122, y: screen.top, width: 244, height: 244)
    }

    /// Whether a finger can pull the page down off its place, which takes a cover to go back into.
    var folds: Bool { moving ? manner == .card : landing() != nil }

    /// Whether a touch goes through a leaving page to the one under it. A page that is nearly gone
    /// is no longer what a finger means.
    var passes: Bool {
        guard leaving, held == nil else { return false }
        return goal == .source ? pose.shrunk > 0.6 : flown > 0.12
    }

    /// Returns once the page is as good as at rest, or gone. Whatever is heavy to build waits for
    /// this. The spring takes a third of its time for the last few points, which nobody sees and
    /// nothing has to wait for. A page that a finger took off its place is not at rest until it is back.
    /// A list that gets its rows on the way there is left scrolled by a few points.
    func rests() async {
        guard moving, held != nil || !started || !close(way) else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Whether a page that goes to its place has only the last few points `left`.
    private func close(_ left: CardPose.Numbers) -> Bool {
        goal == .rest && hypot(left[0], left[1]) < 6 && abs(left[2]) < 0.015 && abs(left[3]) < 0.015
    }

    private func wake() {
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// The cover to go back to: the one that was tapped while it still opens this page, else
    /// another one of the same page in sight.
    private func landing() -> CGRect? {
        if let frame = inSight(source) { return frame }
        guard source != nil, let other = stack?.sources.allObjects.first(where: {
            $0.route == route && $0.page == below && $0.tab == tab && inSight($0) != nil
        }) else { return nil }
        source?.lifted = false
        source = other
        return inSight(other)
    }

    private func inSight(_ source: CardSource?) -> CGRect? {
        guard let source, source.route == route, let frame = source.frame else { return nil }
        // A sliver at the edge of the screen can be tapped, so it can also be gone back into.
        let seen = frame.intersection(CGRect(origin: .zero, size: screen.size))
        return !seen.isNull && min(seen.width, seen.height) > 1 ? frame : nil
    }

    /// The page drawn as nothing but its cover, exactly over `frame`.
    private func pose(over frame: CGRect) -> CardPose {
        CardPose(centre: CGPoint(x: frame.midX, y: frame.midY), scale: frame.width / core.width, shrunk: 1)
    }

    private func draw() { stack?.table?.draw(self) }

    /// Sends the page from where it is drawn to `pose`, with whatever speed it has.
    private func aim(_ goal: Goal, at pose: CardPose) {
        self.goal = goal
        end = pose.numbers
        way = self.pose.numbers - end
        (flown, landed, began) = (0, false, CACurrentMediaTime())
    }

    /// Brings the page to rest, from its cover when it has only just been opened.
    fileprivate func open() {
        leaving = false
        if started { aim(.rest, at: rest) }
        run()
        if !started, known { enter() }
    }

    /// Whether the page is laid out, so that its cover is known and can sit on the tapped one.
    private var known: Bool {
        screen.size.width > 0 && stack?.table != nil && (hero != nil || source == nil || route.cover == nil)
    }

    private func enter() {
        started = true
        if UIAccessibility.isReduceMotionEnabled {
            pose = rest
            pose.opacity = 0
        } else if let frame = landing() {
            source?.lifted = true
            grown = face
            pose = pose(over: frame)
        } else {
            manner = .slide
            pose = CardPose(centre: CGPoint(x: screen.size.width * 1.5, y: screen.middle.y))
        }
        aim(.rest, at: rest)
        draw()
    }

    /// Sends the page back into its cover, or off to the right when its cover is not there.
    func close() { leave(towards: CGVector(dx: 1, dy: 0)) }

    /// Sends the page off sideways even though its cover may be in sight, for a page whose cover is
    /// on another page that goes away too.
    fileprivate func slideOff() { leave(towards: CGVector(dx: 1, dy: 0), home: false) }

    private func leave(towards push: CGVector, home: Bool = true) {
        FrameMeter.watch("page leaves")
        guard !leaving || held != nil else { return }
        if !moving { manner = home && landing() != nil ? .card : .slide }
        held = nil
        leaving = true
        near = false
        moving = true
        stack?.table?.view.endEditing(true)
        if UIAccessibility.isReduceMotionEnabled {
            source?.lifted = false
            var gone = pose
            gone.opacity = 0
            aim(.fade, at: gone)
        } else if home, manner == .card, let frame = landing() {
            if pose.shrunk < 0.05 { keepsCover = hero.map { $0.midY > screen.top + 20 } ?? false }
            source?.lifted = true
            aim(.source, at: pose(over: frame))
        } else {
            source?.lifted = false
            aim(.away, at: beyond(push))
        }
        run()
        stack?.left()
    }

    /// A pose off the screen in the direction of `push`, far enough for the spring to still be fast
    /// when the last of the page leaves.
    private func beyond(_ push: CGVector) -> CardPose {
        var gone = pose
        guard manner == .card else {
            gone.centre.x = screen.middle.x + screen.size.width * 1.08
            return gone
        }
        let long = max(0.001, hypot(push.dx, push.dy))
        let (x, y) = (push.dx / long, push.dy / long)
        let half = CGSize(width: screen.size.width * pose.scale / 2, height: screen.size.height * pose.scale / 2)
        func reach(_ part: CGFloat, _ at: CGFloat, _ end: CGFloat, _ half: CGFloat) -> CGFloat {
            if abs(part) < 0.01 { return .infinity }
            return ((part > 0 ? end + half : -half) - at) / part
        }
        let far = min(reach(x, pose.centre.x, screen.size.width, half.width), reach(y, pose.centre.y, screen.size.height, half.height))
        gone.centre.x += x * far * 1.3
        gone.centre.y += y * far * 1.3
        return gone
    }

    /// Takes hold of the page where it is drawn. A page at rest that is pulled down comes off slowly
    /// and leaves only when it is meant to, since the same finger scrolls its list.
    func grab(at finger: CGPoint, pulling: Bool = false) {
        guard started else { return }
        if !moving { manner = landing() != nil ? .card : .slide }
        let away = hypot(pose.centre.x - screen.middle.x, pose.centre.y - screen.middle.y)
        let magnet = manner == .card && !leaving && away < 6 && abs(1 - pose.scale) < 0.015 && pose.shrunk < 0.015
        speed = .zero
        held = Hold(pose: pose, finger: finger, pulls: pulling && !moving, magnet: magnet, loose: !magnet)
        furthest = 0
        if !UIAccessibility.isReduceMotionEnabled { source?.lifted = manner == .card && landing() != nil }
        run()
        draw()
    }

    /// Tells the page how far the finger has gone. A card is drawn after it a frame at a time, and a page
    /// that slides goes with it at once.
    func drag(by travel: CGSize) {
        guard var hold = held else { return }
        furthest = max(furthest, travel.height)
        if hold.magnet { hold.loose = far(travel, pulled: hold.pulls, less: hold.loose ? Self.grip : 0) }
        var share = hold.loose ? 1 : Self.give
        if hold.pulls, !hold.loose {
            let part = hypot(travel.width, travel.height) / Self.pullHold
            share *= 1 - exp(-part * part)
        }
        hold.wanted = SIMD2(travel.width, travel.height) * share
        if manner == .slide { hold.drawn = hold.wanted }
        held = hold
        guard manner == .slide else { return }
        pose = pose(of: hold)
        draw()
    }

    /// Whether the finger has taken the page far enough for it to leave, or to within `less` of that.
    private func far(_ way: CGSize, pulled: Bool, less: CGFloat) -> Bool {
        if pulled, way.height > abs(way.width) { return way.height > Self.pullReach - less }
        return max(way.width, manner == .slide ? 0 : way.height) > Self.reach - less
    }

    /// Draws the held page a step nearer to where the finger wants it.
    private func follow(_ time: Double) {
        guard var hold = held else { return }
        let left = hold.wanted - hold.drawn
        guard max(abs(left.x), abs(left.y)) > 0.05 || max(abs(hold.speed.x), abs(hold.speed.y)) > 1 else { return }
        let steps = max(1, Int((time * 480).rounded(.up)))
        let slice = time / Double(steps)
        for _ in 0..<steps {
            hold.speed += ((hold.wanted - hold.drawn) * Self.chase - hold.speed * Self.chaseDamping) * slice
            hold.drawn += hold.speed * slice
        }
        held = hold
        pose = pose(of: hold)
        draw()
    }

    /// Where a held page stands. A card gets a little smaller the further it is from its place, and a
    /// page that slides only goes to the right.
    private func pose(of hold: Hold) -> CardPose {
        let travel = CGSize(width: hold.drawn.x, height: hold.drawn.y)
        var next = hold.pose
        if manner == .slide {
            next.centre.x = max(screen.middle.x, next.centre.x + travel.width)
            return next
        }
        let far = hypot(travel.width, travel.height)
        // A page caught when it is small already has less left to lose.
        let loss = 0.24 * min(1, max(0, (hold.pose.scale - 0.6) / 0.4))
        let shrink = 1 - loss * (1 - exp(-far / 260))
        next.scale *= shrink
        next.centre.x = hold.finger.x + travel.width + (hold.pose.centre.x - hold.finger.x) * shrink
        // Up leads nowhere, so a card only comes back from below that way.
        let highest = min(hold.pose.centre.y, screen.middle.y)
        next.centre.y = max(highest, hold.finger.y + travel.height + (hold.pose.centre.y - hold.finger.y) * shrink)
        return next
    }

    /// Lets go of the page. It leaves when it was pulled or thrown far enough, and a page that was
    /// only touched on its way goes on where it was going. `slowing` tells that the finger had been
    /// faster before it left.
    func release(by travel: CGSize, speed thrown: CGVector, slowing: Bool = false) {
        guard let held else { return }
        let slides = manner == .slide
        let push = slides ? CGVector(dx: thrown.dx, dy: 0) : thrown
        // Where an opening page was caught says nothing about where it is wanted. Only the pull does.
        let from = leaving ? held.pose.centre : screen.middle
        let start = CGSize(
            width: from.x - screen.middle.x + travel.width,
            height: slides ? 0 : from.y - screen.middle.y + travel.height)
        let pace = hypot(push.dx, push.dy)
        let still = hypot(travel.width, travel.height) < 8 && pace < 120
        let back = push.dx * start.width + push.dy * start.height < 0 && pace > 160
        let reach = CGSize(width: start.width + push.dx * 0.18, height: start.height + push.dy * 0.18)
        let flicked = push.dx > 240 && push.dx > abs(push.dy)
        // A page the magnet has let go of leaves from wherever it is still loose.
        let less = held.magnet && held.loose ? Self.grip : 0
        let far: Bool
        if held.pulls, travel.height > abs(travel.width) {
            let turned = furthest - travel.height > Self.pullTurn && thrown.dy < 160
            let threw = travel.height > Self.throwReach && thrown.dy > Self.throwSpeed && !slowing
            far = !turned && (threw || self.far(travel, pulled: true, less: less))
        } else {
            far = flicked || self.far(reach, pulled: false, less: less)
        }
        let goes = still ? leaving : !back && (far || leaving && held.pose.shrunk > 0.5)

        // A page that goes back has only the speed it was drawn with. One that leaves gets the finger's.
        let most = min(1, 4200 / max(1, pace)) * (goes || held.loose ? 1 : Self.give)
        speed = .zero
        speed[0] = push.dx * most
        speed[1] = push.dy * most
        // A page pushed against its place has nowhere to go.
        if slides, held.pose.centre.x + travel.width <= screen.middle.x { speed = .zero }
        if goes {
            let way = pace > 250 ? push : CGVector(dx: start.width, dy: start.height)
            leave(towards: way.dx > 0 || way.dy > 0 ? CGVector(dx: way.dx, dy: max(0, way.dy)) : CGVector(dx: 1, dy: 0))
        } else {
            self.held = nil
            open()
        }
    }

    private func run() {
        moving = true
        stack?.table?.dealt()
        if clock == nil, let view = stack?.table?.view { clock = CardClock(view: view) { [weak self] in self?.step($0) } }
    }

    /// Goes on with a page that was opened before there was anything to draw it.
    fileprivate func resume() { if moving, held == nil { run() } }

    private func step(_ time: Double) {
        guard screen.size.width > 0 else { return }
        if held != nil { return follow(time) }
        if !started {
            waited += 1
            guard known || waited > 6 else { return }
            enter()
        }
        if landed { return settle() }
        flown += time
        let steps = max(1, Int((time * 480).rounded(.up)))
        let slice = time / Double(steps)
        for _ in 0..<steps {
            speed -= (way * Self.stiffness + speed * Self.damping) * slice
            way += speed * slice
        }
        var left = way
        if goal == .source {
            // A cover that scrolled out of its list keeps the last place it was seen at.
            if let frame = source?.frame { end = pose(over: frame).numbers }
            left *= 1 - segment(flown, Self.longest * 0.7, Self.longest)
        }
        pose.numbers = end + left
        draw()
        if close(left) {
            near = true
            wake()
        }
        guard arrived(left) else { return }
        guard goal == .source else { return settle() }
        // The list gets a frame to draw its own cover under this one, which stays with it meanwhile.
        landed = true
        way = .zero
        source?.lifted = false
    }

    private func arrived(_ left: CardPose.Numbers) -> Bool {
        if CACurrentMediaTime() - began > Self.latest { return true }
        if goal == .away {
            let half = CGSize(width: screen.size.width * pose.scale / 2, height: screen.size.height * pose.scale / 2)
            return pose.centre.x - half.width > screen.size.width || pose.centre.x + half.width < 0
                || pose.centre.y - half.height > screen.size.height || pose.centre.y + half.height < 0
        }
        if goal == .source, flown >= Self.longest { return true }
        return hypot(left[0], left[1]) < 1 && abs(left[2]) < 0.002 && abs(left[3]) < 0.004
            && abs(left[4]) < 0.01 && hypot(speed[0], speed[1]) < 20
    }

    private func settle() {
        clock?.stop()
        clock = nil
        speed = .zero
        if leaving {
            source?.lifted = false
            moving = false
            stack?.gone(self)
        } else {
            pose = rest
            keepsCover = true
            picture = ImageStore.shared.ready(route.cover) ?? picture
            moving = false
            grown = nil
            draw()
            stack?.table?.dealt()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        wake()
    }

    /// Fills a screen that changed its size.
    fileprivate func refit() {
        pose = rest
        draw()
    }

    /// Drops the page at once, with nothing to see.
    fileprivate func drop() {
        clock?.stop()
        clock = nil
        source?.lifted = false
        (moving, leaving) = (false, true)
        wake()
    }
}

/// The pages opened in one tab, the first one lowest. A page that leaves stays in the pile until it
/// is off the screen. The pages closed last are kept whole beside the pile, so one that is opened
/// again is there with everything it had.
@MainActor
final class CardStack {
    let tab: TabID
    private(set) var cards: [PageCard] = [] { didSet { table?.dealt() } }
    var screen = CardScreen() {
        didSet { if screen != oldValue { for card in cards where !card.moving { card.refit() } } }
    }
    /// What draws the pages, once the tab is on screen.
    weak var table: CardTable? { didSet { cards.forEach { $0.resume() } } }
    /// Called when a page starts to leave.
    var leaves: () -> Void = {}
    /// The closed pages that are kept, the one closed last at the end.
    private(set) var kept: [PageCard] = []
    /// Called when a closed page was kept, which may be one too many.
    var stored: () -> Void = {}
    /// How long a closed page is kept, which is as long as the core keeps what it read.
    private static let fresh: TimeInterval = 60 * 60
    fileprivate let sources = NSHashTable<CardSource>.weakObjects()

    init(tab: TabID) { self.tab = tab }

    /// The page that answers the finger, or nil when the tab's first page does.
    var top: PageCard? { cards.last { !$0.leaving } }

    /// How many pages at the bottom of the pile, the tab's own one included, are covered whole.
    var covered: Int { (cards.lastIndex { !$0.moving } ?? -1) + 1 }

    func know(_ source: CardSource) { sources.add(source) }

    func open(_ route: Route, from source: CardSource?) {
        FrameMeter.watch("page opens")
        if let last = cards.last, last.leaving, last.route.leads(to: route) { return last.open() }
        let below = top
        guard below?.route.leads(to: route) != true else { return }
        let card = take(route) ?? PageCard(route: route, tab: tab)
        card.stack = self
        card.start(on: route, from: source, over: below?.id)
        cards.append(card)
        card.open()
    }

    /// Goes back to the first page. One open page returns to its cover. The pages in between would
    /// only flash by, so of several the top one slides off and shows the first page at once.
    func home() {
        let open = cards.filter { !$0.leaving }
        guard let last = open.last else { return }
        guard open.count > 1 else { return last.close() }
        for card in open.dropLast() {
            card.drop()
            gone(card)
        }
        last.slideOff()
    }

    /// Drops every page at once, open or kept.
    func clear() {
        forget { _ in true }
        guard !cards.isEmpty else { return }
        cards.forEach {
            $0.drop()
            $0.discard()
        }
        cards.removeAll()
        leaves()
    }

    /// Drops the kept pages that `which` names.
    func forget(_ which: (PageCard) -> Bool) {
        let old = kept.filter(which)
        guard !old.isEmpty else { return }
        kept.removeAll { card in old.contains { $0 === card } }
        old.forEach { $0.discard() }
        table?.dealt()
    }

    /// The kept page of a route, which is no longer beside the pile then, or nil when it has to be made.
    private func take(_ route: Route) -> PageCard? {
        forget { !(0..<Self.fresh).contains(Date.now.timeIntervalSince($0.closed)) }
        guard let at = kept.lastIndex(where: { $0.route.leads(to: route) }) else { return nil }
        let card = kept.remove(at: at)
        card.returns()
        return card
    }

    fileprivate func left() {
        leaves()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// Takes a page out of the pile that is off the screen, and keeps it for the next time.
    fileprivate func gone(_ card: PageCard) {
        if card.keeps {
            forget { $0.route.leads(to: card.route) }
            card.closed = .now
            kept.append(card)
        } else {
            card.discard()
        }
        cards.removeAll { $0 === card }
        if card.keeps { stored() }
    }
}

/// Calls back once a frame, as often as the screen can draw, until it is stopped. It runs after
/// every list has scrolled for the frame, so what is read from a list is what the frame shows.
@MainActor
private final class CardClock {
    private let link: UIUpdateLink
    private var last: TimeInterval?

    init(view: UIView, tick: @escaping (Double) -> Void) {
        link = UIUpdateLink(view: view)
        link.addAction(to: .afterCADisplayLinkDispatch) { [weak self] _, info in
            guard let self else { return }
            let time = info.modelTime - (last ?? info.modelTime - 1 / 120)
            last = info.modelTime
            // A frame that came late moves the page on by a little, never by a leap.
            tick(min(1 / 30, max(1 / 240, time)))
        }
        // UIKit takes these two only from a link that is on already.
        link.isEnabled = true
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.requiresContinuousUpdates = true
    }

    func stop() { link.isEnabled = false }
}
