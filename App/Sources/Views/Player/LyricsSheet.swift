import Observation
import SwiftUI

/// Timed lyrics made ready to be drawn, worked out once for a song.
final class Verses: Sendable {
    struct Verse: Sendable {
        let line: LyricsLine
        /// The line's own words, where the source times them.
        let song: KaraokeLine?
        let under: Under?
        /// The voices behind the line.
        let lanes: [Lane]
        /// Whether it stands against the right edge.
        let trailing: Bool
        /// How wide its longest word is at a size of one point.
        let widest: CGFloat
        let start: Double
        /// When its own words end, and when the last voice behind them does.
        let end: Double
        let sungEnd: Double
    }

    struct Lane: Sendable {
        let text: String
        let under: Under?
        let start: Double
        let end: Double
        let song: KaraokeLine?
    }

    /// The other text of a line or of a voice, which stands small beneath the main one.
    struct Under: Sendable {
        let text: String
        /// Its words, where the source times those of the line.
        let song: KaraokeLine?
    }

    let verses: [Verse]
    /// When they are sung.
    let cues: Cues
    let lyrics: Lyrics
    let mirrored: Bool

    init(_ lyrics: Lyrics) {
        let pace = KaraokeLine.pace(of: lyrics.lines) { $0.words }
        let underPace = KaraokeLine.pace(of: lyrics.lines) { $0.under?.words ?? [] }
        let mirrored = lyrics.lines.readRightToLeft
        func end(_ words: [LyricsWord], _ given: UInt64?, from start: UInt64) -> Double {
            let last = words.last { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            return Double(max(last.map { max($0.endMs, $0.startMs) } ?? given ?? start, start)) / 1000
        }
        func under(_ text: LyricsText?, from start: UInt64, end: Double) -> Under? {
            guard let text, !text.text.isEmpty else { return nil }
            return Under(
                text: text.text,
                song: text.words.isEmpty
                    ? nil : KaraokeLine(text: text.text, startMs: start, words: text.words, end: end, pace: underPace))
        }
        let verses = lyrics.lines.map { line in
            let ends = end(line.words, line.endMs, from: line.startMs)
            let lanes = line.backing.map { lane in
                let ends = end(lane.words, lane.endMs, from: lane.startMs)
                return Lane(
                    text: lane.text, under: under(lane.under, from: lane.startMs, end: ends),
                    start: Double(lane.startMs) / 1000, end: ends,
                    song: lane.words.isEmpty
                        ? nil : KaraokeLine(text: lane.text, startMs: lane.startMs, words: lane.words, end: ends, pace: pace))
            }
            return Verse(
                line: line,
                song: line.words.isEmpty
                    ? nil : KaraokeLine(text: line.text, startMs: line.startMs, words: line.words, end: ends, pace: pace),
                under: under(line.under, from: line.startMs, end: ends), lanes: lanes, trailing: line.counter != mirrored, widest: LyricsType.widest(line.text),
                start: Double(line.startMs) / 1000, end: ends,
                sungEnd: lanes.reduce(ends) { max($0, $1.end) })
        }
        self.verses = verses
        cues = Cues(
            verses.map { verse in
                Cues.Cue(
                    start: verse.start, end: verse.end, sungEnd: verse.sungEnd,
                    worded: verse.song != nil || verse.lanes.contains { $0.song != nil }, voices: !verse.lanes.isEmpty)
            })
        self.lyrics = lyrics
        self.mirrored = mirrored
    }
}

/// Something that lies on the sheet, such as a line. A view reads only its own, so a line that
/// changes redraws nothing else.
@MainActor
@Observable
final class Spot {
    /// How far below the start of the scrolled text it is drawn.
    fileprivate(set) var y: CGFloat = 0
    /// Whether it is close enough to the pane to be drawn at all.
    fileprivate(set) var near = false
    /// Whether any of it is in the pane.
    fileprivate(set) var inside = false
    /// How far out of focus it is, from 0 at the sung line to 1 at an edge.
    fileprivate(set) var haze: CGFloat = 0
    fileprivate(set) var sung = false
    fileprivate(set) var played = false
    /// Whether its letters move.
    fileprivate(set) var moving = false
    /// Whether it is still sung under a later line.
    fileprivate(set) var under = false
    /// Whether the listener reads ahead, and whether a finger holds the seek bar.
    fileprivate(set) var browsed = false
    fileprivate(set) var passed = false

    /// What a line shows apart from its place.
    fileprivate struct Look: Equatable {
        var sung = false
        var played = false
        var moving = false
        var under = false
        var browsed = false
        var passed = false
        var haze: CGFloat = 0
    }

