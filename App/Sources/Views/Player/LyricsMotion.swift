import Foundation

/// When the lines of a song are sung, which is all the sheet has to know about their words.
struct Cues: Sendable {
    struct Cue: Sendable {
        var start: Double
        /// When its own words end, and when the last voice behind them does.
        var end: Double
        var sungEnd: Double
        /// Whether its letters light up one after the other.
        var worded = false
        /// Whether there are voices behind it, which show only while it is sung.
        var voices = false
    }

    let cues: [Cue]
    /// When everything before a line has been sung, which may be later than the end of the line
    /// right before it.
    private let hush: [Double]

    init(_ cues: [Cue]) {
        self.cues = cues
        var last = 0.0
        hush = cues.map { cue in
            defer { last = max(last, cue.sungEnd) }
            return last
        }
    }

    /// Where the silence before a line starts.
    func rest(before index: Int) -> Double { hush[index] }

    /// What of the song is being sung `now` seconds into it.
    func moment(at now: Double) -> Moment {
        var next = Moment()
        next.line = cues.lastIndex { $0.start <= now } ?? -1
        let ahead = next.line + 1
        if ahead < cues.count {
            let (from, to) = (hush[ahead], cues[ahead].start)
            if to - from >= Moment.longPause, now >= from {
                next.pause = ahead
                next.open = now < to - Moment.closing
            }
        }
        for index in max(0, next.line - 3)...max(0, next.line) where index < cues.count {
            let cue = cues[index]
            if cue.worded, now >= cue.start, index == next.line && next.pause == nil || now < cue.sungEnd + Moment.tail {
                next.moving.insert(index)
            }
            if index < next.line, now < cue.end { next.under.insert(index) }
        }
        return next
    }
}

/// The last time the listener sent the song somewhere, which tells a seek from a place put right.
struct Seek: Equatable {
    var count = 0
    var place = 0.0
}

/// What of the song is being sung.
struct Moment: Equatable {
    /// The line sung now, or the last one that was. Minus one before the first.
    var line = -1
    /// The line a long wait leads up to, while that wait lasts.
    var pause: Int?
    /// Whether the sheet still makes room for that wait. It closes just before the line starts.
    var open = false
    /// The lines whose letters still move, which may be more than the sung one.
    var moving: Set<Int> = []
    /// The lines still being sung under a later one.
    var under: Set<Int> = []

    /// The shortest silence that shows as a pause of its own.
    static let longPause: Double = 5
    /// How long before the next line the room of a pause closes.
    static let closing: Double = 0.32
    /// How long a line's letters go on moving after its last word.
    static let tail: Double = 1.25

    /// The line the sheet keeps in its place, which during a wait is the one after it.
    var focus: Int { pause ?? max(0, line) }

    /// Whether every line has the same place in both. They may still differ in the letters that move.
    func places(like other: Moment) -> Bool { line == other.line && pause == other.pause && open == other.open }
}

/// When the letters of a sung line and the dots of a wait are drawn anew, and for which moment.
struct Pen: Equatable {
    /// Whether they stand still, which is as long as the song does or nobody sees them.
    let rests: Bool
    /// The least time from one drawing to the next. The moving player is one picture that is made
    /// again with each of them, so there they are fewer.
    let pause: Double?

    init(playing: Bool, seen: Bool, travelling: Bool) {
        rests = !playing || !seen
        pause = travelling ? 1.0 / 30 : nil
    }

    /// The moment to draw. `frame` is what the timeline says, which after a rest may still be the
    /// moment the rest began.
    func moment(_ frame: Date, now: Date) -> Date {
        rests || abs(frame.timeIntervalSince(now)) > 0.05 ? now : frame
    }
}

/// How much of the lyrics shows and how far down that is, both from 0 to 1.
struct LyricsExtent: Equatable {
    var seen: CGFloat = 1
    var along: CGFloat = 0

    init() {}

    /// `way` is how far the text can be scrolled in all, `gone` how far it is, and `height` how much
    /// of it shows at once. A text pulled past an end counts as standing there.
    init(gone: CGFloat, way: CGFloat, height: CGFloat) {
        guard way > 0, height > 0 else { return }
        seen = height / (height + way)
        along = min(1, max(0, gone / way))
    }
}

