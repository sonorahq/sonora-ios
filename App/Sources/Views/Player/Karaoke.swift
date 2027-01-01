import SwiftUI

/// Tells a glyph which piece of its line it belongs to.
private struct PieceMark: TextAttribute {
    let index: Int
}

/// A sung text cut into its timed words, with the times its letters move by.
struct KaraokeLine {
    struct Span {
        var start: Double
        var end: Double

        var length: Double { end - start }
    }

    /// The smallest part of a text that is timed or moves on its own. That is a word, or a single
    /// character where a script is written without spaces.
    fileprivate struct Piece {
        /// The timed word it belongs to, which the fill follows.
        var word: Int
        /// The part of that word it is sung in, which the rise, the glow and the swell follow.
        var unit: Int
        /// Whether it is written together with the piece before it, as "On" and "ly" are.
        var joined: Bool
        /// Whether its letters join each other, so it is only ever moved as one.
        var whole: Bool
        /// Whether it ends in a space, which a row aligned right leaves out.
        var spaced: Bool
    }

    let text: Text
    /// Whether the text reads from the right, where its fill then starts.
    let rtl: Bool
    /// When the last of its words ends.
    let end: Double
    /// When the fill crosses each timed word.
    fileprivate let words: [Span]
    fileprivate let units: [Span]
    fileprivate let pieces: [Piece]

    /// `pace` is the most letters a second the fill may run through, from `pace(of:)`.
    init(text written: String, startMs: UInt64, words timed: [LyricsWord], end: Double, pace: Double) {
        self.end = end
        rtl = written.readsRightToLeft
        words = Self.paced(Self.windows(startMs, timed), timed, pace: pace)

        var texts: [Text] = []
        var pieces: [Piece] = []
        var units: [Span] = []
        var before: String?
        for (word, part) in Self.parts(written, timed).enumerated() {
            let cuts = part.fragments
            // A word such as Japanese ones, timed as one syllable and written without spaces, is
            // sung evenly over its characters.
            let shared = cuts.count > 1 && cuts.allSatisfy { $0.allSatisfy { $0.isWide || $0.isWhitespace } }
            for (at, cut) in cuts.enumerated() {
                if shared {
                    let step = words[word].length / Double(cuts.count)
                    let from = words[word].start + step * Double(at)
                    units.append(Span(start: from, end: from + step))
                } else if at == 0 {
                    units.append(words[word])
                }
                let sameUnit = at > 0 && !shared
                pieces.append(
                    Piece(
                        word: word, unit: units.count - 1,
                        joined: sameUnit || before.map { !$0.separates(from: cut) } ?? false,
                        whole: cut.unicodeScalars.contains(where: \.joinsItsNeighbours),
                        spaced: cut.last?.isWhitespace ?? false))
                texts.append(Text(verbatim: cut).customAttribute(PieceMark(index: pieces.count - 1)))
                before = cut
            }
        }
        self.text = Self.joined(texts[...])
        self.pieces = pieces
        self.units = units
    }

    /// One text out of many. SwiftUI walks a sum of texts by recursion, and one that grows a piece at a time
    /// overflows the stack of the main thread in a long line. Halves of halves stay a few steps deep.
    private static func joined(_ texts: ArraySlice<Text>) -> Text {
        guard texts.count > 1 else { return texts.first ?? Text(verbatim: "") }
        let middle = texts.startIndex + texts.count / 2
        return joined(texts[..<middle]) + joined(texts[middle...])
    }

    /// When each word is sung as the source times it. A rest after a word ends its fill there
    /// rather than dragging it along.
    private static func windows(_ startMs: UInt64, _ words: [LyricsWord]) -> [Span] {
        words.enumerated().map { index, word in
            let begins = Double(word.startMs) / 1000
            let from = index == 0 ? min(Double(startMs) / 1000, begins) : begins
            let sung = max(Double(word.endMs) / 1000, from)
            guard index + 1 < words.count else { return Span(start: from, end: sung) }
            let next = max(Double(words[index + 1].startMs) / 1000, from)
            return Span(start: from, end: sung > from ? min(next, sung) : next)
        }
    }

