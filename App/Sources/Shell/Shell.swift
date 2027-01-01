import Observation
import SwiftUI

enum TabID: Int, CaseIterable, Hashable {
    case home, new, library, search

    var title: String {
        switch self {
        case .home: Words.navHome
        case .new: Words.navNovelty
        case .library: Words.sidebarLibrary
        case .search: Words.commonSearch
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .new: "layout-grid"
        case .library: "library-big"
        case .search: "search"
        }
    }
}

/// What the player shows in its middle.
enum PlayerMode {
    case cover, lyrics, queue, comments
}

/// Where the bar and the player stand. Both are one number between two poses in `motion`, which a
/// finger moves directly and a spring finishes, so a gesture can be caught, turned round or let go
/// at any point. What views read here only changes when something starts or comes to rest.
@MainActor
@Observable
final class Shell {
    private(set) var tab = TabID.home
    private(set) var mode = PlayerMode.cover
    /// Goes up when the selected tab is tapped again on its first page, which scrolls it to the top.
    private(set) var ascents: [TabID: Int] = [:]

    /// How the bar is put together, which the phone remembers.
    var look = BarLook(rawValue: UserDefaults.standard.string(forKey: "bar-look") ?? "") ?? .together {
        didSet { UserDefaults.standard.set(look.rawValue, forKey: "bar-look") }
    }
    /// Whether the bar is folded or on its way there.
    private(set) var folded = false
    /// Whether any of the player is on screen.
    private(set) var present = false
    /// Whether the player and not the page is what the listener deals with.
    private(set) var covering = false
    /// Whether the player lies over the whole page. It stays so on the way down until the player is
    /// gone, which keeps the page from waking up under it.
    private(set) var covered = false
    /// Whether the player is on its way or changes what it shows. Nothing in it is built or moves
    /// by itself meanwhile.
    private(set) var travelling = false
    /// Whether the player's controls have made room for lyrics that are read ahead.
    private(set) var aside = false
    /// Whether a comment is being written in the player, whose controls make room for the keyboard meanwhile.
    private(set) var writing = false
    /// Whether a finger is on the player, and how often one has left it.
    private(set) var pressed = false
    private(set) var touches = 0
    /// Whether a menu, a sheet or an alert lies over the player.
    @ObservationIgnored var obstructed: () -> Bool = { false }

    /// Puts the lyrics where the song is. Called right before they come on screen, while nobody sees
    /// them yet.
    @ObservationIgnored var readies: () -> Void = {}
    /// Goes up when lyrics come on screen, which has their letters drawn for that moment.
    private(set) var glances = 0
    /// Has the lyrics drawn as they are by now, so that not even the first frame shows an old place.
    @ObservationIgnored var draws: () -> Void = {}

    @ObservationIgnored let motion = StageMotion()
    /// The open pages of each tab, which stay as they were left.
    @ObservationIgnored private let stacks = TabID.allCases.map { CardStack(tab: $0) }
    /// Whether the bar was opened on purpose while a page may still coast, which would fold it again.
    @ObservationIgnored private var coasting = false
    /// Where the finger took the player, while it holds it.
    @ObservationIgnored private(set) var grabbed: CGFloat?
    /// How far the finger went on past the end of the way the player was held on.
    @ObservationIgnored private var spare: CGFloat = 0
    @ObservationIgnored private var thaw: Task<Void, Never>?

    /// How the page scrolled last, which tells a quick scroll from a slow one.
    @ObservationIgnored private var stride = Stride()

    /// Whether a finger holds the page, or the page moves on without one.
    private enum Hold { case still, held, free }
    @ObservationIgnored private var hold = Hold.still

    /// How many closed pages are kept in all tabs. Each holds its rows and the covers on them.
    private static let most = 8
    /// The distance of scrolling that folds the bar all the way.
    private nonisolated static let foldTravel: CGFloat = 130
    /// The fastest the bar follows a page, in folds a second. A quicker page only sets it off.
    private static let foldLimit: CGFloat = 3.5
    /// How far a page has to turn back before a bar that was set off listens to it again.
    private static let turn: CGFloat = 6

