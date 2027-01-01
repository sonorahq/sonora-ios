import SwiftUI
import UIKit

/// Something that can be done with a row, which a swipe to the left uncovers as a button.
struct RowAction: Identifiable {
    let title: String
    let icon: String
    /// Whether something is lost, which paints the button red.
    var destroys = false
    /// Whether the row goes with it. Such a row closes up first and `run` is called after that. An
    /// action that asks something, or that a service may refuse, leaves this off and the row slides back.
    var leaves = false
    let run: @MainActor () -> Void

    var id: String { title }
}

/// The actions of a row as entries of a menu, with the one a long swipe carries out at the end.
struct RowActionItems: View {
    let actions: [RowAction]

    var body: some View {
        ForEach(actions.reversed()) { action in
            Button(role: action.destroys ? .destructive : nil, action: action.run) {
                Label(action.title, icon: action.icon)
            }
            .tint(action.destroys ? .red : nil)
        }
    }
}

extension View {
    /// Puts actions behind a row, for a swipe to the left and for VoiceOver. The first stands at the
    /// right edge, and a long swipe carries it out. `gutter` is the space kept at that edge. While
    /// `enabled` is off, as for a row that is being dragged to another place, the row stays closed. A list
    /// that places its rows itself closes the gap on its own, so there `closes` is off.
    func rowActions(
        _ actions: [RowAction], gutter: CGFloat = Theme.gutter, enabled: Bool = true, closes: Bool = true
    ) -> some View {
        modifier(RowActions(actions: actions, gutter: gutter, enabled: enabled && !actions.isEmpty, closes: closes))
    }
}

private struct RowActions: ViewModifier {
    let actions: [RowAction]
    let gutter: CGFloat
    let enabled: Bool
    let closes: Bool

    /// How far the row is pulled, or where it goes. `grip` knows where it is on the way there.
    @State private var pull: CGFloat = 0
    @State private var open = false
    /// Whether letting go now carries out the first action.
    @State private var armed = false
    /// Whether the row has closed up.
    @State private var gone = false
    @State private var grip = RowGrip()
    @State private var size = CGSize.zero
    @ScaledMetric(relativeTo: .callout) private var scaled: CGFloat = 56

    private var side: CGFloat { min(scaled, 76) }
    /// How far the row stands aside once it is open.
    private var rest: CGFloat { CGFloat(actions.count) * (side + SwipeButtons.gap) + gutter }
    private var reach: CGFloat { max(rest + 40, size.width * 0.55) }

    func body(content: Content) -> some View {
        content
            .accessibilityActions {
                ForEach(actions) { action in Button(action.title, action: action.run) }
            }
            .overlay {
                if open {
                    Color.clear.contentShape(Rectangle()).onTapGesture { settle(open: false) }.accessibilityHidden(true)
                }
            }
            .modifier(
                RowSlide(
                    pull: pull, armed: armed, actions: actions, side: side, gutter: gutter, height: size.height, grip: grip,
                    run: { carryOut($0) }))
            .onGeometryChange(for: CGSize.self, of: \.size) { if !gone { size = $0 } }
            .frame(height: gone ? 0 : nil, alignment: .top)
            .clipped()
            .contentShape(Rectangle())
            .background { RowMark(grip: grip) }
            .gesture(
                AxisPan(
                    way: open ? .sideways : .left, enabled: enabled && !gone,
                    began: grab, moved: drag, ended: release))
            .onChange(of: enabled) { _, on in if !on, pull != 0 { settle(open: false) } }
            .onDisappear {
                guard !gone else { return }
                OpenRow.shared.forget(grip)
                (pull, open, armed) = (0, false, false)
            }
    }

    /// Takes the row where it is, also on its way somewhere.
    private func grab() {
        grip.start = grip.place
        OpenRow.shared.hold(grip) { settle(open: false) }
        still { pull = grip.start }
    }