    /// What was written last. A long song has hundreds of lines to compare in every frame, and reading
    /// what views observe costs more than a plain value does.
    @ObservationIgnored private var look = Look()
    @ObservationIgnored private var place: (y: CGFloat, near: Bool, inside: Bool) = (0, false, false)

    /// What it is to show, which a line too far away to be drawn takes on only as it comes closer.
    @ObservationIgnored private var wanted = Look()

    /// Whether it takes on what it shows while it comes into reach, which nobody has to see happen. A
    /// transaction without animations would tell as much, but has SwiftUI work off every line by itself.
    @ObservationIgnored private(set) var arrives = false

    /// How far down it is and whether it is drawn there, for the sheet to reckon with.
    fileprivate var stands: (y: CGFloat, near: Bool) { (place.y, place.near) }

    /// A line far away stays as it is, so that a change of the whole sheet costs only what is in sight.
    /// The sung one changes at once wherever it is, since its height does.
    fileprivate func wear(_ next: Look) {
        wanted = next
        arrives = false
        if place.near || next.sung != look.sung { put(next) }
    }

    /// Less than this is a sum that came out a little different, and no movement.
    fileprivate static let least: CGFloat = 0.005

    /// Writes only what differs, as every write redraws.
    private func put(_ wanted: Look) {
        var next = wanted
        // Nobody sees letters move out there.
        if !place.near { next.moving = false }
        guard next != look else { return }
        if next.sung != look.sung { sung = next.sung }
        if next.played != look.played { played = next.played }
        if next.moving != look.moving { moving = next.moving }
        if next.under != look.under { under = next.under }
        if next.browsed != look.browsed { browsed = next.browsed }
        if next.passed != look.passed { passed = next.passed }
        if next.haze != look.haze { haze = next.haze }
        look = next
    }

    /// Goes to `y`, or stays where it is while it is too far away to be drawn.
    fileprivate func stand(at y: CGFloat, near: Bool, inside: Bool) {
        if near, abs(place.y - y) > Self.least {
            place.y = y
            self.y = y
        }
        if place.near != near {
            place.near = near
            self.near = near
            arrives = near
            put(wanted)
        }
        if place.inside != inside {
            place.inside = inside
            self.inside = inside
        }
    }
}

/// A long wait that shows, with the dots in the room made for it.
@MainActor
@Observable
final class Rest: Identifiable {
    /// The line it leads up to.
    let index: Int
    /// Whether the wait began in front of the listener.
    let fresh: Bool
    fileprivate(set) var y: CGFloat = 0
    /// Whether its room is open. Without one the dots have no place to stand.
    fileprivate(set) var open = true

    fileprivate init(index: Int, fresh: Bool) { (self.index, self.fresh) = (index, fresh) }
}

/// What the scroll bar shows of the sheet. How much of the text is in view hardly ever changes, and how far
/// down it is does with every frame, so each has readers of its own.
@MainActor
@Observable
final class SheetExtent {
    private(set) var seen: CGFloat = 1
    private(set) var along: CGFloat = 0

    /// `along` is left as it is without `moves`, so that a text nobody scrolls redraws no bar.
    func take(_ next: LyricsExtent, moves: Bool = true) {
        // Heights that come in while the text is scrolled change it by less than anyone sees.
        if abs(next.seen - seen) > 0.002 { seen = next.seen }
        if moves, next.along != along { along = next.along }
    }
}

/// Runs the sheet of timed lines with the song and hands every line its place. `SheetMotion` decides
/// where that is.
///
/// A sheet nobody sees is put where the song is at once, now and then and once more right before it
/// comes on screen. While the player travels it goes on with the song, but builds no lines.
@MainActor
@Observable
final class SheetModel {
    let sheet: Verses
    /// The song it belongs to. The sheet stands still under any other while it leaves the screen.
    private let track: String?
    let lines: [Spot]
    /// Where the credits under the last line are.
    let credits = Spot()
    private(set) var rest: Rest?
    /// The lines that are built, first those in view. The others come a few at a time, as a whole
    /// song at once would hold up whatever the finger does next.
    private(set) var built = 0..<0
    /// Whether the lines in view are measured and the sheet stands where the song is.
    private(set) var placed = false
    /// Set while the listener reads ahead with a finger, which brings every line into focus.
    private(set) var browsing = false
    /// Set while a finger holds the seek bar, which also has every line in focus to be read in passing.
    private(set) var scrubbing = false
    /// What the scroll bar shows. It is kept up only while the listener reads ahead.
    let extent = SheetExtent()
    /// How far the text can be scrolled in all.
    private(set) var way: CGFloat = 0

