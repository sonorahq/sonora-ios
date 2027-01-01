import SwiftUI
import UIKit

/// Where a held row hangs in its pane, and how the list under it rolls on while the row is kept near
/// the top or the bottom. Every list whose rows a finger can carry goes by it.
@MainActor
@Observable
final class Hang {
    /// What rolls under the held row.
    struct Reel {
        let offset: () -> CGFloat
        /// The offsets at which there is nothing further up or down for the row to go to.
        let ends: () -> (up: CGFloat, down: CGFloat)
        let scroll: (CGFloat) -> Void
    }

    /// How rows change places. A drop moves the list and the rows that stepped aside at once, so
    /// both have to go by the same spring to stand still together.
    static let shuffle = Animation.spring(duration: 0.32, bounce: 0.08)

    /// The top of the held row in the pane.
    var y: CGFloat = 0
    @ObservationIgnored var reel: Reel?
    /// Where in the row the finger took hold, and where the row would be without any limit.
    @ObservationIgnored private var grab: CGFloat = 0
    @ObservationIgnored private var wanted: CGFloat = 0
    /// Where the row lies at the very bottom of the pane.
    @ObservationIgnored private var bottom: CGFloat = 0
    /// Between these the row stays whole and in sight.
    @ObservationIgnored private var reach: ClosedRange<CGFloat> = 0...0
    /// Past these the list rolls on.
    @ObservationIgnored private var calm: ClosedRange<CGFloat> = 0...0
    /// Where the rolling list goes next, and for how long it has rolled at full speed.
    @ObservationIgnored private var goal: CGFloat?
    @ObservationIgnored private var rush: Double = 0
    @ObservationIgnored private var ticker: FrameClock?
    @ObservationIgnored private let clicks = UISelectionFeedbackGenerator()
    @ObservationIgnored private var clicked = Date.distantPast

    /// Takes the row whose top is at `top`, in a pane that is `height` tall.
    func take(at finger: CGFloat, top: CGFloat, pitch: CGFloat, height: CGFloat) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        clicks.prepare()
        FrameMeter.watch("row carries", for: 3)
        (y, wanted, grab, bottom) = (top, top, finger - top, height - pitch)
        // A row that was lifted near an edge stays there until the finger moves it.
        reach = min(20, y)...max(bottom - 40, y)
        calm = min(40, y - 8)...max(bottom - 60, y + 8)
    }

    /// Moves the row to the finger.
    func move(to finger: CGFloat) {
        wanted = finger - grab
        reach = min(20, max(reach.lowerBound, wanted))...max(bottom - 40, min(reach.upperBound, wanted))
        calm = min(40, max(calm.lowerBound, wanted - 8))...max(bottom - 60, min(calm.upperBound, wanted + 8))
        let next = min(reach.upperBound, max(reach.lowerBound, wanted))
        if next != y { y = next }
        if calm.contains(wanted) {
            still()
        } else if ticker == nil {
            ticker = FrameClock { [weak self] in self?.roll(for: $0) }
        }
    }

    /// Ends the rolling, as every drop has to.
    func still() {
        ticker = nil
        goal = nil
        rush = 0
    }

    /// Goes on from where the list is now, after something else than rolling moved it.
    func catchUp() { goal = nil }

    /// Lets the phone click for a row that stepped aside. A list that rolls fast passes more of them
    /// than a finger can tell apart.
    func click() {
        guard Date.now.timeIntervalSince(clicked) > 0.05 else { return }
        clicked = .now
        clicks.selectionChanged()
    }

    /// The nearer the edge the faster the list goes, and it gathers more speed the longer the row is
    /// kept there.
    private func roll(for time: Double) {
        guard let reel else { return still() }
        let up = wanted < calm.lowerBound
        let depth = min(1, max(calm.lowerBound - wanted, wanted - calm.upperBound, 0) / 64)
        rush = depth > 0.85 ? min(2.5, rush + time) : 0
        let speed = (60 + 1300 * depth * depth) * (1 + rush)
        let ends = reel.ends()
        let from = goal ?? reel.offset()
        guard up ? from > ends.up : from < ends.down else { return }
        let next = up ? max(ends.up, from - speed * time) : min(ends.down, from + speed * time)
        goal = next
        reel.scroll(next)
    }
}

/// Calls back before every frame of the screen with the seconds since the last one, for as long as it
/// is kept.
@MainActor
final class FrameClock {
    private final class Target: NSObject {
        let tick: (Double) -> Void
        private var last: Double?

        init(_ tick: @escaping (Double) -> Void) { self.tick = tick }

        @objc func frame(_ link: CADisplayLink) {
            // A frame that came late counts whole, up to a pause that would show as a leap.
            let step = last.map { link.targetTimestamp - $0 } ?? link.duration
            last = link.targetTimestamp
            tick(min(0.1, step))
        }
    }

    private nonisolated(unsafe) let link: CADisplayLink

    init(_ tick: @escaping (Double) -> Void) {
        link = CADisplayLink(target: Target(tick), selector: #selector(Target.frame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
    }

    deinit { link.invalidate() }
}

/// The dots a row is held by. The list itself listens for the finger on them.
struct GripDots: View {
    var bright = false