/// Where everything on the sheet of timed lyrics is, frame by frame. It knows nothing of views or
/// clocks, which hand it the place of the song, the heights of the lines and the time.
///
/// One line is the anchor and has a place on the screen, which a spring or a finger moves. Every
/// other line hangs on it by the heights in between, so no line can pass another, and a height that
/// changes elsewhere never moves the anchor. While the song leads, the anchor is the sung line.
/// While a finger does, it is the first line in view. On top of that the lines further on trail
/// behind, and `straighten` keeps them from trailing into each other.
struct SheetMotion {
    /// How the sheet gets to its next place. The figures are the desktop's.
    struct Way: Equatable {
        var stiffness: CGFloat = 170
        var damping: CGFloat = 23
        /// How much of the sheet's way the lowest line trails it by.
        var trail: CGFloat = 0.9

        /// From one line to the next with the song.
        static let walk = Way()
        /// To a place the listener asked for, with the lines closer together.
        static let jump = Way(trail: 0.27)
    }

    /// How far from its place and how fast, in points and points a second, something may still be when
    /// it is put there. That is so little of a pixel that nobody sees the last step.
    private static let near: CGFloat = 0.005
    private static let slow: CGFloat = 0.2

    /// A length on its way to another.
    private struct Room {
        var now: CGFloat = 0
        var goal: CGFloat = 0
        var speed: CGFloat = 0

        var calm: Bool { abs(now - goal) < SheetMotion.near && abs(speed) < SheetMotion.slow }

        mutating func land() { (now, speed) = (goal, 0) }

        mutating func step(_ dt: CGFloat) {
            guard now != goal || speed != 0 else { return }
            speed += (Way.walk.stiffness * (goal - now) - Way.walk.damping * speed) * dt
            now = max(0, now + speed * dt)
        }
    }

    /// A line, or the credits after the last one.
    private struct Row {
        /// How tall it was measured.
        var height: CGFloat?
        /// Whether it is sung, and whether voices behind it are about to come or go with that.
        var sung = false
        var turned = false
        /// The room it takes and the room of a wait before it.
        var tall = Room()
        var pad = Room()
        /// How far it trails its place, and how fast that changes on its own.
        var lag: CGFloat = 0
        var drift: CGFloat = 0
        /// How far down the sheet it is, 0 at the edge the sheet moves to.
        var along: CGFloat = 0
        var alongGoal: CGFloat = 0

        var calm: Bool { abs(lag) < SheetMotion.near && abs(drift) < SheetMotion.slow && tall.calm && pad.calm }
    }

    /// The measures of the sheet, which follow the size of its text. Every length is a whole number of
    /// pixels. Lines pass between them on their way, but come to rest where their text is sharp.
    struct Measures: Equatable {
        /// The space from one line to the next.
        let gap: CGFloat
        /// How tall the row of dots in a wait is.
        let dots: CGFloat
        /// A line that was never measured counts as this tall.
        let guess: CGFloat
        /// How large a pixel of the screen is.
        let pixel: CGFloat

        init(gap: CGFloat, dots: CGFloat, guess: CGFloat = 40, pixel: CGFloat = 1.0 / 3) {
            self.gap = Self.whole(gap, pixel)
            self.dots = Self.whole(dots, pixel)
            self.guess = Self.whole(guess, pixel)
            self.pixel = pixel
        }

        private static func whole(_ length: CGFloat, _ pixel: CGFloat) -> CGFloat { (length / pixel).rounded() * pixel }

        /// The closest length of whole pixels.
        func whole(_ length: CGFloat) -> CGFloat { Self.whole(length, pixel) }

        var room: CGFloat { dots + gap }
        /// How much of a gap may close while lines trail.
        var give: CGFloat { gap * 0.5 }
    }

    let cues: Cues
    /// What is being sung.
    private(set) var moment = Moment()
    /// Whether the lines in view are measured and stand where the song is.
    private(set) var placed = false
    /// Whether the listener reads ahead with a finger.
    private(set) var browsing = false
    /// Where each line's top is drawn, the credits last.
    private(set) var tops: [CGFloat]
    /// Where each comes to rest.
    private(set) var goals: [CGFloat]
    /// Whether anything still moves.
    private(set) var moves = false

    /// The room over the controls. The place of the sung line is reckoned from it.
    private(set) var height: CGFloat = 0
    private(set) var measures: Measures

    private var rows: [Row]
    /// The line everything hangs on, with the place of its room on the screen.
    private var anchor = 0
    private var place: CGFloat = 0
    private var goal: CGFloat = 0
    private var speed: CGFloat = 0
    private var pace = Way.walk

    /// The place the song was last seen at.
    private var last: Double?
    private var sought: Seek?
    /// The place the listener sent the song to, until it is heard from there.
    private var awaited: (place: Double, since: Double)?
    /// How long it has played since then, and when that was last counted.
    private var played = 0.0
    private var asked: Double?
    /// When a sheet left alone goes back to the song.
    private var returns: Double?

