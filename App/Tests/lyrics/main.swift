import Foundation

/// The same numbers for the same seed on every machine.
struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func roll(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &self) }
    mutating func roll(_ range: Range<Int>) -> Int { .random(in: range, using: &self) }
    mutating func chance(_ share: Double) -> Bool { roll(0...1) < share }
}

/// A song with what a phone would add to it, the heights of its lines.
struct Song {
    var cues: [Cues.Cue]
    /// How many rows the text of each line has, and how many the voices behind it.
    var rows: [Int]
    var behind: [Int]

    var length: Double { (cues.map(\.sungEnd).max() ?? 0) + 15 }

    /// Words that overlap, come at once, wait long or are not in order.
    static func invented(_ dice: inout Dice) -> Song {
        let count = [0, 1, 2, 5, 30, 70, 140][dice.roll(0..<7)]
        let worded = dice.chance(0.6)
        let strange = dice.chance(0.3)
        var cues: [Cues.Cue] = []
        var now = dice.chance(0.5) ? dice.roll(0...3) : dice.roll(0...25)
        for _ in 0..<count {
            let long = dice.roll(0.3...6)
            let end = now + long
            let voices = dice.chance(0.15)
            cues.append(
                .init(start: now, end: end, sungEnd: voices ? end + dice.roll(0...3) : end, worded: worded, voices: voices))
            let step: Double = switch dice.roll(0..<10) {
            case 0: long + dice.roll(4.8...20)
            case 1: 0
            case 2: long * dice.roll(0.2...0.9)
            default: long + dice.roll(0...1.5)
            }
            now += step
        }
        if strange { for _ in 0..<3 where count > 1 { cues.swapAt(dice.roll(0..<count), dice.roll(0..<count)) } }
        return dressed(cues, &dice)
    }

    /// The core's own record of a sheet, in short.
    private struct Sheet: Decodable {
        struct Part: Decodable { let s: Double, e: Double? }
        struct Line: Decodable { let s: Double, e: Double?, w: [Part]?, b: [Voice]? }
        struct Voice: Decodable { let s: Double, e: Double?, w: [Part]? }
        let lines: [Line]
    }

    /// Reads the times of a sheet written like the core's record, the same way the app does.
    private static func sheet(_ data: Data, _ dice: inout Dice) -> Song? {
        guard let sheet = try? JSONDecoder().decode(Sheet.self, from: data) else { return nil }
        func end(_ start: Double, _ given: Double?, _ words: [Sheet.Part]?) -> Double {
            max(start, words?.last.map { max($0.e ?? $0.s, $0.s) } ?? given ?? start) / 1000
        }
        let cues = sheet.lines.map { line in
            let own = end(line.s, line.e, line.w)
            let voices = line.b ?? []
            return Cues.Cue(
                start: line.s / 1000, end: own, sungEnd: voices.reduce(own) { max($0, end($1.s, $1.e, $1.w)) },
                worded: line.w?.isEmpty == false, voices: !voices.isEmpty)
        }
        return dressed(cues, &dice)
    }

    /// Reads the times of a sheet or of an LRC file.
    static func read(_ path: String, _ dice: inout Dice) -> Song? {
        if path.hasSuffix(".json") { return FileManager.default.contents(atPath: path).flatMap { sheet($0, &dice) } }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var starts: [(at: Double, sung: Bool)] = []
        for line in text.split(separator: "\n") {
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let parts = line[line.index(after: line.startIndex)..<close].split(separator: ":")
            guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { continue }
            let sung = !line[line.index(after: close)...].trimmingCharacters(in: .whitespaces).isEmpty
            starts.append((minutes * 60 + seconds, sung))
        }
        guard !starts.isEmpty else { return nil }
        let ends = starts.dropFirst().map(\.at) + [starts[starts.count - 1].at + 5]
        let cues = zip(starts, ends).filter(\.0.sung).map { Cues.Cue(start: $0.at, end: $1, sungEnd: $1, voices: dice.chance(0.1)) }
        return dressed(cues, &dice)
    }

