import SwiftUI
import UIKit

/// A drag along one axis that knows its place among scroll views. It starts only when the finger
/// sets off its way, and one that pulls down waits for the list under the finger to be at its top.
struct AxisPan: UIGestureRecognizerRepresentable {
    enum Way {
        case down, up, sideways, left
        /// Up or down, for a player caught between its two poses, which a finger may throw either way.
        case caught
    }

    var way: Way
    /// Whether a new drag may start. One that is under way goes on when this turns false.
    var enabled = true
    /// Asked with the finger's speed before a sideways drag starts, and may turn it down.
    var allows: (CGFloat) -> Bool = { _ in true }
    /// How far from the left of the screen a sideways drag has to start to go to the right.
    var lead: CGFloat = 0
    var began: () -> Void = {}
    /// Where in the view the finger is, told as the drag starts and with every step of it.
    var follows: ((CGPoint) -> Void)?
    /// How far the finger is from where the drag started.
    var moved: (CGFloat) -> Void
    /// How far it got, sideways from where the finger came down, and how fast it left in points a second.
    var ended: (_ distance: CGFloat, _ speed: CGFloat) -> Void
    /// The system took the finger away. Without it that ends the drag where it started, at rest.
    var cancelled: (() -> Void)?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.way = way
        context.coordinator.enabled = enabled
        context.coordinator.allows = allows
        context.coordinator.lead = lead
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.way = way
        context.coordinator.enabled = enabled
        context.coordinator.allows = allows
        context.coordinator.lead = lead
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let upright = way != .sideways && way != .left
        let (offset, speed) = (pan.translation(in: nil), pan.velocity(in: nil))
        let (distance, pace) = upright ? (offset.y, speed.y) : (offset.x, speed.x)
        switch pan.state {
        case .began:
            context.coordinator.take(pan)
            began()
            follows?(context.converter.localLocation)
        case .changed:
            follows?(context.converter.localLocation)
            moved(distance - context.coordinator.start)
        case .ended: ended(distance, pace)
        case .cancelled, .failed: if let cancelled { cancelled() } else { ended(0, 0) }
        default: break
        }
    }

    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var way = Way.down
        var enabled = true
        var allows: (CGFloat) -> Bool = { _ in true }
        var lead: CGFloat = 0
        /// How far a sideways finger was when its drag began.
        private(set) var start: CGFloat = 0

        /// Begins the drag where the finger is, as the distance before that would show as a jump. A quick finger may
        /// lift before its next step, so a sideways drag keeps that distance and the speed, which a reset would clear.
        func take(_ pan: UIPanGestureRecognizer) {
            let across = way == .sideways || way == .left
            start = across ? pan.translation(in: nil).x : 0
            if !across { pan.setTranslation(.zero, in: nil) }
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return true }
            guard enabled else { return false }
            let speed = pan.velocity(in: nil)
            let upright = abs(speed.y) > abs(speed.x)
            switch way {
            case .down:
                guard upright, speed.y > 0 else { return false }
                // A quick finger is far from where it came down by now, maybe over another list.
                let (point, way) = (pan.location(in: view), pan.translation(in: view))
                return lists(under: CGPoint(x: point.x - way.x, y: point.y - way.y), in: view).allSatisfy {
                    $0.contentOffset.y <= -$0.adjustedContentInset.top + 1
                }
            case .caught: return upright
            case .up: return upright && speed.y < 0
            case .sideways:
                // Where the finger came down counts, which a quick one has long left.
                let start = pan.location(in: nil).x - pan.translation(in: nil).x
                return !upright && (speed.x < 0 || start >= lead) && allows(speed.x)
            case .left: return !upright && speed.x < 0
            }
        }

        /// A list keeps still until this drag has decided whether it is its own.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            if other.delegate is Coordinator { return false }
            return other is UIPanGestureRecognizer && other.view is UIScrollView
        }

        /// The upright lists between the touched view and the one the drag is on.
        private func lists(under point: CGPoint, in view: UIView) -> [UIScrollView] {
            var found: [UIScrollView] = []
            var next = view.hitTest(point, with: nil)
            while let here = next {
                if let list = here as? UIScrollView, list.contentSize.height > list.bounds.height { found.append(list) }
                if here === view { break }
                next = here.superview
            }
            return found
        }
    }
}

/// A drag that starts once the finger rested where it came down. One that moves before that is left to
/// the lists and drags around it, and none of them can take the finger afterwards.
struct HoldPan: UIGestureRecognizerRepresentable {
    /// How long the finger rests, and how far it may stray meanwhile.
    private static let rest: TimeInterval = 0.22
    private static let slack: CGFloat = 6
    /// A finger that comes down this near to the left edge of the screen goes back a page.
    private static let edge: CGFloat = 30

