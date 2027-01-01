import SwiftUI

/// One line of the queue and where it lies.
struct QueueLine {
    /// A line below the past knows its place among the songs to come. For a head that is the place of
    /// the first song under it.
    enum Kind {
        case past(Queued)
        case head(QueuedAs, Int)
        case song(Int, Queued)
    }

    let kind: Kind
    /// Its top, counted from the top of the list.
    let y: CGFloat

    var key: String {
        switch kind {
        case .past(let song): "past-\(song.uid)"
        case .head(let reason, _): "head-\(reason)"
        case .song(_, let song): song.uid
        }
    }
}

/// What the queue pane draws and where: the lines, how far they are scrolled, and the song a finger
/// carries. The carried song hangs over the list and belongs to no row, so the list may scroll any
/// distance under it. Every height is known, so the board places each line itself and only those near
/// the pane exist. A lazy stack loses its place when a song moves far.
@MainActor
@Observable
final class QueueBoard {
    /// A song on its way to another place.
    struct Held {
        enum Stage {
            case carried
            /// Let go of, until the core reports the queue that made.
            case dropped
            /// On its way into its place.
            case falling
        }

        /// Told apart from the last time the same song was held.
        let turn: Int
        let song: Queued
        /// Its place among the songs to come.
        var from: Int
        var stage = Stage.carried
    }

    /// Holds a head in the pane while the list moves under it. One that was in its place stands still, and
    /// the switch comes down to its place from where it stopped at the top.
    struct Stand {
        /// Where the head was when the list set out.
        let from: CGFloat
        /// How far the list had to go.
        let way: CGFloat

        /// The place of the head while the list has `left` to go.
        func place(_ left: CGFloat) -> CGFloat {
            QueueBoard.pin + (from - QueueBoard.pin) * min(1, abs(left) / way)
        }
    }

    static let gutter = PlayerLayout.margin
    /// How far from the right edge a finger takes hold of a handle.
    static let grip = (gutter + 4) * 2
    static let plainHead: CGFloat = 46
    static let sourceHead: CGFloat = 62
    /// The switch for similar songs with the room above and below it that songs fade out in.
    static let switchRow: CGFloat = 80
    static let switchFoot: CGFloat = 10
    /// Where the switch stops in the pane when the list goes on under it. Its row, which stands at the
    /// foot of that room, then begins at the very top.
    static let switchTop = switchFoot + Theme.pitch - switchRow
    /// What the fade at the bottom hides, which the end of the list scrolls clear of.
    private static let foot: CGFloat = 64
    /// The same for the first song at the top.
    private static let lead: CGFloat = 32
    /// The room over what comes next, which parts it from what played. The give of the wall stays within
    /// it, so nothing that played shows while the list rests.
    private nonisolated static let brow: CGFloat = 20
    /// The most spare lines. A list that rolls at full speed passes about one in a frame.
    private static let most = 4

    /// The queue as the list draws it. The core's report is taken in together with the drop that
    /// caused it, so a moved song travels from the finger to its new place in one go.
    private(set) var queue = Queue(past: [], current: nil, upcoming: [], source: nil)
    private(set) var lines: [QueueLine] = []
    /// The switch for similar songs: the place of the first song under it, and its top in the list. It
    /// is drawn at all times, since it stays at `switchTop` when the list goes on under it.
    private(set) var plate: (first: Int, y: CGFloat) = (0, 0)
    /// How the head over the next song is held in the pane while the list goes on to that song under it.
    private(set) var stand: Stand?
    /// The lines in sight and a few around them.
    private(set) var window = 0..<0
    /// Where the last line ends.
    private(set) var end: CGFloat = 0
    var position = ScrollPosition()
    /// Whether a line is cut at the top of the pane, which fades the list out there. While the list rests
    /// only the empty room over what comes next lies at the top.
    private(set) var deep = false
    private(set) var size = CGSize.zero
    @ObservationIgnored let detent = QueueDetent()
    private(set) var held: Held?
    /// The gap the held song would fall into, counted in the list as it stands.
    private(set) var gap = 0
    /// Where the held song hangs in the pane. Only the song itself reads that.
    let hang = Hang()
    /// How far the list scrolled since the held song began to fall.
    private(set) var slid: CGFloat = 0

