import SwiftUI
import UIKit

/// A clear layer over a control that hears a drag from anywhere on it. Until the drag starts the
/// finger still belongs to the page, so it can scroll, swipe back or pull the sheet down.
struct DragField: UIViewRepresentable {
    enum Start {
        /// Once the finger sets off along this axis.
        case upright, sideways
        /// Once the finger sets off, whichever way it goes. The drag then counts from where the finger
        /// came down, so that nothing a quick one passed is left out.
        case free
    }

    let start: Start
    /// Hears where the finger came down, and how large the layer is.
    let began: (CGPoint, CGSize) -> Void
    /// Hears how far the finger is from where the drag started.
    let moved: (CGSize) -> Void
    /// Comes for a drag the system broke off as well.
    let ended: () -> Void
    /// Whether there is something to take hold of where a finger came down on a layer of this size.
    /// Where there is not, the finger stays the page's.
    var holds: ((CGPoint, CGSize) -> Bool)?

    func makeUIView(context: Context) -> Field { Field(start) }

    func updateUIView(_ field: Field, context: Context) { field.drag = self }

    final class Field: UIView, UIGestureRecognizerDelegate {
        fileprivate var drag: DragField?
        private let start: Start
        private var origin = CGPoint.zero
        /// Where the finger came down, on the layer and on the list.
        private var down = (here: CGPoint.zero, list: CGPoint.zero)

        init(_ start: Start) {
            self.start = start
            super.init(frame: .zero)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(turn))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("made in code only") }

        private var list: UIScrollView? {
            var next = superview
            while let here = next {
                if let list = here as? UIScrollView { return list }
                next = here.superview
            }
            return nil
        }

        @objc private func turn(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                if case .free = start {
                    origin = down.list
                    drag?.began(down.here, bounds.size)
                    return report(recognizer)
                }
                // The way a finger goes before a drag counts would show as a jump.
                origin = recognizer.location(in: list)
                let gone = recognizer.translation(in: self)
                let place = recognizer.location(in: self)
                drag?.began(CGPoint(x: place.x - gone.x, y: place.y - gone.y), bounds.size)
            case .changed: report(recognizer)
            case .ended, .cancelled, .failed: drag?.ended()
            default: break
            }
        }

        private func report(_ recognizer: UIPanGestureRecognizer) {
            let place = recognizer.location(in: list)
            drag?.moved(CGSize(width: place.x - origin.x, height: place.y - origin.y))
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            down = (touch.location(in: self), touch.location(in: list))
            return drag?.holds?(down.here, bounds.size) ?? true
        }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            if case .free = start { return true }
            let speed = pan.velocity(in: nil)
            let upright = abs(speed.y) > abs(speed.x)
            if case .upright = start { return upright }
            return !upright
        }

        /// The page and the sheet keep still until this drag has decided whether it is its own.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }

        /// The swipe back from the edge of the screen goes first.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer
        ) -> Bool {
            other is UIScreenEdgePanGestureRecognizer
        }
    }
}