    private struct Stride {
        var at: CFTimeInterval = 0
        /// In points a second.
        var speed: CGFloat = 0
        /// The same in folds a second.
        var pace: CGFloat { speed / Shell.foldTravel }
        /// How far the page went against the bar's own movement.
        var back: CGFloat = 0
        /// The pose a quick scroll sent the bar to.
        var goal: CGFloat?

        mutating func takes(_ step: CGFloat) {
            let now = CACurrentMediaTime()
            let passed = now - at
            at = now
            // The first step after a rest makes up for the way a finger goes before a page moves at all.
            let first = (step > 0 ? 1 : -1) * max(0, abs(step) - 12) * 60
            speed = passed > 0.1 ? first : speed * 0.4 + step / max(1.0 / 120, passed) * 0.6
        }
    }

    init() {
        motion.folds = { [weak self] in self?.folded = $0 }
        // The page underneath may stand at its top, where the bar is always open.
        for stack in stacks {
            stack.leaves = { [weak self] in self?.unfold() }
            stack.stored = { [weak self] in self?.trim() }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.forget() }
        }
    }

    /// Whether the player stands open with `mode` in its middle.
    func shows(_ mode: PlayerMode) -> Bool { covering && !travelling && self.mode == mode }

    func stack(_ tab: TabID) -> CardStack { stacks[tab.rawValue] }

    /// Takes every tab back to its first page at once, for another account.
    func clear() { stacks.forEach { $0.clear() } }

    /// Drops the closed pages that are kept, all of them or those `which` names.
    func forget(_ which: (Route) -> Bool = { _ in true }) {
        for stack in stacks { stack.forget { which($0.route) } }
    }

    /// Drops the pages that were closed first, once too many are kept.
    private func trim() {
        let kept = stacks.flatMap(\.kept).sorted { $0.closed > $1.closed }
        guard kept.count > Self.most else { return }
        let old = Set(kept.dropFirst(Self.most).map(\.id))
        for stack in stacks { stack.forget { old.contains($0.id) } }
    }

    /// Goes to the first tab, for whoever signs in after the last account is gone.
    func restart() {
        tab = .home
        unfold()
    }

    /// Answers a tap on the bar. A folded bar opens first, unless the button in it is `whole` and leads
    /// to another tab. The tab already shown goes back to its first page and then to its top.
    func tapped(_ target: TabID, whole: Bool = false) {
        Haptic.tick()
        if motion.goal(.fold) > 0.5, !whole || target == tab {
            unfold()
        } else if target != tab {
            dropKeyboard()
            tab = target
            unfold()
        } else if stack(tab).top != nil {
            stack(tab).home()
        } else {
            ascents[tab, default: 0] += 1
        }
    }

    /// Shows the tab under a finger that slides along the bar. It is `silent` where the finger felt the
    /// tabs on its way.
    func slid(to target: TabID, silent: Bool = false) {
        guard target != tab else { return }
        if !silent { Haptic.tick() }
        dropKeyboard()
        tab = target
    }

    /// Ends the typing, wherever it is. The field of a page that is left stays alive out of sight.
    func dropKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Opens a page in the current tab, from anywhere in the app. `cover` is the one that was
    /// tapped, where there was one, for the page to grow out of.
    func go(_ route: Route, from cover: CardSource? = nil) {
        if present { settle(open: false) }
        dropKeyboard()
        unfold()
        // A cover in a sheet leaves with that sheet, so no page grows out of it.
        stack(tab).open(route, from: cover?.tab == nil ? nil : cover)
    }

    /// Shows the first page of a tab, from anywhere in the app.
    func visit(_ target: TabID) {
        if present { settle(open: false) }
        dropKeyboard()
        unfold()
        tab = target
        stack(target).home()
    }

    /// Follows a page that scrolls under a finger or after it. `offset` counts from its top.
    func scrolled(to offset: CGFloat, by step: CGFloat) {
        if offset < 4 {
            if motion.goal(.fold) > 0 { spring(to: 0) }
            return
        }
        guard abs(step) < 400, !coasting, step != 0, hold != .still else { return }
        stride.takes(step)
        let here = motion.now(.fold)
        guard hold == .held else {
            // The bar ends its way by itself once the finger is up. The page only sends it off when it
            // still has far to go.
            let goal: CGFloat = step > 0 ? 1 : 0
            if motion.goal(.fold) != goal, landing(from: here, stride.pace) == goal { finish(to: goal, speed: stride.pace) }
            return
        }
        if let goal = stride.goal, motion.runs(.fold), motion.goal(.fold) == goal {
            stride.back = (step > 0) == (goal > 0) ? 0 : stride.back + abs(step)
            guard stride.back > Self.turn else { return }
        }
        stride.goal = nil
        stride.back = 0
        let goal: CGFloat = step > 0 ? 1 : 0
        let speed = stride.pace
        if abs(speed) > Self.foldLimit, (speed > 0) == (step > 0) {
            guard motion.goal(.fold) != goal || motion.runs(.fold) else { return }
            stride.goal = goal
            finish(to: goal, speed: speed)
            return
        }
        let next = min(1, max(0, here + step / Self.foldTravel))
        if next != motion.goal(.fold) || motion.runs(.fold) { motion.set(.fold, to: next) }
    }

    /// A page that was pulled past its end grew longer on its way back, so the rest of that way is
    /// not a scroll. The bar follows again once the page rests.
    func swings() { coasting = true }

    /// A finger is on the page. The bar follows it from where it is drawn as soon as it moves.
    func held() {
        hold = .held
        stride = Stride()
    }

    /// The finger moves the page, so a bar that was told to stay open listens again.
    func touched() {
        if hold != .held { held() }
        coasting = false
    }

    /// The finger is up. The bar goes on to an end at once, however slowly the page moves on.
    func lifted() {
        guard hold != .free else { return }
        hold = .free
        let fold = motion.goal(.fold)
        guard fold != 0, fold != 1 else { return }
        let moving = !coasting && CACurrentMediaTime() - stride.at < 0.08
        let speed = moving ? stride.pace : 0
        finish(to: landing(from: fold, speed), speed: speed)
    }

    /// The end the bar would come to rest nearer to if it slowed down the way a page does.
    private func landing(from fold: CGFloat, _ speed: CGFloat) -> CGFloat { fold + speed / 2 > 0.5 ? 1 : 0 }

    /// Takes the bar to an end from where it is drawn and at the speed it has.
    private func finish(to pose: CGFloat, speed: CGFloat) {
        // A whole way is never quicker than the eye, and the end of one never lingers.
        let curve = abs(pose - motion.now(.fold)) > 0.6 ? StageCurve.fold : .finish
        motion.spring([(.fold, pose)], curve.calm, speed: min(Self.foldLimit, max(-Self.foldLimit, speed)))
    }

    /// The page rests, with whatever moved it gone.
    func rested() {
        lifted()
        hold = .still
        coasting = false
    }

    /// Opens the bar and keeps it open until a finger scrolls a page again.
    func unfold() {
        guard motion.goal(.fold) > 0 else { return }
        coasting = true
        spring(to: 0)
    }

    private func spring(to pose: CGFloat) { motion.spring([(.fold, pose)], .fold.calm) }

    /// Grows the bar for the first song, or shrinks it when there is none any more.
    func seat(song: Bool, still: Bool) {
        let goal: CGFloat = song ? 1 : 0
        guard motion.goal(.song) != goal else { return }
        if still { motion.set(.song, to: goal) } else { motion.spring([(.song, goal)], .fold.calm) }
    }

    /// Makes room in the bar for the button for the devices while the music plays `away` from this phone, or takes it back.
    func lend(away: Bool, still: Bool) {
        let goal: CGFloat = away ? 1 : 0
        guard motion.goal(.away) != goal else { return }
        if still { motion.set(.away, to: goal) } else { motion.spring([(.away, goal)], .fold.calm) }
    }

    /// Has the lyrics stand where the song is, down to the letter, before anybody sees them.
    func glance() {
        glances += 1
        readies()
        draws()
    }

    /// Takes hold of the player where it is drawn, which may be halfway through a spring.
    /// While a comment is written the pull only puts the keyboard away.
    func grab() {
        guard !writing else { return dropKeyboard() }
        let here = min(1, motion.now(.open))
        if !present, mode == .lyrics { glance() }
        grabbed = here
        spare = 0
        motion.set(.open, to: here)
        present = true
        travelling = true
        // A player that is held for longer lives on under the finger.
        thaw?.cancel()
        thaw = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { travelling = false }
        }
    }

    /// Moves the held player so its top edge stays under the finger. `travel` is how far that edge
    /// goes between the two poses, which it never leaves. A finger that went on past one of them moves
    /// the player again as soon as it turns back.
    func drag(by distance: CGFloat, travel: CGFloat) {
        guard let grabbed else { return }
        let wanted = grabbed - distance / max(1, travel) - spare
        let next = min(1, max(0, wanted))
        spare += wanted - next
        if next != motion.goal(.open) { motion.set(.open, to: next) }
    }

    /// Lets go of the player. A small pull or a quick flick is enough to send it home, since
    /// putting the player away is the most common thing done to it.
    func release(speed: CGFloat, travel: CGFloat) {
        guard let grabbed else { return }
        let moved = motion.goal(.open) - grabbed
        let target: Bool =
            if abs(speed) > 220 {
                speed < 0
            } else if grabbed > 0.5 {
                moved > -0.14
            } else {
                moved > 0.14
            }
        let pace = -speed / max(1, travel)
        settle(open: target, speed: min(6, max(-6, pace)), abs(pace) < 2 ? .finish : .direct)
    }

    /// Springs the player open or shut. `speed` is the finger's, in whole ways a second. Without one
    /// the player keeps the speed it has.
    func settle(open target: Bool, speed: CGFloat? = nil, _ curve: StageCurve = .direct) {
        FrameMeter.watch(target ? "player opens" : "player closes")
        if target, !present, mode == .lyrics { glance() }
        grabbed = nil
        thaw?.cancel()
        motion.spring([(.open, target ? 1 : 0)], curve.calm, speed: speed) { [weak self] in
            self?.settled(target)
        }
        travelling = true
        present = true
        covering = target
        if target {
            dropKeyboard()
            step(aside: false)
        }
    }

    private func settled(_ opened: Bool) {
        present = opened
        covered = opened
        travelling = motion.runs(.corner)
        if !opened, aside {
            aside = false
            motion.set(.aside, to: 0)
        }
    }

    /// Takes in that a finger came down on the player or that the last one left it.
    func touch(_ down: Bool) {
        guard down != pressed else { return }
        pressed = down
        if !down { touches += 1 }
    }

    /// Takes the controls away from under lyrics that are read ahead, or brings them back. They stay
    /// for VoiceOver and Switch Control, which find nothing that is out of sight.
    func step(aside away: Bool) {
        guard aside != away, away || !writing else { return }
        if away, UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning || !(reading || writing) { return }
        aside = away
        motion.spring([(.aside, away ? 1 : 0)], StageCurve.direct.calm, ahead: false)
    }

    /// Takes in that the field for a comment took the keyboard or gave it back.
    func write(_ on: Bool) {
        guard writing != on else { return }
        writing = on
        step(aside: on)
    }

    /// Whether lyrics are on screen, which keeps the phone awake.
    var reading: Bool { covering && mode == .lyrics }
    /// Whether the lyrics follow the song.
    var singing: Bool { present && mode == .lyrics }

    /// Swaps the cover for the lyrics, the queue or the comments, or back when `target` already shows.
    /// `silent` leaves out the tick for a caller that gave one already.
    func show(_ target: PlayerMode, silent: Bool = false) {
        if target == .cover, mode == .cover { return }
        if !silent { Haptic.tick() }
        if writing { dropKeyboard() }
        let next = mode == target ? .cover : target
        FrameMeter.watch("player shows \(next)")
        if next == .lyrics { glance() }
        motion.spring(
            [
                (.corner, next == .cover ? 0 : 1), (.lyrics, next == .lyrics ? 1 : 0), (.queue, next == .queue ? 1 : 0),
                (.comments, next == .comments ? 1 : 0),
            ], StageCurve.small.calm
        ) { [weak self] in
            guard let self, !motion.runs(.open), grabbed == nil else { return }
            travelling = false
        }
        travelling = true
        mode = next
        step(aside: false)
    }
}

extension Animation {
    /// The same change without a bounce or a throw for people who asked the phone for less motion.
    @MainActor var calm: Animation {
        UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: 0.2) : self
    }
}