    /// The top of every song to come.
    @ObservationIgnored private var tops: [CGFloat] = []
    /// The last gap ahead of the similar tracks, where the core keeps the songs of the queue.
    @ObservationIgnored private var border = 0
    @ObservationIgnored private var offset: CGFloat = 0
    /// How many lines the window holds beyond each edge of the pane. A list that comes into sight has
    /// none and gets them once it stands.
    @ObservationIgnored private var spare = 0
    /// How many lines the window may hold. A list that comes into sight gets one more every frame, as
    /// all of them at once would stop the animation that brings it.
    @ObservationIgnored private var room = 0
    @ObservationIgnored private var filler: FrameClock?
    @ObservationIgnored private var growth: Task<Void, Never>?
    /// Whether the pane is in sight, and whether the core reported a queue since it was.
    @ObservationIgnored private var shown = true
    @ObservationIgnored private var stale = false
    /// Told apart from the last place asked for, or asking for the same one again does nothing.
    @ObservationIgnored private var nudge: CGFloat = 0
    /// Whether the list keeps what comes next at its top. Scrolling away ends it, and picking a song
    /// or scrolling back brings it on again.
    @ObservationIgnored private var following = true
    @ObservationIgnored private var turns = 0
    @ObservationIgnored private var falls = 0
    /// Where the list was when the held song began to fall.
    @ObservationIgnored private var base: CGFloat = 0

    /// The offset at which what comes next is at the top, with all that played out of sight above it.
    var resting: CGFloat { queue.past.isEmpty ? 0 : Self.lead + CGFloat(queue.past.count) * Theme.pitch }

    /// Where the head of what comes next is in the pane while the list rests.
    nonisolated static let pin = brow

    /// Where the switch for similar songs is drawn in the pane.
    private var switchPlace: CGFloat {
        if plate.first == 0, let stand { return stand.place(offset - resting) }
        return max(Self.switchTop, plate.y - offset)
    }

    /// How tall the list is. A short queue has room below it to rest with what comes next at the top.
    var height: CGFloat { max(end + Self.foot, resting + size.height) }

    /// Whether the held song is out of its place, with the others making room for it.
    private var open: Held? {
        guard let held, held.stage != .falling else { return nil }
        return held
    }

    /// How far the song at `index` steps aside for the held one.
    func aside(_ index: Int) -> CGFloat {
        guard let from = open?.from else { return 0 }
        if index > from, index < gap { return -Theme.pitch }
        if index < from, index >= gap { return Theme.pitch }
        return 0
    }

    /// How far a head steps aside when the held song would change to its other side. One let go right
    /// after the songs queued by hand joins them, as the core has it.
    func aside(over first: Int) -> CGFloat {
        guard let from = open?.from else { return 0 }
        let joins = first > 0 && first <= queue.upcoming.count && queue.upcoming[first - 1].reason == .asked
        if from < first, gap > first { return -Theme.pitch }
        if from >= first, gap < first || gap == first && joins { return Theme.pitch }
        return 0
    }

    private func layOut(_ queue: Queue) {
        self.queue = queue
        detent.place = resting
        var lines: [QueueLine] = []
        var tops: [CGFloat] = []
        var y = Self.lead
        func add(_ kind: QueueLine.Kind, _ height: CGFloat) {
            lines.append(QueueLine(kind: kind, y: y))
            y += height
        }
        for song in queue.past { add(.past(song), Theme.pitch) }
        y = resting + Self.brow
        var reason: QueuedAs?
        border = 0
        // The switch stays in reach when nothing similar is there yet.
        let similar = queue.upcoming.firstIndex { $0.reason == .similar } ?? queue.upcoming.count
        for (index, song) in queue.upcoming.enumerated() {
            if index == similar {
                plate = (index, y)
                y += Self.switchRow
            }
            if song.reason != reason {
                switch song.reason {
                case .similar: break
                case .context: add(.head(.context, index), Self.sourceHead)
                case .asked: add(.head(.asked, index), Self.plainHead)
                }
                reason = song.reason
            }
            if song.reason != .similar { border = index + 1 }
            tops.append(y)
            add(.song(index, song), Theme.pitch)
        }
        if similar == queue.upcoming.count {
            plate = (similar, y)
            y += Self.switchRow
        }
        // A window past the end of the new lines would read songs that are gone.
        window = 0..<0
        (self.lines, self.tops, end) = (lines, tops, y)
        look()
    }

    /// Keeps the lines in the pane and the spare ones around them in the window.
    private func look() {
        guard size.height > 0 else { return }
        let margin = Theme.pitch * CGFloat(spare)
        // The tallest line decides, so none leaves while a part of it still shows.
        let first = lines.partition { $0.y + Self.sourceHead > offset - margin }
        let last = lines.partition { $0.y >= offset + size.height + margin }
        let next = first..<min(last, first + room)
        if next != window { window = next }
        if next.upperBound == last { filler = nil }
    }