    /// What the points are measured in: the view's own space, or the window for a caller that asks UIKit
    /// where things are.
    enum Space { case local, window }

    var space = Space.local
    /// Asked as the finger comes down whether anything is there to hold.
    var allows: (CGPoint) -> Bool
    var began: (CGPoint) -> Void
    var moved: (CGPoint) -> Void
    var ended: () -> Void
    /// The system took the finger away.
    var cancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(converter: converter, space: space, allows: allows)
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = Self.rest
        hold.allowableMovement = Self.slack
        hold.delegate = context.coordinator
        return hold
    }

    func updateUIGestureRecognizer(_ hold: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.allows = allows
    }

    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        switch hold.state {
        case .began: began(point(of: hold, context))
        case .changed: moved(point(of: hold, context))
        case .ended: ended()
        case .cancelled, .failed: cancelled()
        default: break
        }
    }

    private func point(of hold: UILongPressGestureRecognizer, _ context: Context) -> CGPoint {
        space == .window ? hold.location(in: nil) : context.converter.localLocation
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let converter: CoordinateSpaceConverter
        private let space: Space
        var allows: (CGPoint) -> Bool

        init(converter: CoordinateSpaceConverter, space: Space, allows: @escaping (CGPoint) -> Bool) {
            (self.converter, self.space, self.allows) = (converter, space, allows)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // A second finger has no part in a drag that is under way.
            guard recognizer.numberOfTouches == 0 else { return false }
            let point = touch.location(in: nil)
            guard point.x >= HoldPan.edge else { return false }
            return allows(space == .window ? point : converter.convert(globalPoint: point))
        }
    }
}

/// Small taps of the phone that answer a finger.
@MainActor
enum Haptic {
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func thump() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

/// How a control answers a finger: it gives a little at the touch and springs back.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.92
    var dim: CGFloat = 0.75

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? dim : 1)
            .animation(
                configuration.isPressed ? .easeOut(duration: 0.1) : .spring(duration: 0.3, bounce: 0.35),
                value: configuration.isPressed)
    }
}

/// How a row answers a finger: it lights up, since a whole line that shrinks is restless. The light
/// starts with the touch and grows slowly enough that a finger that goes on to scroll shows none. On
/// a page it is the ground the row's menu lifts it on, so a held row goes up as it looks.
struct RowPressStyle: ButtonStyle {
    var gutter = Theme.gutter

    func makeBody(configuration: Configuration) -> some View { Face(gutter: gutter, configuration: configuration) }

    private struct Face: View {
        let gutter: CGFloat
        let configuration: Configuration

        @Environment(\.isPaneled) private var paneled
        @State private var lit = false
        @State private var since = Date.distantPast

        /// A finger that rests this long may be on its way to the menu.
        private static let hold: TimeInterval = 0.3

        var body: some View {
            configuration.label
                .background {
                    Group {
                        if paneled { Theme.ink.opacity(0.06) } else { RowGround(gutter: gutter).fill(Theme.slab) }
                    }
                    .opacity(lit ? 1 : 0)
                }
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed {
                        since = .now
                        withAnimation(.easeIn(duration: 0.12)) { lit = true }
                    } else {
                        // The system takes the touch away before the menu is there, and the row stays lit until then.
                        let held = !paneled && Date.now.timeIntervalSince(since) > Self.hold
                        withAnimation(.easeOut(duration: 0.35).delay(held ? 0.5 : 0)) { lit = false }
                    }
                }
        }
    }
}

/// The ground of a row on a page, under a finger and under its menu. It stands as far from the cover
/// at the side as it does above and below, with corners concentric to the cover's.
struct RowGround: Shape {
    /// The space the row keeps at its sides.
    var gutter = Theme.gutter

    private static let gap = (Theme.pitch - Theme.art) / 2
    static let radius = Radius.thumb + gap

    /// How far the ground stands from the sides of the row.
    var inset: CGFloat { gutter - Self.gap }

    func path(in rect: CGRect) -> Path {
        RoundedRectangle.smooth(Self.radius).path(in: rect.insetBy(dx: inset, dy: 0))
    }
}

private struct IsPaneledKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the view is in a `Panel`, whose rows reach from edge to edge.
    var isPaneled: Bool {
        get { self[IsPaneledKey.self] }
        set { self[IsPaneledKey.self] = newValue }
    }
}