    /// How far down the pane the sung line is kept, with room for one line before it.
    static let pin: CGFloat = 0.16
    /// How far the reported place may fall back without a seek. The player counts on by itself for
    /// 1.5 seconds when no report comes, and the next one may take all of that back.
    static let slack = 1.6
    /// How long the song may take to be heard from where it was sent.
    static let patience = 2.0
    /// How long the listener's place is kept after the finger let go.
    static let stay = 4.0

    init(_ cues: Cues, _ measures: Measures) {
        self.cues = cues
        self.measures = measures
        rows = [Row](repeating: Row(), count: cues.cues.count + 1)
        tops = [CGFloat](repeating: 0, count: rows.count)
        goals = tops
        for index in rows.indices.dropLast() { rows[index].tall = Room(now: measures.guess, goal: measures.guess) }
    }

    private var lines: Range<Int> { 0..<rows.count - 1 }

    // What it is told.

    /// Takes in the room the lines have and the measures of their text.
    mutating func fit(_ height: CGFloat, _ measures: Measures) {
        guard height != self.height || measures != self.measures else { return }
        self.height = height
        self.measures = measures
        if placed { arrange(nil) }
    }

    func height(of index: Int) -> CGFloat? { rows[index].height }

    /// Notes how tall a line is. Voices that join the sung line get their room on a spring. Any other
    /// change is the text itself, which is drawn at its new size already.
    mutating func measured(_ index: Int, _ height: CGFloat) {
        let tall = measures.whole(height)
        guard rows.indices.contains(index), rows[index].height != tall else { return }
        let before = rows[index].height
        rows[index].height = tall
        rows[index].tall.goal = tall
        if !rows[index].turned || before == nil { rows[index].tall.land() }
        // A height from before the last turn may still arrive while a finger on the seek bar goes back
        // and forth over the line. The one that belongs to the turn is yet to come then.
        if before.map({ (tall > $0) == rows[index].sung }) ?? true { rows[index].turned = false }
        guard placed else { return }
        settle()
        moves = true
    }

    /// The lines that show when the sheet stands at a moment of the song, reckoned from the heights
    /// known so far.
    func window(at now: Double) -> Range<Int> { window(cues.moment(at: now).focus) }

    private func window(_ focus: Int) -> Range<Int> {
        guard !lines.isEmpty else { return 0..<0 }
        var (low, high) = (min(focus, lines.upperBound - 1), min(focus, lines.upperBound - 1))
        var above = height * (Self.pin + 0.2)
        while low > 0, above > 0 {
            low -= 1
            above -= rows[low].tall.goal + measures.gap
        }
        var below = height * (1.45 - Self.pin)
        while high < lines.upperBound, below > 0 {
            below -= rows[high].tall.goal + measures.gap
            high += 1
        }
        return low..<high
    }

    /// Puts the sheet where the song is, at once, for the time nobody sees it. The first time that
    /// has to wait until the lines in view are measured.
    mutating func stand(at reported: Double, seek: Seek, playing: Bool, clock: Double) -> Bool {
        guard placed || height > 0 && window(at: reported).allSatisfy({ rows[$0].height != nil }) else { return false }
        let next = cues.moment(at: heard(reported, seek: seek, playing: playing, at: clock).now)
        guard !placed || next != moment || browsing || moves else { return true }
        (returns, browsing, placed, moment) = (nil, false, true, next)
        arrange(nil)
        return true
    }

    /// Takes in where the song is. Answers whether anything on the sheet
    /// changes.
    mutating func see(_ reported: Double, seek: Seek, playing: Bool, at clock: Double) -> Bool {
        guard placed else { return false }
        let (now, since, sought) = heard(reported, seek: seek, playing: playing, at: clock)
        let returning = returns.map { clock >= $0 } ?? false
        if returning { (returns, browsing) = (nil, false) }
        let next = cues.moment(at: now)
        guard returning || next != moment else { return false }
        let stays = !returning && next.places(like: moment)
        moment = next
        // Arranged anew on its way, the sheet would brake and set off again.
        if stays { return true }
        arrange(browsing ? pace : returning || sought || since < 0 || since >= 1 ? .jump : .walk)
        return true
    }

    /// Goes along with a finger on the seek bar, which may go either way at any speed. Answers whether
    /// anything on the sheet changes.
    mutating func scrub(to place: Double) -> Bool {
        guard placed else { return false }
        let next = cues.moment(at: place)
        let returning = browsing
        (returns, browsing, awaited, last) = (nil, false, nil, place)
        guard returning || next != moment else { return false }
        let stays = !returning && next.places(like: moment)
        moment = next
        if !stays { arrange(.jump) }
        return true
    }