    private static func dressed(_ cues: [Cues.Cue], _ dice: inout Dice) -> Song {
        Song(cues: cues, rows: cues.map { _ in dice.roll(1..<4) }, behind: cues.map { $0.voices ? dice.roll(1..<3) : 0 })
    }
}

/// Plays one song under one restless listener and looks at every frame.
struct Run {
    enum Failure: Error { case wrong(String) }

    var dice: Dice
    let song: Song
    let loud: Bool
    var sheet: SheetMotion

    var clock = 0.0
    /// Where the song really is, and what the player says it is.
    var heard = 0.0
    var said = 0.0
    var playing = true
    var seek = Seek()
    /// Until when the core still tells of the place before a seek, and that place.
    var stale: (until: Double, place: Double)?
    var polled = -1.0
    var size = 1.0
    var room: CGFloat = 520
    /// Heights on their way to the sheet, as a layout tells them a frame or more later.
    var late: [(at: Double, index: Int, tall: CGFloat)] = []
    var shown: [Int: Bool] = [:]
    var sungSince: (line: Int, at: Double) = (-1, 0)
    var hidden = false
    /// Where a finger holds the seek bar.
    var held: Double?
    /// Where the lines were in the last frame, or nothing where they may be somewhere else at once.
    var before: [CGFloat] = []
    var drawn: [CGFloat] = []
    var pace: CGFloat = 0
    var frames = 0

    init(_ song: Song, _ dice: Dice, loud: Bool) {
        (self.song, self.dice, self.loud) = (song, dice, loud)
        sheet = SheetMotion(Cues(song.cues), Self.measures(1))
    }

    static func measures(_ size: Double) -> SheetMotion.Measures { .init(gap: 26 * size, dots: 41 * size) }

    func text(_ index: Int) -> CGFloat { CGFloat(song.rows[index]) * 40 * size }
    func voices(_ index: Int) -> CGFloat { CGFloat(song.behind[index]) * 30 * size }

    func tell(_ words: @autoclosure () -> String) {
        if loud { print(String(format: "%8.3f song %.2f line %d  ", clock, said, sheet.moment.line) + words()) }
    }

    /// Lays out every line as the phone would and hands the heights on after `wait`.
    mutating func layout(wait: Double, all: Bool = false) {
        for index in song.cues.indices {
            let sung = index == sheet.moment.line && sheet.moment.pause == nil && sheet.placed
            guard all || shown[index] != sung else { continue }
            shown[index] = sung
            late.removeAll { $0.index == index }
            late.append((clock + wait, index, text(index) + (sung ? voices(index) : 0)))
        }
    }

    mutating func deliver() {
        // A line that is measured for the first time was not drawn before.
        if late.contains(where: { $0.at <= clock && sheet.height(of: $0.index) == nil }) { before = [] }
        for one in late where one.at <= clock {
            sheet.measured(one.index, one.tall)
            grown = true
        }
        late.removeAll { $0.at <= clock }
    }

    mutating func go() throws {
        layout(wait: 0, all: true)
        sheet.fit(room, Self.measures(size))
        if dice.chance(0.5) { (heard, said) = (dice.roll(0...song.length), 0); said = heard }
        var tries = 0
        while !sheet.stand(at: said, seek: seek, playing: playing, clock: clock) {
            // Lines are measured a few at a time from the ones that show.
            let window = sheet.window(at: said)
            for one in late where window.contains(one.index) { sheet.measured(one.index, one.tall) }
            late.removeAll { window.contains($0.index) }
            tries += 1
            if tries > song.cues.count + 2 { throw Failure.wrong("never stands") }
        }
        try rests("placed")
        drawn = sheet.tops
        landed = true
        for index in late.indices { late[index].at = clock + dice.roll(0...0.5) }
        for _ in 0..<dice.roll(5..<40) {
            try act()
            try pass(dice.chance(0.3) ? dice.roll(0...0.15) : dice.roll(0...3))
        }
        // Everything comes to rest where it belongs.
        if hidden { try show() }
        if sheet.browsing { sheet.release(at: clock) }
        playing = false
        seek(to: min(heard, song.length), "to end with")
        stale = nil
        try pass(SheetMotion.stay + 6)
        if sheet.moves { throw Failure.wrong("never rests") }
        try rests("at the end")
    }