    var body: some View {
        Icon("grip-vertical", size: 18).foregroundStyle(Theme.ink.opacity(bright ? 0.8 : 0.38))
    }
}

/// A row in a finger's hold, on a plate that rises as it is lifted and goes as it falls.
struct LiftedRow<Face: View>: View {
    let lifted: Bool
    /// How far the plate stays clear of the sides.
    var inset: CGFloat = 12
    /// The row, told whether it is up.
    @ViewBuilder let face: (Bool) -> Face

    @State private var arrived = false

    var body: some View {
        let up = lifted && arrived
        face(up)
            .background {
                // The rows it passes over blur behind it, so their names never mix with its own.
                ZStack {
                    RoundedRectangle.smooth(Radius.card).fill(.ultraThinMaterial)
                    RoundedRectangle.smooth(Radius.card).fill(Theme.ink.opacity(0.06))
                }
                .padding(.horizontal, inset)
                .opacity(up ? 1 : 0)
            }
            .scaleEffect(up ? 1.02 : 1)
            .animation(.spring(duration: 0.25), value: up)
            .onAppear { arrived = true }
    }
}

/// What a row of `CarryRows` is doing.
enum RowStance {
    /// Nothing is held.
    case resting
    /// Another row is held, or this one is and hangs elsewhere.
    case aside
    /// It is the held row, up or on its way down.
    case lifted, falling
}

/// Rows of one height inside a scroll view, which a finger carries to other places after it rested on
/// one. Only those near the screen exist, and the held one belongs to the list as a whole, so it goes
/// any distance.
struct CarryRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let pitch: CGFloat
    /// How many rows from the first on can change places.
    let movable: Int
    /// How far from the right edge a finger takes hold, or nil for the whole row.
    var grip: CGFloat?
    /// How far the plate of a held row stays clear of the sides.
    var inset: CGFloat = 12
    /// Hears a tap on a row that can move, for rows held anywhere. A button in the row would keep the
    /// finger, and it would go off at the end of every hold.
    var tapped: ((Item) -> Void)?
    /// Called at the drop with the row's place and the gap it goes to, counted before the move.
    let move: (_ from: Int, _ gap: Int) -> Void
    @ViewBuilder let row: (Item, Int, RowStance) -> Row

    @State private var board = CarryBoard<Item>()

    private struct Spot: Identifiable {
        let index: Int
        let item: Item
        var id: Item.ID { item.id }
    }