    /// Tells the place the sheet goes by from the reported one. After a seek that is the place the song
    /// was sent to until it is heard from there, and a small step back only waits.
    private mutating func heard(
        _ reported: Double, seek: Seek, playing: Bool, at clock: Double
    ) -> (now: Double, since: Double, sought: Bool) {
        var now = max(0, reported)
        let sought = self.sought.map { $0 != seek } ?? false
        if sought { (awaited, played) = ((max(0, seek.place), clock), 0) }
        self.sought = seek
        if let wish = awaited {
            // The player itself says the wished place until a report comes, which proves nothing yet.
            if playing { played += clock - max(asked ?? clock, wish.since) }
            let near = now >= wish.place && now < wish.place + played + 0.3
            // A song that has not played since cannot be further than its place.
            if near && played > 0 && now > wish.place + 0.05 || clock - wish.since > Self.patience {
                awaited = nil
            } else if !near || played == 0 && !playing {
                now = wish.place
            }
        }
        asked = clock
        let since = last.map { now - $0 } ?? 0
        if !sought, since < 0, since > -Self.slack, let last { now = last }
        last = now
        return (now, since, sought)
    }

    /// Goes to a line the listener tapped, before the core has heard of it.
    mutating func aim(at index: Int, clock: Double) {
        guard placed, lines.contains(index) else { return }
        let start = cues.cues[index].start
        (returns, browsing, last) = (nil, false, start)
        (awaited, played) = ((start, clock), 0)
        moment = cues.moment(at: start)
        arrange(.jump)
    }

    /// Puts everything where it goes, for a sheet nobody sees or a listener who wants less motion.
    mutating func land() {
        (place, speed) = (goal, 0)
        for index in rows.indices {
            rows[index].tall.land()
            rows[index].pad.land()
            (rows[index].lag, rows[index].drift) = (0, 0)
        }
        moves = false
        draw()
    }

    // How it moves.

    /// Gives everything its place for the current moment and sends it there, or puts it there at once
    /// without a `way`. This is the only thing that decides where the song has the sheet.
    private mutating func arrange(_ wanted: Way?) {
        for index in lines {
            rows[index].pad.goal = moment.pause == index && moment.open ? measures.room : 0
            let sung = moment.pause == nil && moment.line == index
            if sung != rows[index].sung, cues.cues[index].voices { rows[index].turned = true }
            rows[index].sung = sung
            if wanted == nil { rows[index].turned = false }
        }
        guard !lines.isEmpty else { return }
        if !browsing {
            hang(on: min(moment.focus, lines.upperBound - 1))
            goal = measures.whole(height * Self.pin)
        }
        let rested = !moves
        pace = wanted ?? pace
        settle()
        let stride = place - goal
        for index in rows.indices {
            let share = min(1, max(0, (goals[index] + stride / 2) / max(1, height)))
            rows[index].alongGoal = stride >= 0 ? share : 1 - share
            if rested { rows[index].along = rows[index].alongGoal }
        }
        moves = true
        if wanted == nil { land() } else { draw() }
    }

    /// Makes another line the anchor. Nothing moves by that, and everything keeps its goal and speed.
    private mutating func hang(on index: Int) {
        guard index != anchor else { return }
        let (from, to) = (min(anchor, index), max(anchor, index))
        var (way, rest, pace): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        for row in rows[from..<to] {
            way += row.pad.now + row.tall.now + measures.gap
            rest += row.pad.goal + row.tall.goal + measures.gap
            pace += row.pad.speed + row.tall.speed
        }
        let sign: CGFloat = index > anchor ? 1 : -1
        place += sign * way
        goal += sign * rest
        speed += sign * pace
        anchor = index
    }

    /// Works out where everything comes to rest.
    private mutating func settle() {
        goals = laid(goal, gap: measures.gap) { $0.goal }
    }

    /// The top of every line when the anchor's room is at `place`, from one kind of its lengths.
    @inline(__always)
    private func laid(_ place: CGFloat, gap: CGFloat, _ kind: (Room) -> CGFloat) -> [CGFloat] {
        var tops = [CGFloat](repeating: 0, count: rows.count)
        var y = place
        for index in anchor..<rows.count {
            y += kind(rows[index].pad)
            tops[index] = y
            y += kind(rows[index].tall) + gap
        }
        y = place
        for index in (0..<anchor).reversed() {
            y -= kind(rows[index].tall) + gap
            tops[index] = y
            y -= kind(rows[index].pad)
        }
        return tops
    }