    mutating func act() throws {
        guard !song.cues.isEmpty else { return }
        switch dice.roll(0..<16) {
        case 0, 1:
            seek(to: dice.roll(0...song.length), "scrubber")
        case 2:
            let cue = song.cues.randomElement(using: &dice)!
            seek(to: max(0, [cue.start, cue.sungEnd][dice.roll(0..<2)] + dice.roll(-0.4...0.4)), "to an edge")
        case 3, 4:
            for _ in 0..<dice.roll(1..<5) {
                guard !hidden else { return }
                let near = dice.chance(0.5)
                let last = song.cues.count - 1
                let index = near ? min(last, max(0, sheet.moment.line + dice.roll(-3..<5))) : dice.roll(0..<last + 1)
                tell("tap on \(index)")
                settleStep()
                sheet.aim(at: index, clock: clock)
                seek(to: song.cues[index].start, "of the tap")
                if sheet.moment != Cues(song.cues).moment(at: song.cues[index].start) { throw Failure.wrong("tap not taken") }
                try pass(dice.roll(0...0.4))
            }
        case 5, 6, 7:
            guard !hidden else { return }
            try finger()
        case 8:
            if playing, dice.chance(0.5) {
                // Right after a line starts, where a report from a little before would take it back.
                let line = sheet.moment.line
                for _ in 0..<600 where sheet.moment.line == line { try frame(1.0 / 120) }
                try pass(dice.roll(0...0.3))
                correct(dice.roll(-0.3 ... -0.05))
            }
            playing.toggle()
            tell(playing ? "plays" : "pauses")
            if dice.chance(0.5) { correct(dice.roll(-0.4...0.2)) }
        case 9:
            // Reports come only from a song that plays.
            if playing { correct(dice.roll(-1.4...0.9)) }
        case 10:
            if hidden { try show() } else { hide() }
        case 11:
            size = [0.7, 1, 1.4][dice.roll(0..<3)]
            tell("size \(size)")
            sheet.fit(room, Self.measures(size))
            layout(wait: 0, all: true)
            // The phone lays the new text out before it draws the next frame.
            deliver()
            before = []
        case 12:
            // The next frames come late.
            tell("hitch")
            try frame(dice.roll(0.02...0.05))
        case 13, 14:
            guard !hidden else { return }
            try scrub()
        default:
            tell("turned by VoiceOver")
            guard !hidden else { return }
            sheet.grab()
            sheet.scrolled(by: CGFloat(dice.roll(-400...400)))
            sheet.release(at: clock)
            before = []
        }
    }

    mutating func seek(to place: Double, _ why: String) {
        tell("seek to \(place) \(why)")
        if dice.chance(0.4) { stale = (clock + dice.roll(0...1.6), heard) } else { stale = nil }
        seek = Seek(count: seek.count + 1, place: place)
        corrected = false
        (heard, said) = (place, place)
        settleStep()
    }

    /// A finger drags the seek bar back and forth and lets go somewhere.
    mutating func scrub() throws {
        tell("holds the seek bar at \(said)")
        var place = said
        let pace = dice.roll(0...30)
        for _ in 0..<dice.roll(1..<120) {
            place = min(song.length, max(0, place + dice.roll(-pace...pace * 1.2) / 10))
            held = place
            try see(held: place)
            try frame(1 / 120)
        }
        if dice.chance(0.3) {
            try pass(6)
            if sheet.moves { throw Failure.wrong("never rests under a finger on the seek bar") }
            let (real, old) = (said, stale)
            (said, stale, corrected) = (place, nil, false)
            try rests("held by the seek bar")
            (said, stale) = (real, old)
        }
        held = nil
        seek(to: place, "where the finger lets go")
    }