    private static func letters(_ word: LyricsWord) -> Double {
        Double(max(1, word.text.trimmingCharacters(in: .whitespaces).unicodeScalars.count))
    }

    /// The fastest the fill may run through a song, in letters a second. It is twice the pace of the
    /// song's median word and at least ten. `words` picks the text of a line, since the main one and the
    /// one under it have their letters in different scripts.
    static func pace(of lines: [LyricsLine], _ words: (LyricsLine) -> [LyricsWord]) -> Double {
        let paces = lines.flatMap { line in
            let words = words(line)
            return zip(windows(line.startMs, words), words).map { letters($1) / max(0.01, $0.length) }
        }.sorted()
        return paces.isEmpty ? .infinity : max(10, paces[paces.count / 2] * 2)
    }

    /// Spreads a word timed too fast to follow into the words after it. The fill never falls more
    /// than 0.4 seconds behind the singing.
    private static func paced(_ windows: [Span], _ words: [LyricsWord], pace: Double) -> [Span] {
        guard pace.isFinite else { return windows }
        let lag = 0.4
        var free = 0.0
        return zip(windows, words).map { span, word in
            let begin = min(max(span.start, free), span.start + lag)
            let finish = max(min(begin + letters(word) / pace, span.end + lag), span.end, begin)
            free = finish
            return Span(start: begin, end: finish)
        }
    }

    /// The text of each timed word with the spaces after it, found in the line as it is written. A
    /// line that does not hold its own words is put together from them.
    private static func parts(_ text: String, _ words: [LyricsWord]) -> [String] {
        var starts: [String.Index] = []
        var cursor = text.startIndex
        for word in words {
            guard !word.text.isEmpty, let found = text.range(of: word.text, options: .literal, range: cursor..<text.endIndex)
            else {
                return words.enumerated().map { index, word in
                    guard index + 1 < words.count, word.text.needsSpace(before: words[index + 1].text) else { return word.text }
                    return word.text + " "
                }
            }
            starts.append(found.lowerBound)
            cursor = found.upperBound
        }
        return starts.indices.map { index in
            let from = index == 0 ? text.startIndex : starts[index]
            let to = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            return String(text[from..<to])
        }
    }
}

/// Draws a sung line letter by letter with the desktop app's effects and its figures. A soft fill
/// crosses the letters as they are sung and each word rises a little with it. Only a word that is
/// held glows, and one held longer still swells.
struct KaraokeRenderer: TextRenderer {
    let line: KaraokeLine
    /// Where the song is, in seconds.
    let position: Double
    /// The size the text is set at, and the one it has while its line is not the sung one.
    var size = LyricsType.size
    var rest = LyricsType.rest
    /// Whether the rows end at one edge. The text itself has to stand at its leading edge, because
    /// with display padding the system places a trailing one too far to the right.
    var trailing = false
    /// Whether its letters leave their place at all. The voices behind a line only fill.
    var moves = true
    /// How bright the letters still to come are.
    var light: CGFloat
    /// How far the line is the sung one.
    var lead: CGFloat
    /// Whether its last words still ring out after another line took the lead. In any other line the
    /// light of the sung letters comes and goes with the lead.
    var rings = false