    /// Moves everything on by the time since the last frame.
    mutating func step(_ passed: Double) {
        guard moves, passed > 0 else { return }
        let count = max(1, Int((passed * 480).rounded(.up)))
        let dt = CGFloat(passed) / CGFloat(count)
        for _ in 0..<count { step(by: dt) }
        if browsing { hang(on: firstInView) }
        if abs(place - goal) < Self.near, abs(speed) < Self.slow, rows.allSatisfy(\.calm) { return land() }
        draw()
    }

    private mutating func step(by dt: CGFloat) {
        speed += (pace.stiffness * (goal - place) - pace.damping * speed) * dt
        place += speed * dt
        for index in rows.indices {
            rows[index].tall.step(dt)
            rows[index].pad.step(dt)
        }
        // A sheet that goes further than its own height moves faster than a line can trail it.
        let most = height * 5.5
        let ease = 1 - exp(-dt / 0.06)
        var paces = laid(speed, gap: 0) { $0.speed }
        let trail = pace.trail
        for index in rows.indices {
            rows[index].along += (rows[index].alongGoal - rows[index].along) * ease
            let along = rows[index].along
            let pace = 1 - 0.35 * along
            rows[index].drift += (-210 * pace * pace * rows[index].lag - 22 * pace * rows[index].drift) * dt
            paces[index] = min(most, max(-most, paces[index])) * trail * along
            rows[index].lag += (rows[index].drift - paces[index]) * dt
        }
        straighten(paces)
    }

    /// Keeps lines that trail from closing more of a gap than they may, going out from the anchor.
    private mutating func straighten(_ pulls: [CGFloat]) {
        func rate(_ index: Int) -> CGFloat { rows[index].drift - pulls[index] }
        for index in stride(from: anchor + 1, to: rows.count, by: 1) where rows[index].lag < rows[index - 1].lag - measures.give {
            rows[index].lag = rows[index - 1].lag - measures.give
            rows[index].drift = max(rows[index].drift, rate(index - 1) + pulls[index])
        }
        for index in stride(from: anchor - 1, through: 0, by: -1) where rows[index].lag > rows[index + 1].lag + measures.give {
            rows[index].lag = rows[index + 1].lag + measures.give
            rows[index].drift = min(rows[index].drift, rate(index + 1) + pulls[index])
        }
    }

    private mutating func draw() {
        tops = laid(place, gap: measures.gap) { $0.now }
        for index in rows.indices { tops[index] += rows[index].lag }
    }

    /// Where the dots of the wait are, right under the line before them.
    var dots: CGFloat? {
        guard let index = moment.pause else { return nil }
        if index > 0 { return tops[index - 1] + rows[index - 1].tall.now + measures.gap }
        return tops[0] - rows[0].pad.now
    }

    // A finger reads ahead. The sheet lies in a scroll view of the system, which knows how a list goes with
    // a finger, coasts on and gives at its ends. It goes back to the song a while after that is at rest.

    private var firstInView: Int { lines.first { tops[$0] + rows[$0].tall.now > 0 } ?? max(0, lines.upperBound - 1) }

    private func length(_ range: Range<Int>, _ kind: (Room) -> CGFloat) -> CGFloat {
        rows[range].reduce(0) { $0 + kind($1.pad) + kind($1.tall) + measures.gap }
    }

    /// How far the sheet is scrolled. It is 0 with the first line where a sung one stands.
    var scroll: CGFloat { length(0..<anchor) { $0.now } - place + measures.whole(height * Self.pin) }

    /// How far it can be, which leaves the credits in view.
    var way: CGFloat { max(0, (measures.whole(height * Self.pin) + length(lines) { $0.goal } - height * 0.6).rounded()) }

    /// What the scroll bar shows.
    var extent: LyricsExtent { LyricsExtent(gone: scroll, way: way, height: height) }

    /// Whether the listener still scrolls the sheet, or it coasts from that.
    var held: Bool { browsing && returns == nil }

    /// Hands the sheet to the listener, who scrolls it from now on.
    mutating func grab() {
        guard placed else { return }
        returns = nil
        browsing = true
        hang(on: firstInView)
        (goal, speed, pace) = (place, 0, .walk)
        settle()
        moves = true
        draw()
    }

    /// Goes along with the scroll view, which was scrolled on by `distance`. Everything moves at once,
    /// whatever it is still doing.
    mutating func scrolled(by distance: CGFloat) {
        guard placed, browsing else { return }
        place -= distance
        goal = place
        draw()
        hang(on: firstInView)
        settle()
        moves = true
    }

    /// The scroll view has come to rest and nobody holds it.
    mutating func release(at clock: Double) {
        guard held else { return }
        returns = clock + Self.stay
    }
}
