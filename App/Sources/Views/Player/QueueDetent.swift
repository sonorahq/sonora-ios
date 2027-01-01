import SwiftUI
import UIKit

/// A wall in the queue at what comes next. A scroll that gets there from either side stops with a small
/// give, and the next one goes through.
@MainActor
final class QueueDetent: NSObject {
    private enum Side { case above, below }

    /// How far into what played a pull goes before the phone tells that it left.
    private static let depth: CGFloat = 28
    /// A scroll that begins this near to the wall has it behind itself. A quick finger pulls again
    /// before the list has quite arrived.
    private static let near = Theme.pitch * 0.6
    /// The most the wall gives.
    static let give: CGFloat = 9

    /// The offset at which what comes next is at the top. Zero means that nothing has played.
    var place: CGFloat = 0
    /// Called when the wall stopped the list.
    var stopped: () -> Void = {}
    private weak var list: UIScrollView?
    private var sight: NSKeyValueObservation?
    /// The side the list comes from while the wall stands.
    private var wall: Side?
    /// When the list was where, and how fast it went before that, in points a second.
    private var (last, moment, pace) = (CGFloat(0), 0.0, CGFloat(0))
    /// Whether the list has yet to arrive at the wall, and whether it has yet to leave it.
    private var (arrives, leaves) = (false, false)
    private let knock = UIImpactFeedbackGenerator(style: .medium)
    private let touch = UIImpactFeedbackGenerator(style: .soft)

    fileprivate func watch(_ list: UIScrollView) {
        guard list !== self.list else { return }
        self.list?.panGestureRecognizer.removeTarget(self, action: #selector(pan))
        self.list = list
        list.panGestureRecognizer.addTarget(self, action: #selector(pan))
        sight = list.observe(\.contentOffset) { [weak self] list, _ in
            MainActor.assumeIsolated { self?.moved(list) }
        }
    }

    @objc private func pan(_ pan: UIPanGestureRecognizer) {
        guard let list else { return }
        let y = list.contentOffset.y
        switch pan.state {
        case .began:
            (last, moment, pace) = (y, CACurrentMediaTime(), 0)
            arrives = place > 0 && abs(y - place) > Self.near
            leaves = place > 0 && !arrives
            wall = arrives ? y > place ? .below : .above : nil
            knock.prepare()
            touch.prepare()
        case .changed:
            // A list let go of right beside the wall comes to it at once.
            let slow = abs(pan.velocity(in: nil).y) < 500
            list.decelerationRate = slow && abs(y - place) < Theme.pitch ? .fast : .normal
        case .ended, .cancelled:
            if wall != nil, !arrives { halt() }
        default: break
        }
    }

    /// Has to be called when the list came to rest.
    func stands() {
        (arrives, leaves) = (false, false)
        wall = nil
    }

    /// Holds the list at the wall, and lets the phone answer where it runs into it or leaves it.
    private func moved(_ list: UIScrollView) {
        let y = list.contentOffset.y
        if let wall, wall == .below ? y < place : y > place {
            if arrives { hit(on: list) }
            // Comes back here with the list at the wall.
            list.contentOffset.y = place
            return
        }
        let now = CACurrentMediaTime()
        if now > moment { pace = (y - last) / (now - moment) }
        (last, moment) = (y, now)
        if leaves, y < place - Self.depth {
            leaves = false
            touch.impactOccurred(intensity: 0.6)
        }
    }

    private func hit(on list: UIScrollView) {
        arrives = false
        knock.impactOccurred(intensity: 0.85)
        swing(list)
        if !list.isTracking { halt() }
    }

    /// Ends what is left of the throw, so that nothing goes on behind the wall.
    private func halt() {
        Task {
            guard let list, wall != nil, !list.isTracking else { return }
            list.setContentOffset(CGPoint(x: 0, y: place), animated: false)
            stands()
            stopped()
        }
    }

    /// Lets the rows swing on by a few points and back. This is only drawn. The list itself stands
    /// already, so a finger can pull it on at any moment.
    private func swing(_ list: UIScrollView) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let swing = CAKeyframeAnimation(keyPath: "bounds.origin.y")
        swing.values = [0, max(-Self.give, min(Self.give, pace * 0.006)), 0]
        swing.keyTimes = [0, 0.32, 1]
        swing.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        swing.duration = 0.24
        swing.isAdditive = true
        list.layer.add(swing, forKey: "give")
    }
}

/// Has a scroll that would end right beside the wall end at it.
struct DetentTarget: ScrollTargetBehavior {
    let place: CGFloat
    private static let pull = Theme.pitch * 0.4

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let away = abs(target.rect.minY - place)
        if place > 0, away > 0.5, away < Self.pull { target.rect.origin.y = place }
    }
}

/// Lies in the list and finds the scroll view around it.
struct DetentSight: UIViewRepresentable {
    let detent: QueueDetent

    func makeUIView(context: Context) -> Sight { Sight(detent) }

    func updateUIView(_ view: Sight, context: Context) {}

    final class Sight: UIView {
        private let detent: QueueDetent

        init(_ detent: QueueDetent) {
            self.detent = detent
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("made in code only") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var next = superview
            while window != nil, let here = next {
                if let list = here as? UIScrollView { return detent.watch(list) }
                next = here.superview
            }
        }
    }
}