    @ObservationIgnored private var motion: SheetMotion
    /// How far down lines answer a finger, which is further while the controls are away.
    @ObservationIgnored var reach: CGFloat = 0 { didSet { if reach != oldValue { reached() } } }
    /// How far down lines are drawn. It stays far until the controls are back, as the lines under
    /// them fade out with the end of the page and must not be gone before that.
    @ObservationIgnored private var depth: CGFloat = 0
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private var link: SheetLink?
    /// The scroll view the text lies in, which moves it under a finger. The song moves it otherwise.
    @ObservationIgnored fileprivate(set) weak var bed: SheetBed.Hook?
    /// How far that is scrolled by what the lines are placed with.
    @ObservationIgnored private var offset: CGFloat = 0
    /// Until when lines still come into focus or go out of it. The screen goes on at its full rate for that,
    /// which it does only as long as something asks for it.
    @ObservationIgnored private var lively = 0.0
    /// Whether lines under the controls still wait to be drawn for the first time.
    @ObservationIgnored private var owing = false
    /// Whether nobody has seen the sheet since it was last put in its place.
    @ObservationIgnored private var unseen = true
    /// Whether the listener asked the phone for less motion, which puts everything in place at once.
    @ObservationIgnored var still = false

    init(_ sheet: Verses, of track: String?) {
        (self.sheet, self.track) = (sheet, track)
        lines = sheet.verses.map { _ in Spot() }
        motion = SheetMotion(sheet.cues, Self.measures(1, pixel: 1.0 / 3))
    }

    /// How long a line takes at most to come into focus or go out of it.
    private static let change = 0.45

    private static func measures(_ share: CGFloat, pixel: CGFloat) -> SheetMotion.Measures {
        .init(
            gap: LyricsType.gap * share, dots: LyricsType.dots.height * share, guess: LyricsType.size * share * 1.8, pixel: pixel)
    }

    private var clock: Double { CACurrentMediaTime() }

    /// Takes in the room over the controls, how large the text is and how large a pixel of the screen.
    func fit(_ height: CGFloat, share: CGFloat, pixel: CGFloat) {
        motion.fit(height, Self.measures(share, pixel: pixel))
        if placed { show() }
    }

    /// Notes how tall a line is, which changes when the voices behind it show.
    func measured(_ index: Int, _ tall: CGFloat) {
        motion.measured(index, tall)
        guard placed else { return }
        if unseen || still, !browsing { motion.land() }
        show()
        run()
    }

    /// Keeps the sheet with the song until the task ends.
    func follow(_ player: Player, _ shell: Shell) async {
        while !Task.isCancelled {
            guard player.track?.key == track else {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }
            if !shell.travelling {
                build(at: player.position(at: .now))
                if !shell.singing { sleep() }
            }
            if unseen {
                if !placed || shell.present || shell.mode == .lyrics { stand(player) }
                unseen = !placed || !shell.singing
            } else {
                hear(player)
            }
            let grows = !placed || built.count < lines.count
            try? await Task.sleep(for: .milliseconds(grows ? 8 : unseen ? 200 : player.isPlaying ? 25 : 50))
        }
    }

    /// Takes in where the song is, or where a finger holds its seek bar. Such a finger is followed in
    /// the frame it moves in, without waiting for the next look at the song.
    func hear(_ player: Player) {
        guard !unseen, placed, player.track?.key == track else { return }
        let held = player.scrubbed
        let turned = scrubbing != (held != nil)
        if turned { scrubbing = held != nil }
        let news = if let held {
            motion.scrub(to: held)
        } else {
            motion.see(player.position(at: .now), seek: player.sought, playing: player.isPlaying, at: clock)
        }
        guard news || turned else { return }
        if still, !motion.browsing { motion.land() }
        show()
        run()
    }

    /// The sheet goes out of sight, which ends the reading ahead.
    func sleep() {
        unseen = true
        if scrubbing { scrubbing = false }
        link = nil
    }

    /// Puts the sheet where the song is before it comes on screen. One that never left it goes on.
    func wake(_ player: Player) {
        guard unseen, placed, player.track?.key == track else { return }
        stand(player)
        unseen = false
    }

    private func stand(_ player: Player) {
        guard motion.stand(at: player.position(at: .now), seek: player.sought, playing: player.isPlaying, clock: clock)
        else { return }
        var calm = Transaction()
        calm.disablesAnimations = true
        withTransaction(calm) { show() }
    }