    /// The light of the letters still to come in the line being sung.
    static let unsung: CGFloat = 0.42

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(light, lead) }
        set {
            light = newValue.first
            lead = newValue.second
        }
    }

    /// How far the glow and letters that swell may reach past the line.
    fileprivate static let spill: CGFloat = 14

    /// Room for the glow and for letters that swell past the line.
    var displayPadding: EdgeInsets {
        EdgeInsets(top: Self.spill, leading: Self.spill, bottom: Self.spill, trailing: Self.spill)
    }

    /// SwiftUI breaks the rows at the width given here plus the display padding, so the padding is
    /// left out for the rows to break where they were measured. `sung(by:)` puts it back.
    func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize {
        let room = ProposedViewSize(width: proposal.width.map { $0 + 2 * Self.spill }, height: proposal.height)
        let size = text.sizeThatFits(room)
        return CGSize(width: max(0, size.width - 2 * Self.spill), height: size.height)
    }

    /// One letter with its place along the row, counted from the edge the row is read from.
    private struct Letter {
        let slice: Text.Layout.RunSlice
        /// The run it is from, counted along the row.
        let run: Int
        let piece: Int
        let near: CGFloat
        let far: CGFloat
        let base: CGFloat
    }

    private struct Row {
        var letters: [Letter]
        let left: CGFloat
        let right: CGFloat
        let top: CGFloat
        let height: CGFloat
        let line: Text.Layout.Line
    }

    /// Letters that are drawn at once: a whole run that moves as one, or a single letter.
    private struct Part {
        enum Ink {
            case run(Text.Layout.Run)
            case letter(Text.Layout.RunSlice)
        }

        let ink: Ink
        let near: CGFloat
        let far: CGFloat
        let base: CGFloat
        let move: Move
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        if moves { hold(room(of: layout), in: &context) }
        let edge = trailing ? layout.map(brink(of:)).max() ?? 0 : 0
        func aligned(_ row: Text.Layout.Line) -> GraphicsContext {
            var moved = context
            moved.translateBy(x: trailing ? edge - brink(of: row) : 0, y: row.sharpening(context))
            return moved
        }
        // A line far from its time is drawn as it stands.
        guard position > (line.words.first?.start ?? 0), !line.pieces.isEmpty, rings || lead > 0 else {
            context.opacity = light
            for row in layout { aligned(row).draw(row, options: .disablesSubpixelQuantization) }
            return
        }
        let rows = layout.compactMap { line in row(line).map { (row: $0, context: aligned(line)) } }
        // A word that wraps spends only its share of its time on each row.
        var widths = [CGFloat](repeating: 0, count: line.words.count)
        for (row, _) in rows { for letter in row.letters { widths[line.pieces[letter.piece].word] += letter.far - letter.near } }
        var before = [CGFloat](repeating: 0, count: line.words.count)
        for (row, context) in rows { draw(row, widths: widths, before: &before, in: context) }
    }

    /// All the room its letters and their glow may take, which is the same at every moment of the song.
    private func room(of layout: Text.Layout) -> CGRect {
        let text = layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
        guard !text.isNull else { return text }
        var room = text.insetBy(dx: -size * 0.6, dy: -size * 0.6)
        // The last word of a row swells by a tenth, away from where the row starts.
        room.size.width += text.width * 0.1
        if line.rtl { room.origin.x -= text.width * 0.1 }
        return room
    }

    /// Has the drawing take up exactly `room`. SwiftUI fits the layer of a text to what is drawn in
    /// it and may show the layer at its new place a frame before the new drawing. A glow that came or
    /// went at the start of a row threw the whole line aside for that frame.
    private func hold(_ room: CGRect, in context: inout GraphicsContext) {
        guard !room.isNull else { return }
        context.clip(to: Path(room))
        // Too faint to change a pixel, but a clear fill would not count as drawn.
        context.fill(Path(room), with: .color(.white.opacity(0.001)))
    }

    /// Where the last letter of a row ends, without the space it may be wrapped at.
    private func brink(of row: Text.Layout.Line) -> CGFloat {
        let edge = row.typographicBounds.rect.maxX
        guard !line.rtl, let run = row.last, let last = run.last, let piece = run[PieceMark.self]?.index,
            line.pieces.indices.contains(piece), line.pieces[piece].spaced
        else { return edge }
        return min(edge, last.typographicBounds.rect.minX)
    }

    private func row(_ line: Text.Layout.Line) -> Row? {
        var found: [(slice: Text.Layout.RunSlice, run: Int, piece: Int, box: CGRect, base: CGFloat)] = []
        for (at, run) in line.enumerated() {
            guard let piece = run[PieceMark.self]?.index, self.line.pieces.indices.contains(piece) else { continue }
            for slice in run {
                let bounds = slice.typographicBounds
                found.append((slice, at, piece, bounds.rect, bounds.origin.y))
            }
        }
        guard let left = found.map(\.box.minX).min(), let right = found.map(\.box.maxX).max(), right > left else { return nil }
        let rtl = self.line.rtl
        let letters = found.map { slice, run, piece, box, base in
            Letter(
                slice: slice, run: run, piece: piece, near: rtl ? right - box.maxX : box.minX - left,
                far: rtl ? right - box.minX : box.maxX - left, base: base)
        }
        return Row(
            letters: letters.sorted { ($0.piece, $0.near) < ($1.piece, $1.near) }, left: left, right: right,
            top: found[0].box.minY, height: found[0].box.height, line: line)
    }

    /// Puts letters together that stand alike, so that a word is drawn at once and not letter by letter.
    /// Letters of joined scripts overlap where they meet and stay apart.
    private func parts(of row: Row, _ moves: [Move], joined: Bool) -> [Part] {
        var parts: [Part] = []
        let letters = row.letters
        var index = 0
        while index < letters.count {
            let (first, move) = (letters[index], moves[index])
            var next = index + 1
            if move.plain, !joined {
                while next < letters.count, letters[next].run == first.run, moves[next] == move { next += 1 }
            }
            let run = row.line[first.run]
            if next - index > 1, next - index == run.count {
                let span = letters[index..<next]
                parts.append(
                    Part(
                        ink: .run(run), near: span.map(\.near).min() ?? 0, far: span.map(\.far).max() ?? 0, base: first.base,
                        move: move))
            } else {
                for (letter, move) in zip(letters[index..<next], moves[index..<next]) {
                    parts.append(Part(ink: .letter(letter.slice), near: letter.near, far: letter.far, base: letter.base, move: move))
                }
            }
            index = next
        }
        return parts
    }

    private func draw(_ row: Row, widths: [CGFloat], before: inout [CGFloat], in context: GraphicsContext) {
        let width = row.right - row.left
        let edge = rest * 1.2
        let front = reached(row.letters, widths: widths, before: &before)
        // The fill is stretched so its soft edge starts before the first letter and ends past the last.
        let reach = front * (width + edge) / width
        let filled = reach - edge >= width
        // The sung letters lie over the line's own ones and fade once its last word has rung out.
        let left = rings ? 1 - CGFloat(Self.through(line.end, line.end + 0.11, at: position)) : 0
        let lit = max(lead, left)
        let settle = max(lead, pow(left, 3))
        let joined = line.rtl || row.letters.contains { line.pieces[$0.piece].whole }
        let parts = parts(
            of: row, moves(row.letters, front: front, settle: settle, scale: context.environment.displayScale),
            joined: joined)

        func place(_ d: CGFloat) -> CGFloat { line.rtl ? row.right - d : row.left + d }

        if reach > 0, lit > 0 {
            for part in parts where part.move.glow > 0.004 {
                var halo = context
                halo.addFilter(
                    .shadow(
                        color: .white.opacity(part.move.glow * lit), radius: max(4, rest * 0.14) * (1 + part.move.grown),
                        options: .shadowOnly))
                Self.put(part, at: place, in: halo)
            }
        }
        if !filled || lit < 1 {
            var dim = context
            dim.opacity = light
            for part in parts { Self.put(part, at: place, in: dim) }
        }
        guard reach > 0, lit > 0 else { return }
        func shine(_ part: Part, in context: GraphicsContext) {
            var bright = context
            // A glowing letter lets some of its glow through.
            bright.opacity = lit * (1 - 0.12 * min(1, part.move.glow / 0.35))
            Self.put(part, at: place, in: bright)
        }
        // Only what lies in the soft edge is cut by it, which takes a picture of its own. What the edge has
        // passed shows whole and what it has not come to does not show. Ink may reach out of its letter, and
        // joined scripts have no letters of their own to tell apart.
        func slack(_ part: Part) -> CGFloat { size * 0.5 + (row.right - row.left) * part.move.grown }
        var cut: [Part] = []
        for part in parts {
            if filled || !joined && part.far + slack(part) <= reach - edge {
                shine(part, in: context)
            } else if joined || part.near - slack(part) < reach {
                cut.append(part)
            }
        }
        guard !cut.isEmpty else { return }
        context.drawLayer { layer in
            // The whole row, so that the drawing keeps its bounds while the edge moves.
            let room = CGRect(x: row.left - 40, y: row.top - 40, width: width + 80, height: row.height + 80)
            layer.clipToLayer { mask in
                mask.fill(
                    Path(room),
                    with: .linearGradient(
                        Gradient(colors: [.black, .black.opacity(0)]),
                        startPoint: CGPoint(x: place(reach - edge), y: 0), endPoint: CGPoint(x: place(reach), y: 0)))
            }
            for part in cut { shine(part, in: layer) }
        }
    }

    /// How a letter stands at this moment.
    private struct Move: Equatable {
        var lift: CGFloat = 0
        var glow: CGFloat = 0
        var grown: CGFloat = 0
        /// The point along the row a swelling word grows from.
        var anchor: CGFloat = 0

        /// Whether it only rises, which all letters of a word do together.
        var plain: Bool { glow == 0 && grown == 0 }
    }

    private static func put(_ part: Part, at place: (CGFloat) -> CGFloat, in context: GraphicsContext) {
        var context = context
        let move = part.move
        context.translateBy(x: 0, y: -move.lift)
        if move.grown > 0 {
            // Letters part from their word's anchor and grow up from the line they stand on.
            let anchor = place(move.anchor)
            context.translateBy(x: anchor, y: part.base)
            context.scaleBy(x: 1 + move.grown, y: 1 + move.grown)
            context.translateBy(x: -anchor, y: -part.base)
        }
        // Otherwise a rising letter would climb from one whole pixel to the next.
        switch part.ink {
        case .run(let run): context.draw(run, options: .disablesSubpixelQuantization)
        case .letter(let slice): context.draw(slice, options: .disablesSubpixelQuantization)
        }
    }

    /// How every letter of a row stands. The pieces written together make one word, which rises,
    /// glows and swells as one over the whole time it is sung.
    private func moves(_ letters: [Letter], front: CGFloat, settle: CGFloat, scale: CGFloat) -> [Move] {
        guard moves else { return letters.map { _ in Move() } }
        // A risen letter stands on whole pixels.
        let rise = max(1, (rest * 0.07 * scale).rounded()) / scale * settle
        var moves: [Move] = []
        var index = 0
        while index < letters.count {
            var next = index + 1
            while next < letters.count {
                let (last, here) = (letters[next - 1].piece, letters[next].piece)
                guard here == last || line.pieces[here].joined && here == last + 1 else { break }
                next += 1
            }
            let word = letters[index..<next]
            let units = line.pieces[word.first!.piece].unit...line.pieces[word.last!.piece].unit
            let span = KaraokeLine.Span(start: line.units[units.lowerBound].start, end: line.units[units.upperBound].end)
            let held = units.map { line.units[$0].length }.max() ?? 0
            let (from, to) = (word.map(\.near).min() ?? 0, word.map(\.far).max() ?? 0)
            let whole = line.rtl || word.contains { line.pieces[$0.piece].whole }
            // A word that ends its row grows into the free room after it, any other one both ways and
            // only as far as leaves the spaces around it open.
            let last = next == letters.count
            let room = last ? 1 : min(1, 0.1 * 2 * size / max(1, to - from) / 0.1)
            let glow = Self.glowing(span, held: held, at: position)
            let lift = Self.risen(span, at: position) * rise
            for (at, letter) in word.enumerated() {
                let (near, far) = whole ? (from, to) : (letter.near, letter.far)
                let crossed = far > near ? Self.eased(Double((front - near) / (far - near))) : 0
                func swollen(_ at: Int) -> CGFloat { Self.swollen(span, held: held, at: position, letter: at, of: word.count) }
                // A joined word swells only as far as all of its letters do.
                let grown = whole ? min(swollen(0), swollen(word.count - 1)) : swollen(at)
                moves.append(Move(lift: lift, glow: glow * crossed, grown: grown * room, anchor: last ? from : (from + to) / 2))
            }
            index = next
        }
        return moves
    }

    /// How far the fill has come along the row, on one smooth curve through the start and the end of
    /// every word, so it never surges where a word begins.
    private func reached(_ letters: [Letter], widths: [CGFloat], before: inout [CGFloat]) -> CGFloat {
        var keys: [(at: Double, x: CGFloat)] = []
        func key(_ at: Double, _ x: CGFloat) {
            guard let last = keys.last else { return keys.append((at, x)) }
            if at <= last.at { keys[keys.count - 1].x = max(last.x, x) } else { keys.append((at, max(last.x, x))) }
        }
        var index = 0
        while index < letters.count {
            let word = line.pieces[letters[index].piece].word
            var next = index + 1
            while next < letters.count, line.pieces[letters[next].piece].word == word { next += 1 }
            let part = letters[index..<next]
            let (from, to) = (part.map(\.near).min() ?? 0, part.map(\.far).max() ?? 0)
            let taken = part.reduce(0) { $0 + $1.far - $1.near }
            let span = line.words[word]
            let whole = max(0.0001, widths[word])
            key(span.start + span.length * Double(before[word] / whole), from)
            before[word] += taken
            key(span.start + span.length * Double(min(1, before[word] / whole)), to)
            index = next
        }
        guard let first = keys.first, let last = keys.last, position > first.at else { return 0 }
        guard position < last.at else { return last.x }
        let part = (keys.firstIndex { position < $0.at } ?? 1) - 1

        func span(_ index: Int) -> CGFloat { CGFloat(keys[index + 1].at - keys[index].at) }
        func slope(_ index: Int) -> CGFloat { (keys[index + 1].x - keys[index].x) / max(0.0001, span(index)) }
        /// The weighted harmonic mean of the slopes on either side, which never overshoots a key.
        func tangent(_ index: Int) -> CGFloat {
            guard index > 0, index + 1 < keys.count else { return 0 }
            let (before, after) = (slope(index - 1), slope(index))
            guard before > 0, after > 0 else { return 0 }
            let (w1, w2) = (2 * span(index) + span(index - 1), span(index) + 2 * span(index - 1))
            return (w1 + w2) / (w1 / before + w2 / after)
        }
        let h = max(0.0001, span(part))
        let s = min(1, max(0, CGFloat(position - keys[part].at) / h))
        let (s2, s3) = (s * s, s * s * s)
        return (2 * s3 - 3 * s2 + 1) * keys[part].x + (s3 - 2 * s2 + s) * h * tangent(part)
            + (-2 * s3 + 3 * s2) * keys[part + 1].x + (s3 - s2) * h * tangent(part + 1)
    }

    static func eased(_ t: Double) -> CGFloat {
        let t = CGFloat(min(1, max(0, t)))
        return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    static func through(_ from: Double, _ to: Double, at: Double) -> Double {
        if at < from { return 0 }
        if at >= to { return 1 }
        return (at - from) / (to - from)
    }

    /// How far a word has risen, over at least 1.1 seconds from when the fill reaches it.
    private static func risen(_ span: KaraokeLine.Span, at: Double) -> CGFloat {
        let p = through(span.start, span.start + max(1.1, span.length), at: at)
        return CGFloat(1 - (1 - p) * (1 - p))
    }

    /// The light of a word whose longest syllable is held past 0.6 seconds. It goes once the word ends.
    static func glowing(_ span: KaraokeLine.Span, held: Double, at: Double) -> CGFloat {
        let weight = CGFloat(min(1, max(0, (held - 0.6) / 0.6)))
        guard weight > 0, at >= span.start else { return 0 }
        let gone = eased(through(span.end, span.end + min(span.length / 3, 0.4), at: at))
        let longer = eased((held - 1.2) / 1.0)
        let growing = eased(through(span.start, span.start + span.length / 2, at: at))
        return (0.25 * weight + 0.1 * longer * growing) * (1 - gone)
    }

    /// How much larger a letter is drawn in a word held past 1.5 seconds. The letters grow one after
    /// another and settle the same way.
    private static func swollen(_ span: KaraokeLine.Span, held: Double, at: Double, letter: Int, of letters: Int) -> CGFloat {
        let weight = eased((held - 1.5) / 1.0)
        guard weight > 0 else { return 0 }
        let along = Double(letter) / Double(max(1, letters))
        let from = span.start + span.length * 0.35 * along
        let grow = eased(through(from, from + span.length * 0.5, at: at))
        let settles = span.end + 0.15 * along
        return 0.1 * weight * grow * (1 - eased(through(settles, settles + 0.7, at: at)))
    }
}