    var body: some View {
        let held = board.held
        ZStack(alignment: .top) {
            Color.clear
            ForEach(board.window.clamped(to: 0..<items.count).map { Spot(index: $0, item: items[$0]) }) { spot in
                let place = CGFloat(spot.index) * pitch + board.aside(spot.index) * pitch
                row(spot.item, spot.index, held == nil ? .resting : .aside)
                    .frame(height: pitch)
                    .overlay {
                        if let tapped, spot.index < movable {
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture { if board.held?.item.id != spot.id { tapped(spot.item) } }
                                .accessibilityHidden(true)
                        }
                    }
                    .offset(y: place)
                    .animation(Hang.shuffle, value: place)
                    .opacity(held?.item.id == spot.id ? 0 : 1)
            }
            if let held {
                LiftedRow(lifted: !held.falling, inset: inset) { up in
                    row(held.item, held.from, up ? .lifted : .falling).frame(height: pitch)
                }
                .modifier(Carried(board: board))
                .id(held.turn)
                .transition(.identity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .frame(height: CGFloat(items.count) * pitch, alignment: .top)
        .background { ListSight(board: board) }
        .onGeometryChange(for: Range<Int>.self) { [pitch] proxy in
            guard let seen = proxy.bounds(of: .scrollView(axis: .vertical)) else { return 0..<Int.max }
            let first = max(0, Int((seen.minY / pitch).rounded(.down)) - 3)
            return first..<max(first, Int((seen.maxY / pitch).rounded(.up)) + 3)
        } action: {
            board.window = $0
        }
        .gesture(
            HoldPan(
                space: .window, allows: { board.index(at: $0, among: movable, pitch: pitch, grip: grip) != nil },
                began: { point in
                    guard let index = board.index(at: point, among: movable, pitch: pitch, grip: grip),
                        items.indices.contains(index)
                    else { return }
                    board.lift(items[index], at: index, of: movable, pitch: pitch, finger: point)
                },
                moved: { board.carry(to: $0) }, ended: { board.drop(move) }, cancelled: { board.cancel() })
        )
        .onDisappear { board.cancel() }
    }
}

/// Follows the held row without evaluating the list.
private struct Carried<Item: Identifiable>: ViewModifier {
    let board: CarryBoard<Item>

    func body(content: Content) -> some View { content.offset(y: board.place) }
}

/// The held row of a `CarryRows` and the scroll view it is carried through.
@MainActor
@Observable
private final class CarryBoard<Item: Identifiable> {
    struct Held {
        /// Told apart from the last time the same row was held.
        let turn: Int
        let item: Item
        var from: Int
        /// The gap it would fall into, counted in the list as it stands.
        var gap: Int
        var falling = false
    }

    var window = 0..<0
    private(set) var held: Held?
    /// The top of the held row, counted from the top of the list.
    private(set) var place: CGFloat = 0

    /// Lies behind the rows and is as large as they are.
    @ObservationIgnored weak var sight: UIView?
    @ObservationIgnored private let hang = Hang()
    @ObservationIgnored private var turns = 0
    @ObservationIgnored private var movable = 0
    @ObservationIgnored private var pitch: CGFloat = 1

    /// The scroll view around the list, where the part of it that shows begins and how tall that is.
    private var pane: (list: UIScrollView, offset: CGFloat, height: CGFloat)? {
        var next = sight?.superview
        while let here = next {
            if let list = here as? UIScrollView {
                let inset = list.adjustedContentInset
                return (list, list.contentOffset.y + inset.top, list.bounds.height - inset.top - inset.bottom)
            }
            next = here.superview
        }
        return nil
    }

    /// The top of the list in the scroll view's content.
    private func top(in list: UIScrollView) -> CGFloat { sight.map { $0.convert(CGPoint.zero, to: list).y } ?? 0 }

    /// How many rows, up or down, the one at `index` steps aside for the held one.
    func aside(_ index: Int) -> CGFloat {
        guard let held, !held.falling else { return 0 }
        if index > held.from, index < held.gap { return -1 }
        if index < held.from, index >= held.gap { return 1 }
        return 0
    }

    /// The row a finger at `point` of the window may take hold of.
    func index(at point: CGPoint, among movable: Int, pitch: CGFloat, grip: CGFloat?) -> Int? {
        guard held?.falling ?? true, let sight else { return nil }
        let spot = sight.convert(point, from: nil)
        guard spot.y >= 0, grip.map({ spot.x >= sight.bounds.width - $0 }) ?? true else { return nil }
        let index = Int(spot.y / pitch)
        return index < movable ? index : nil
    }

    func lift(_ item: Item, at index: Int, of movable: Int, pitch: CGFloat, finger: CGPoint) {
        guard let sight, let pane else { return }
        turns += 1
        (self.movable, self.pitch) = (movable, pitch)
        place = CGFloat(index) * pitch
        held = Held(turn: turns, item: item, from: index, gap: index)
        let top = top(in: pane.list) - pane.offset
        hang.reel = Hang.Reel(
            offset: { [weak self] in self?.pane?.offset ?? 0 }, ends: { [weak self] in self?.ends ?? (0, 0) },
            scroll: { [weak self] in self?.scroll(to: $0) })
        hang.take(at: sight.convert(finger, from: nil).y + top, top: top + place, pitch: pitch, height: pane.height)
    }

    func carry(to finger: CGPoint) {
        guard let held, !held.falling, let sight, let pane else { return }
        hang.move(to: sight.convert(finger, from: nil).y + top(in: pane.list) - pane.offset)
        follow()
    }

    /// Lets go of the row. The move is made at once, so that nothing waits for the row to arrive.
    func drop(_ move: (Int, Int) -> Void) {
        guard let done = held, !done.falling else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if done.gap != done.from {
                move(done.from, done.gap)
                held?.from = done.gap > done.from ? done.gap - 1 : done.gap
            }
        }
        fall()
    }

    /// Puts the row back, for a touch the system took away.
    func cancel() {
        guard let held, !held.falling else { return }
        fall()
    }

    private func fall() {
        hang.still()
        guard let now = held else { return }
        held?.falling = true
        held?.gap = now.from
        withAnimation(Hang.shuffle, completionCriteria: .removed) {
            place = CGFloat(now.from) * pitch
        } completion: { [self] in
            guard held?.turn == now.turn else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { held = nil }
        }
    }

    private var ends: (up: CGFloat, down: CGFloat) {
        guard let pane else { return (0, 0) }
        let top = top(in: pane.list)
        let most = max(0, pane.list.contentSize.height - pane.height)
        return (max(0, top - 44), min(most, top + CGFloat(movable) * pitch + 64 - pane.height))
    }

    private func scroll(to offset: CGFloat) {
        guard let pane else { return }
        pane.list.contentOffset.y = offset - pane.list.adjustedContentInset.top
        follow()
    }

    /// Finds where in the list the held row hangs now, and the gap under it.
    private func follow() {
        guard let held, !held.falling, let pane else { return }
        let next = min(CGFloat(movable - 1) * pitch, max(0, hang.y + pane.offset - top(in: pane.list)))
        if next != place { place = next }
        let slot = Int((next / pitch).rounded())
        let gap = slot > held.from ? slot + 1 : slot
        guard gap != held.gap else { return }
        self.held?.gap = gap
        hang.click()
    }
}

/// Finds the scroll view around a list and where the list lies in it.
private struct ListSight<Item: Identifiable>: UIViewRepresentable {
    let board: CarryBoard<Item>

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { board.sight = view }
}