    /// Has the sheet follow the finger on the seek bar at once.
    private mutating func see(held place: Double) throws {
        let before = sheet
        let news = sheet.scrub(to: place)
        if sheet.browsing { throw Failure.wrong("reads ahead under a finger on the seek bar") }
        let moment = Cues(song.cues).moment(at: place)
        if sheet.moment != moment { throw Failure.wrong("line \(sheet.moment.line) at \(place) where \(moment.line) is held") }
        if !news, sheet.tops != before.tops { throw Failure.wrong("moves without news") }
    }

    /// The core puts the counted place right without a seek.
    mutating func correct(_ by: Double) {
        guard clock - fixed > 2 || by > 0 else { return }
        if by < 0 { fixed = clock }
        tell("corrected by \(by)")
        heard = max(0, heard + by)
        corrected = true
    }

    mutating func finger() throws {
        tell("grab")
        sheet.grab()
        try frame(1 / 120)
        for _ in 0..<dice.roll(0..<40) {
            let step = CGFloat(dice.roll(-60...60))
            let old = sheet.tops
            let scroll = sheet.scroll
            let bar = sheet.extent
            sheet.scrolled(by: step)
            // Every line goes with the finger by the same way, and that is all it does.
            let way = scroll - sheet.scroll
            if abs(way + step) > 0.01 { throw Failure.wrong("the sheet leaves the finger") }
            for index in old.indices where abs(sheet.tops[index] - old[index] - way) > 0.01 {
                throw Failure.wrong("line \(index) leaves the finger")
            }
            let next = sheet.extent
            if !(0...1).contains(next.seen) || !(0...1).contains(next.along) || (next.along - bar.along) * way > 0.0001 {
                throw Failure.wrong("scroll bar does not go with the finger")
            }
            before = []
            try frame(1 / 120)
        }
        guard dice.chance(0.9) else { return }
        tell("let go")
        sheet.release(at: clock)
    }

    mutating func hide() {
        tell("hidden")
        hidden = true
        travels = clock + 0.4
    }

    mutating func show() throws {
        tell("shown")
        hidden = false
        travels = clock + 0.4
        filled = (said, clock)
        if !sheet.stand(at: said, seek: seek, playing: playing, clock: clock) { throw Failure.wrong("cannot stand when shown") }
        try rests("shown")
        before = []
        landed = true
    }

    mutating func pass(_ time: Double) throws {
        var left = time
        while left > 0 {
            let step = dice.chance(0.02) ? dice.roll(0.02...0.05) : 1.0 / 120
            try frame(step)
            left -= step
        }
    }

    /// The pace of the lines before a change, which the first frame after it may still have.
    private mutating func settleStep() { pace = max(pace, 0) }

    mutating func frame(_ dt: Double) throws {
        frames += 1
        clock += dt
        if playing { heard = min(song.length, heard + dt) }
        if let old = stale, clock < old.until, clock > old.until - 0.3 { (said, strays) = (old.place, clock) } else if stale.map({ clock < $0.until }) ?? false {
            // The player waits at the place it was sent to.
        } else {
            stale = nil
            said = heard
        }
        deliver()
        let line = sheet.moment.line
        let known = seek
        if clock - polled >= 0.025 {
            polled = clock
            if let held {
                try see(held: held)
            } else if hidden {
                if !sheet.stand(at: said, seek: seek, playing: playing, clock: clock) { throw Failure.wrong("cannot stand out of sight") }
                before = []
                landed = true
            } else if try see(dt) {
                tell("line \(line) to \(sheet.moment.line), wait \(sheet.moment.pause ?? -1) \(sheet.moment.open)")
                if known == lastSeek, sheet.moment.line < line, !strayed { throw Failure.wrong("steps back from \(line) to \(sheet.moment.line)") }
            }
            lastSeek = seek
        }
        if sheet.moment.line != sungSince.line || sheet.moment.pause != nil { sungSince = (sheet.moment.line, clock) }
        // The layout that follows a landing is done before anything is drawn.
        layout(wait: landed || dice.chance(0.8) ? 0 : dice.roll(0...0.06))
        if landed { deliver() }
        landed = false
        try fill()
        let far = zip(sheet.tops, sheet.goals).map { abs($0 - $1) }.max() ?? 0
        let (moved, way) = (sheet.moves, sheet.tops)
        sheet.step(dt)
        // The last step to its place is too small for anyone to see.
        let last = zip(sheet.tops, way).map { abs($0 - $1) }.max() ?? 0
        if moved, !sheet.moves, !grown, !hidden, last > 0.03 { throw Failure.wrong(String(format: "snaps into place by %.3f", last)) }
        if ProcessInfo.processInfo.environment["TOPS"] != nil { tell("\(sheet.tops.map { Int($0) })") }
        grown = false
        try look(dt, far)
    }