    /// The song to come that is drawn at `y` of the pane.
    private func index(at y: CGFloat) -> Int? {
        let place = y + offset
        let index = tops.partition { $0 > place } - 1
        return index >= 0 && place < tops[index] + Theme.pitch ? index : nil
    }

    /// Fills the window line by line, first with what shows and with the spare ones once the pane stands.
    private func grow() {
        var still = Transaction()
        still.disablesAnimations = true
        (spare, room) = (0, 1)
        filler = FrameClock { [weak self] _ in
            guard let self, size.height > 0 else { return }
            room += 1
            withTransaction(still) { self.look() }
        }
        growth?.cancel()
        growth = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            finish()
            while spare < Self.most, !Task.isCancelled {
                spare += 1
                look()
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// Lets the window hold as many lines as it needs from now on.
    private func finish() {
        filler = nil
        room = .max / 2
    }

    func resized(to size: CGSize) {
        self.size = size
        look()
        if following { rest() }
    }

    func scrolled(to offset: CGFloat) {
        self.offset = offset
        if stand != nil, abs(offset - resting) < 0.5 { stand = nil }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { look() }
        shade()
        guard let held else { return }
        if held.stage == .falling { slid = offset - base } else { follow() }
    }

    /// Fades the top of the list in or out. A head that stands still covers the songs that pass under it
    /// and needs no fade, which would dim the head itself.
    private func shade() {
        let now = stand == nil && offset > 8 && abs(offset - resting) > 8
        guard now != deep else { return }
        withAnimation(.easeOut(duration: 0.2)) { deep = now }
    }

    func scrolls(_ phase: ScrollPhase) {
        switch phase {
        case .interacting:
            following = false
            stand = nil
            finish()
            spare = max(spare, 2)
        case .idle:
            detent.stands()
            if abs(offset - resting) < Theme.pitch { following = true }
        default: break
        }
    }

    /// Hides the pane or brings it back into sight, where it opens on what comes next.
    func show(_ shown: Bool, _ queue: Queue) {
        self.shown = shown
        guard shown else {
            cancel()
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if stale { start(with: queue) }
            following = true
            if abs(offset - resting) > 1 { rest() }
        }
    }

    /// Keeps to what comes next again once a song was picked.
    func picked() { following = true }

    /// Puts what comes next at the top.
    private func rest() {
        nudge = nudge == 0 ? 0.01 : 0
        position.scrollTo(y: resting + nudge)
    }

    /// Rests the list again until it got there, as a scroll view stops at the end it had before.
    private func settle() async {
        for wait in [16, 60, 400] {
            try? await Task.sleep(for: .milliseconds(wait))
            guard following, open == nil else { return }
            if abs(offset - resting) > 1 { withAnimation(Hang.shuffle) { rest() } }
        }
    }

    /// Takes a queue in as it is, with only the lines that show.
    func start(with queue: Queue) {
        detent.stopped = { [weak self] in self?.following = true }
        stale = false
        stand = nil
        held = nil
        grow()
        self.queue = queue
        // The window has to know where the list will open, or it would begin with the oldest songs.
        offset = resting
        layOut(queue)
        rest()
    }

    /// Draws the queue the core reported. A held song stays under the finger wherever it is now, and
    /// one that is no longer to come is let go of. A pane out of sight takes it in when it shows again.
    func take(in new: Queue) {
        guard shown else {
            stale = true
            return
        }
        finish()
        let last = queue.past.last?.uid
        let landed = held?.stage == .dropped
        let (head, rested) = (queue.upcoming.first?.reason, stand != nil || abs(offset - resting) < 1)
        let switched = switchPlace
        hang.catchUp()
        withAnimation(Hang.shuffle) {
            layOut(new)
            if let turn = held?.turn, let song = held?.song {
                if let from = new.upcoming.firstIndex(where: { $0.uid == song.uid }) {
                    held?.from = from
                    if held?.stage != .carried { fall(turn) }
                } else {
                    release()
                }
            }
            // A song may have changed while another was held, which left the list where it was.
            guard following, open == nil, landed || new.past.last?.uid != last else { return }
            let way = abs(offset - resting)
            let from: CGFloat? =
                if plate.first == 0 {
                    switched < Self.pin + 1 ? switched : nil
                } else {
                    rested && head == new.upcoming.first?.reason ? Self.pin : nil
                }
            stand = way > 1 ? from.map { Stand(from: $0, way: way) } : nil
            if end + Self.foot > resting + size.height {
                rest()
            } else {
                // The scroll view goes no further than its songs reached before, so a short queue is
                // scrolled once the new ones are laid out.
                Task { await settle() }
            }
        }
        if open != nil { follow() }
    }

    /// Whether a finger that comes down at `point` takes hold of a handle. One that stops a list in
    /// motion never holds on, since the list takes that finger at once.
    func grips(at point: CGPoint) -> Bool {
        let switched = switchPlace
        guard open == nil, point.x >= size.width - Self.grip, !(switched..<switched + Self.switchRow).contains(point.y)
        else { return false }
        return index(at: point.y) != nil
    }

    /// Lifts the song whose handle is at `point`.
    func lift(at point: CGPoint) {
        guard open == nil, let index = index(at: point.y) else { return }
        turns += 1
        stand = nil
        held = Held(turn: turns, song: queue.upcoming[index], from: index)
        gap = index
        slid = 0
        hang.reel = Hang.Reel(
            offset: { [weak self] in self?.offset ?? 0 }, ends: { [weak self] in self?.ends ?? (0, 0) },
            scroll: { [weak self] in
                self?.following = false
                self?.position.scrollTo(y: $0)
            })
        hang.take(at: point.y, top: tops[index] - offset, pitch: Theme.pitch, height: size.height)
    }

    /// Moves the held song to the finger.
    func carry(to point: CGPoint) {
        guard held?.stage == .carried else { return }
        hang.move(to: point.y)
        follow()
    }

    /// Lets go of the held song. Answers with the move the core has to make, or nil when the song
    /// falls back into its own place.
    func drop() -> (from: Int, gap: Int)? {
        guard let done = held, done.stage == .carried else { return nil }
        hang.still()
        guard gap != done.from else {
            fallBack(done.turn)
            return nil
        }
        held?.stage = .dropped
        Task {
            // A move the core turned down is never reported.
            try? await Task.sleep(for: .milliseconds(450))
            if held?.stage == .dropped { fallBack(done.turn) }
        }
        return (done.from, gap)
    }

    /// Puts the held song back, for a touch the system took away.
    func cancel() {
        guard let held, held.stage == .carried else { return }
        hang.still()
        fallBack(held.turn)
    }

    /// Finds the gap the held song hangs over.
    private func follow() {
        guard let held, held.stage == .carried, tops.indices.contains(held.from) else { return }
        let place = hang.y + offset
        let half = Theme.pitch / 2
        // A song steps aside once half of it is covered, on whichever side the held one comes from.
        let passed = tops[(held.from + 1)...].partition { $0 >= place + half }
        var next = passed > held.from + 1 ? passed : tops[..<held.from].partition { $0 >= place - half }
        if queue.upcoming[held.from].reason != .similar { next = min(next, border) }
        if next == held.from + 1 { next = held.from }
        guard next != gap else { return }
        gap = next
        hang.click()
    }

    private func fallBack(_ turn: Int) {
        guard held?.turn == turn else { return }
        withAnimation(Hang.shuffle) {
            fall(turn)
            if following { rest() }
        }
    }

    /// Sends the held song to its place in the list, which shows its own row again once it is there.
    private func fall(_ turn: Int) {
        guard let now = held, now.turn == turn, tops.indices.contains(now.from) else { return release() }
        if now.stage != .falling {
            base = offset
            held?.stage = .falling
        }
        falls += 1
        let fall = falls
        withAnimation(Hang.shuffle, completionCriteria: .removed) {
            hang.y = tops[now.from] - base
        } completion: { [self] in
            guard fall == falls, held?.turn == turn else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { held = nil }
        }
    }

    /// Lets the held song go without a place to fall into.
    private func release() {
        hang.still()
        held = nil
    }

    /// Where rolling stops, since the song can go no further. For one of the queue that is at the similar
    /// tracks.
    private var ends: (up: CGFloat, down: CGFloat) {
        guard let held, tops.indices.contains(held.from) else { return (offset, offset) }
        let similar = queue.upcoming[held.from].reason == .similar
        let bottom = similar || border == tops.count ? end : tops[border - 1] + Theme.pitch + Self.switchRow
        return (resting, bottom + Self.foot - size.height)
    }
}

extension RandomAccessCollection where Index == Int {
    /// The first place from which on `beyond` holds, for songs in order.
    fileprivate func partition(_ beyond: (Element) -> Bool) -> Int {
        var (low, high) = (startIndex, endIndex)
        while low < high {
            let middle = (low + high) / 2
            if beyond(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