    /// Builds the lines in view at once and then a few more on either side.
    private func build(at now: Double) {
        guard built.count < lines.count else { return }
        guard placed else { return extend(to: motion.window(at: now)) }
        extend(to: max(0, built.lowerBound - 3)..<min(lines.count, built.upperBound + 3))
    }

    private func extend(to range: Range<Int>) {
        let wanted = built.isEmpty ? range : min(built.lowerBound, range.lowerBound)..<max(built.upperBound, range.upperBound)
        if wanted != built { built = wanted }
    }

    /// Goes to a line the listener tapped, before the core has heard of it.
    func aim(at index: Int) {
        motion.aim(at: index, clock: clock)
        if still { motion.land() }
        show()
        run()
    }

    private func reached() {
        closing?.cancel()
        if reach < depth {
            closing = Task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                depth = reach
                if placed { draw() }
            }
        } else {
            depth = reach
        }
        if placed {
            draw()
            run()
        }
    }

    /// Hands every line what it shows and where it goes.
    private func show() {
        let moment = motion.moment
        let pin = motion.height * SheetMotion.pin
        if placed != motion.placed { placed = motion.placed }
        if browsing != motion.browsing { browsing = motion.browsing }
        lively = clock + Self.change
        for (index, spot) in lines.enumerated() {
            let sung = index == moment.line && moment.pause == nil
            let travel = motion.goals[index] - pin
            let reach = travel >= 0 ? motion.height - pin : pin
            spot.wear(
                Spot.Look(
                    sung: sung, played: index < moment.line || index == moment.line && moment.pause != nil,
                    moving: moment.moving.contains(index), under: moment.under.contains(index),
                    browsed: browsing, passed: scrubbing,
                    haze: browsing || sung ? 0 : pow(min(1, abs(travel) / max(1, reach)), 0.45)))
        }
        if rest?.index != moment.pause { rest = moment.pause.map { Rest(index: $0, fresh: !unseen) } }
        if let rest, rest.open != moment.open { rest.open = moment.open }
        draw()
    }

    /// Draws everything where it is by now.
    private func draw() {
        let height = motion.height
        let tops = motion.tops
        // Under a finger the scroll view says how far it is, and with the song it is told.
        if !motion.browsing {
            offset = motion.scroll
            bed?.scroll(to: offset)
        }
        if abs(way - motion.way) > 0.5 { way = motion.way }
        var inView: Range<Int>?
        var spare = 1
        owing = false
        for (index, y) in tops.enumerated() {
            let spot = index < lines.count ? lines[index] : credits
            let tall = motion.height(of: index) ?? 80
            var near = y < depth + height * 0.2 && y + tall > -height * 0.2
            // The first drawing of a line takes a while. Those that come out from under the controls do so
            // one after the other, and have theirs in frames of their own.
            if near, !spot.stands.near, y > height {
                if spare > 0 || unseen { spare -= 1 } else { (near, owing) = (false, true) }
            }
            if near, index < lines.count { inView = (inView?.lowerBound ?? index)..<index + 1 }
            spot.stand(at: y + offset, near: near, inside: y < reach && y + tall > 0)
        }
        // A listener may be quicker than the building.
        if let inView, built.count < lines.count { extend(to: inView) }
        if let rest, let y = motion.dots, abs(rest.y - y - offset) > Spot.least { rest.y = y + offset }
        extent.take(motion.extent, moves: browsing)
    }

    /// Goes on drawing for as long as something moves.
    private func run() {
        guard link == nil, !unseen, busy else { return }
        link = SheetLink { [weak self] passed in self?.tick(passed) }
    }

    private var busy: Bool { motion.moves || motion.held || owing || clock < lively }

    private func tick(_ passed: Double) {
        if motion.held, bed?.scrolls != true { motion.release(at: clock) }
        motion.step(passed)
        draw()
        if !busy { link = nil }
    }

    // A finger reads ahead.

    /// How far the sheet is scrolled. The give at either end is not reading.
    private var read: CGFloat { min(max(0, motion.scroll), motion.way) }

    /// Goes along with the scroll view, in the very frame it moves in. The lines keep their places in it,
    /// so there is hardly more to do than to see which ones are in view.
    fileprivate func scrolled(to place: CGFloat, _ tell: (_ begins: Bool, _ place: CGFloat) -> Void) {
        guard placed, !unseen, place != offset else { return }
        if !motion.held {
            let reads = motion.browsing
            motion.grab()
            tell(true, read)
            if !reads { show() }
        }
        motion.scrolled(by: place - offset)
        offset = place
        draw()
        run()
        tell(false, read)
    }