    /// Whether a line got another height in this frame, which may put the others elsewhere at once.
    var grown = false

    var lastSeek = Seek()
    /// Whether the place was put right since the last seek.
    var corrected = false
    var fixed = -10.0
    var strays = -10.0
    var landed = false
    /// Until when the player is on its way, the last place letters were drawn for, and since when
    /// their timeline rests.
    var travels = 0.0
    var filled = (place: 0.0, at: -1.0)
    var rested: Double?
    var lastSaid = 0.0
    /// Whether the core told of an old place for longer than the sheet waits, which it then follows.
    /// A place that close to the new one cannot be told from it.
    var strayed: Bool { strays > clock - 0.1 || stale.map { clock >= $0.until - 0.3 || abs($0.place - seek.place) < 2 } ?? false }

    /// Draws the letters as often as they are and holds them against the song.
    mutating func fill() throws {
        let pen = Pen(playing: playing, seen: !hidden, travelling: clock < travels)
        // A timeline that rested tells the moment the rest began in its first frame.
        let told = Date(timeIntervalSinceReferenceDate: rested ?? clock)
        let now = Date(timeIntervalSinceReferenceDate: clock)
        rested = pen.rests ? rested ?? clock : nil
        // The views watch the place the player counts from, so a seek or a place put right is drawn at once.
        let leapt = abs(said - lastSaid) > 0.06
        lastSaid = said
        if !pen.rests && clock - filled.at >= (pen.pause ?? 0) - 0.0001 || leapt && !hidden {
            let late = clock - pen.moment(told, now: now).timeIntervalSinceReferenceDate
            filled = (said - late, clock)
        }
        guard !hidden, playing, stale == nil, clock - filled.at < 1 else { return }
        if abs(said - filled.place) > (pen.pause ?? 0) + 0.06 {
            throw Failure.wrong("letters drawn for \(filled.place) at \(said)")
        }
    }

    /// Has the sheet see the song. Letters that start or stop moving must not change how it moves.
    mutating func see(_ dt: Double) throws -> Bool {
        var before = sheet
        let news = sheet.see(said, seek: seek, playing: playing, at: clock)
        guard news, sheet.browsing == before.browsing, sheet.moment.places(like: before.moment) else { return news }
        var after = sheet
        before.step(dt)
        after.step(dt)
        if after.tops != before.tops { throw Failure.wrong("brakes for letters") }
        return news
    }