    private func drag(_ distance: CGFloat) {
        pull = min(0, grip.start + distance)
        let ready = -pull > reach
        guard ready != armed else { return }
        Haptic.tap()
        withAnimation(.spring(duration: 0.28, bounce: 0.12)) { armed = ready }
    }

    private func release(_ distance: CGFloat, _ speed: CGFloat) {
        // A drag the system took away says nothing about what the finger wanted.
        let own = distance != 0 || speed != 0
        if own, armed, speed < 500, let first = actions.first { return carryOut(first, speed: speed) }
        settle(open: -(pull + speed * 0.12) > rest / 2, speed: speed)
    }

    private func settle(open stays: Bool, speed: CGFloat = 0) {
        if stays {
            OpenRow.shared.hold(grip) { settle(open: false) }
        } else {
            OpenRow.shared.forget(grip)
        }
        open = stays
        let goal = stays ? -rest : 0
        let way = goal - grip.place
        FrameMeter.watch("row", for: 0.5)
        let push = abs(way) > 1 ? min(30, max(-30, speed / way)) : 0
        withAnimation(.interpolatingSpring(stiffness: 360, damping: 38, initialVelocity: push)) {
            pull = goal
            armed = false
        }
    }

    private func carryOut(_ action: RowAction, speed: CGFloat = 0) {
        guard action.leaves else {
            settle(open: false, speed: speed)
            // What it opens would hold up the row on its way back.
            Task {
                try? await Task.sleep(for: .seconds(0.2))
                action.run()
            }
            return
        }
        OpenRow.shared.forget(grip)
        open = false
        FrameMeter.watch("row leaves", for: 0.5)
        withAnimation(.easeOut(duration: 0.22)) {
            pull = -size.width
            armed = action.id == actions.first?.id
        } completion: {
            guard !closes else { return }
            action.run()
            comeBack()
        }
        guard closes else { return }
        withAnimation(.smooth(duration: 0.3).delay(0.1)) {
            gone = true
        } completion: {
            action.run()
            comeBack()
        }
    }

    /// Shows the row again when its list still has it, since what was to take it out did not work.
    private func comeBack() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            still { (pull, armed) = (0, false) }
            withAnimation(.smooth(duration: 0.3)) { gone = false }
        }
    }

    private func still(_ change: () -> Void) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still, change)
    }
}

/// Moves the row and the buttons in the gap behind it as one, at every step of an animation too.
private struct RowSlide: ViewModifier, Animatable {
    var pull: CGFloat
    let armed: Bool
    let actions: [RowAction]
    let side: CGFloat
    let gutter: CGFloat
    let height: CGFloat
    let grip: RowGrip
    let run: (RowAction) -> Void

    var animatableData: CGFloat {
        get { pull }
        set { pull = newValue }
    }

    func body(content: Content) -> some View {
        let place = min(0, pull)
        let _ = grip.place = place
        content
            .offset(x: place)
            .background(alignment: .trailing) {
                if place < 0 {
                    SwipeButtons(
                        actions: actions, room: -place, side: side, gutter: gutter, inset: max(0, min(8, (height - 36) / 2)),
                        fill: armed ? 1 : 0, run: run)
                }
            }
    }
}

/// The buttons in the gap a pulled row leaves, round as the system's own. They grow with the gap, and the
/// first one takes all of it once `fill` is 1.
private struct SwipeButtons: View, Animatable {
    static let gap: CGFloat = 8

    let actions: [RowAction]
    /// How wide the gap is.
    let room: CGFloat
    /// The width of a button in a row that stands open.
    let side: CGFloat
    let gutter: CGFloat
    /// The space over and under a button.
    let inset: CGFloat
    var fill: CGFloat
    let run: (RowAction) -> Void

    var animatableData: CGFloat {
        get { fill }
        set { fill = newValue }
    }