extension Text.Layout.Line {
    /// How far the row has to go down for its letters to stand on a whole pixel of their text. The
    /// system does that for every letter by itself, unless it is told to draw them where they are.
    fileprivate func sharpening(_ context: GraphicsContext) -> CGFloat {
        let scale = context.environment.displayScale
        return (origin.y * scale).rounded() / scale - origin.y
    }
}

// How a text is cut into words, the same as on the desktop.

extension String {
    /// Whether the first letter that has a direction reads from the right.
    var readsRightToLeft: Bool {
        for scalar in unicodeScalars {
            if scalar.readsRightToLeft { return true }
            if scalar.properties.isAlphabetic { return false }
        }
        return false
    }

    /// The words with the spaces after them, a wide character being one of its own.
    fileprivate var fragments: [String] {
        var fragments: [String] = []
        var (part, spaced) = ("", false)
        var before: Character?
        for letter in self {
            if letter.isWhitespace {
                spaced = true
            } else if spaced || before.map({ $0.parts(from: letter) }) ?? false {
                fragments.append(part)
                (part, spaced) = ("", false)
            }
            part.append(letter)
            before = letter
        }
        if !part.isEmpty { fragments.append(part) }
        return fragments
    }

    /// Whether `next` starts a word of its own when it is written after this.
    fileprivate func separates(from next: String) -> Bool {
        guard let last, let first = next.first, !first.isWhitespace else { return false }
        return last.isWhitespace || last.parts(from: first)
    }