    /// Puts the text back where the song has it after a layout has moved it.
    fileprivate func settles() { if !motion.browsing { bed?.scroll(to: offset) } }
}

/// Lies in the scroll view of the timed lines and stands between it and the sheet. It is the system's own
/// scroll view, so a finger finds the same coasting, the same give and the same stop at a touch as in any
/// other list.
struct SheetBed: UIViewRepresentable {
    let model: SheetModel
    /// How tall the scroll view is.
    let height: CGFloat
    let reader: LyricsReader

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player

    func makeUIView(context: Context) -> Hook { Hook(model) }

    func updateUIView(_ hook: Hook, context: Context) {
        hook.tell = { [reader, shell, player] begins, place in
            if begins { reader.begins(at: place) } else { reader.reaches(place, shell, playing: player.wantsPlay) }
        }
        hook.tapped = { [shell] in shell.step(aside: false) }
        hook.height = height
        hook.foot.isHidden = !shell.aside
        hook.follow()
    }

    final class Hook: UIView {
        /// The end of the screen, where the controls are looked for once they are gone. A tap brings them back
        /// and a drag scrolls, as everywhere else in the list.
        let foot = UIView()
        fileprivate var tell: (Bool, CGFloat) -> Void = { _, _ in }
        fileprivate var tapped: () -> Void = {}
        fileprivate var height: CGFloat = 0
        private static let tall: CGFloat = 72

        private let model: SheetModel
        private weak var list: UIScrollView?
        private var watches: [NSKeyValueObservation] = []
        /// Set while the song scrolls, which is not to be taken for a finger.
        private var writes = false

        fileprivate init(_ model: SheetModel) {
            self.model = model
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            foot.isHidden = true
            foot.isAccessibilityElement = false
            foot.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("made in code only") }

        @objc private func tap() { tapped() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var next = superview
            while let here = next, !(here is UIScrollView) { next = here.superview }
            guard window != nil, let found = next as? UIScrollView else { return }
            model.bed = self
            guard found !== list else { return model.settles() }
            list = found
            found.addSubview(foot)
            watches = [
                found.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.moved() } },
                found.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.model.settles() } },
            ]
            model.settles()
        }

        /// Whether a finger scrolls the text, it still coasts from one or VoiceOver turns it.
        fileprivate var scrolls: Bool {
            guard let list else { return false }
            return list.isTracking || list.isDragging || list.isDecelerating || list.isScrollAnimating
        }

        private func moved() {
            guard let list, !writes, scrolls || UIAccessibility.isVoiceOverRunning else { return }
            model.scrolled(to: list.bounds.minY, tell)
            follow()
        }

        /// Scrolls to exactly `place`. The scroll view's own offset takes only whole pixels, which a slow way
        /// would cross in jerks.
        fileprivate func scroll(to place: CGFloat) {
            guard let list, list.bounds.minY != place else { return }
            writes = true
            // A text that still coasts would go on from there.
            if list.isDecelerating { list.setContentOffset(list.contentOffset, animated: false) }
            list.bounds.origin.y = place
            writes = false
            follow()
        }

        /// Keeps the foot at the end of the screen.
        fileprivate func follow() {
            guard let list, !foot.isHidden else { return }
            let place = CGRect(x: 0, y: list.bounds.minY + height - Self.tall, width: list.bounds.width, height: Self.tall)
            if foot.frame != place { foot.frame = place }
            if list.subviews.last !== foot { list.bringSubviewToFront(foot) }
        }
    }
}

/// Calls back before each frame with the seconds since the one before, until it is let go. The first
/// frame only starts the count, as whatever set the sheet going also has the lines drawn anew in it.
/// That may take longer than a frame, and a sheet already on its way would stand still for as long.
@MainActor
private final class SheetLink {
    private final class Target: NSObject {
        let act: @MainActor (Double) -> Void
        private var started = false
        private var due: CFTimeInterval?

        init(_ act: @escaping @MainActor (Double) -> Void) { self.act = act }

        @MainActor @objc func frame(_ link: CADisplayLink) {
            guard started else { return started = true }
            let passed = link.targetTimestamp - (due ?? link.timestamp)
            due = link.targetTimestamp
            act(min(1.0 / 20, max(0, passed)) * FrameMeter.pace)
        }
    }

    private nonisolated(unsafe) let link: CADisplayLink

    init(_ act: @escaping @MainActor (Double) -> Void) {
        link = CADisplayLink(target: Target(act), selector: #selector(Target.frame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
    }

    deinit { link.invalidate() }
}