    var body: some View {
        let count = CGFloat(actions.count)
        let rest = count * (side + Self.gap) + gutter
        let grown = min(1, room / rest)
        let each = side * grown + max(0, room - rest) / count
        let whole = room - (Self.gap + gutter) * grown
        HStack(spacing: 0) {
            ForEach(actions.reversed()) { action in
                let first = action.id == actions.first?.id
                let width = max(0, first ? mix(each, whole, fill) : each * (1 - fill))
                button(action, width: width, slide: first ? fill * (side - width) / 2 : 0, grown: grown)
                    .opacity(first ? 1 : 1 - fill)
                    .padding(.leading, Self.gap * grown * (first ? 1 : 1 - fill))
            }
        }
        .padding(.trailing, gutter * grown)
        .padding(.vertical, inset)
    }

    /// `slide` moves the icon off the middle, to stay by the row while its button grows. A button is never
    /// taller than wide, so it begins as a dot.
    private func button(_ action: RowAction, width: CGFloat, slide: CGFloat, grown: CGFloat) -> some View {
        Button {
            run(action)
        } label: {
            Icon(action.icon, size: 20)
                .foregroundStyle(action.destroys ? .white : Theme.title)
                .scaleEffect(mix(0.6, 1, grown))
                .opacity(segment(grown, 0.3, 0.85))
                .offset(x: slide)
                .frame(width: width)
                .frame(maxHeight: width)
                .background(action.destroys ? Color.red : Theme.ink.opacity(0.16))
                .clipShape(Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .accessibilityLabel(action.title)
    }
}

/// Where a row is right now, which its state does not know while it is on its way.
@MainActor
private final class RowGrip {
    nonisolated(unsafe) var place: CGFloat = 0
    /// Where the row was when the finger took it.
    var start: CGFloat = 0
    /// Covers the row at rest.
    weak var view: UIView?
}

private struct RowMark: UIViewRepresentable {
    let grip: RowGrip

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        grip.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { grip.view = view }
}

/// The one row whose actions are uncovered. It closes when a finger comes down anywhere else, when
/// another row is swiped and when its list scrolls.
@MainActor
private final class OpenRow: NSObject, UIGestureRecognizerDelegate {
    static let shared = OpenRow()

    private weak var grip: RowGrip?
    private var shut: () -> Void = {}
    private lazy var watch: TouchElsewhere = {
        let watch = TouchElsewhere()
        watch.delegate = self
        watch.leave = { [weak self] in self?.close() }
        return watch
    }()

    /// Keeps `grip` as the open row and closes the one before it.
    func hold(_ grip: RowGrip, shut: @escaping () -> Void) {
        if self.grip !== grip { close() }
        (self.grip, self.shut) = (grip, shut)
        if let window = grip.view?.window, watch.view !== window { window.addGestureRecognizer(watch) }
    }

    func forget(_ grip: RowGrip) {
        if self.grip === grip { (self.grip, shut) = (nil, {}) }
    }

    private func close() {
        let shut = shut
        (grip, self.shut) = (nil, {})
        shut()
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let row = grip?.view else { return false }
        watch.outside = !row.bounds.contains(touch.location(in: row))
        return true
    }

    /// A tap beside the open row only closes it, so whatever it landed on waits to hear of it.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        watch.outside && !(other is UIPanGestureRecognizer)
    }
}

/// Reports a touch that leaves the open row alone. It takes a tap for itself and lets go of a drag
/// and of a long press.
private final class TouchElsewhere: UIGestureRecognizer {
    /// Whether the finger came down beside the open row.
    var outside = false
    var leave: () -> Void = {}
    private var start = CGPoint.zero
    /// Goes up with every touch, so that the wait of one does not end the next.
    private var turn = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, numberOfTouches == touches.count else { return }
        start = touch.location(in: nil)
        guard outside else { return }
        leave()
        turn += 1
        let turn = turn
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.3))
            if let self, self.turn == turn, state == .possible { state = .failed }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, let point = touches.first?.location(in: nil) else { return }
        let (x, y) = (abs(point.x - start.x), abs(point.y - start.y))
        guard max(x, y) > 10 else { return }
        if !outside, y > x { leave() }
        state = .failed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = outside ? .recognized : .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = .failed }
    }

    override func reset() {
        super.reset()
        turn += 1
    }
}