    /// What has to hold in every frame.
    mutating func look(_ dt: Double, _ far: CGFloat) throws {
        let tops = sheet.tops
        guard tops.allSatisfy(\.isFinite) else { throw Failure.wrong("a line is nowhere") }
        for index in song.cues.indices {
            guard let height = sheet.height(of: index) else { continue }
            // Voices that joined a moment ago are still unseen while their room opens.
            let joined = index == sungSince.line && clock - sungSince.at < 0.25
            let tall = joined || height > text(index) && index != sungSince.line ? min(height, text(index)) : height
            let space = tops[index + 1] - tops[index] - tall
            let least = joined || song.behind[index] > 0 ? -0.1 : 26 * size * 0.45
            if space < least {
                throw Failure.wrong(String(format: "line %d is %.1f from line %d", index, space, index + 1))
            }
        }
        if !hidden, before.count == tops.count {
            // Lines nobody sees may move when they are measured for the first time.
            let seen = -100...room * 1.2
            let most = zip(tops, before).filter { seen.contains($0) || seen.contains($1) }.map { abs($0 - $1) }.max() ?? 0
            // No spring here is faster than this from so far away at such a pace.
            let bound = CGFloat(dt) * (22 * far + 1.6 * pace + 500) + 1
            if most > bound { throw Failure.wrong(String(format: "a line jumps by %.1f where %.1f is the most", most, bound)) }
        }
        if drawn.count == tops.count { pace = (zip(tops, drawn).map { abs($0 - $1) }.max() ?? 0) / CGFloat(dt) }
        drawn = tops
        before = tops
    }

    /// Where everything has to be at rest, worked out from nothing but the lines and the place of the song.
    func rests(_ when: String) throws {
        guard !song.cues.isEmpty else { return }
        guard stale == nil else { return }
        let now = said
        let moment = Cues(song.cues).moment(at: now)
        // A sheet that waits for a song corrected back a little is ahead of it for good reason.
        if moment != sheet.moment, corrected { return }
        if moment != sheet.moment { throw Failure.wrong("\(when): line \(sheet.moment.line) at \(now) where \(moment.line) is sung") }
        for (index, top) in sheet.tops.enumerated() where abs(top * 3 - (top * 3).rounded()) > 0.001 {
            throw Failure.wrong("\(when): line \(index) rests between two pixels")
        }
        let focus = moment.focus
        let pin = room * 0.16 + (moment.open ? CGFloat(67 * size) : 0)
        if abs(sheet.tops[focus] - pin) > 0.5 { throw Failure.wrong("\(when): line \(focus) at \(sheet.tops[focus]) and not \(pin)") }
        for index in song.cues.indices {
            let tall = sheet.height(of: index) ?? 40
            let wait: CGFloat = moment.pause == index + 1 && moment.open ? 67 * size : 0
            let space = sheet.tops[index + 1] - sheet.tops[index] - tall - 26 * size - wait
            if abs(space) > 0.5 { throw Failure.wrong("\(when): \(space) too much after line \(index)") }
        }
    }
}

var (runs, seed, files): (Int, UInt64, [String]) = (20000, 1, [])
var arguments = CommandLine.arguments.dropFirst()
while let next = arguments.popFirst() {
    switch next {
    case "--runs": runs = Int(arguments.popFirst() ?? "") ?? runs
    case "--seed": seed = UInt64(arguments.popFirst() ?? "") ?? seed
    default: files.append(next)
    }
}
var failures: [String: (count: Int, seed: UInt64, words: String)] = [:]
var frames = 0
for number in seed..<seed + UInt64(runs) {
    var dice = Dice(state: number &* 0x2545_F491_4F6C_DD1D)
    let read = files.isEmpty || dice.chance(0.5) ? nil : Song.read(files.randomElement(using: &dice)!, &dice)
    let song = read ?? Song.invented(&dice)
    var run = Run(song, dice, loud: runs == 1)
    do { try run.go() } catch Run.Failure.wrong(let words) {
        let kind = words.filter { !$0.isNumber && $0 != "." && $0 != "-" }
        failures[kind, default: (0, number, words)].count += 1
        if runs == 1 { print(String(format: "%8.3f ", run.clock) + words) }
    }
    frames += run.frames
}
for (_, one) in failures.sorted(by: { $0.value.count > $1.value.count }) { print("\(one.count) times, first with seed \(one.seed): \(one.words)") }
print("\(runs) runs, \(frames) frames, \(failures.values.reduce(0) { $0 + $1.count }) failed")
exit(failures.isEmpty ? 0 : 1)