    fileprivate func needsSpace(before next: String) -> Bool {
        guard let last, let first = next.first, !last.isWhitespace, !first.isWhitespace, !last.isWide, !first.isWide
        else { return false }
        return !"([{'’-—".contains(last) && !")]},.!?;:%'’-—".contains(first)
    }
}

extension Character {
    /// Whether it is written without spaces around it, as Chinese, Japanese and Korean are.
    var isWide: Bool {
        guard let scalar = unicodeScalars.first else { return false }
        return switch scalar.value {
        case 0x2E80...0x303E, 0x3041...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFF60:
            true
        default: false
        }
    }

    /// Whether a word may end between this and `next`, which punctuation and small kana forbid.
    fileprivate func parts(from next: Character) -> Bool {
        isWide && next.isWide && !"、。，．！？：；」』）】〉》〕・ー…々ゝゞっッ".contains(next) && !"「『（【〈《〔".contains(self)
    }
}

extension Unicode.Scalar {
    fileprivate var readsRightToLeft: Bool {
        switch value {
        case 0x0590...0x08FF: properties.isAlphabetic
        case 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }

    /// Whether the script joins its letters across a word, which moving them apart would break.
    fileprivate var joinsItsNeighbours: Bool {
        switch value {
        case 0x0900...0x0A7F, 0x0F00...0x0FFF, 0x1800...0x18AF, 0x1CD0...0x1CFF, 0xA840...0xA87F, 0xA8E0...0xA8FF, 0x11B00...0x11B5F:
            true
        default: readsRightToLeft
        }
    }
}

extension View {
    /// Draws the text with `renderer` and gives it the width its rows really take.
    func sung(by renderer: KaraokeRenderer) -> some View {
        textRenderer(renderer).padding(.trailing, 2 * KaraokeRenderer.spill)
    }
}
