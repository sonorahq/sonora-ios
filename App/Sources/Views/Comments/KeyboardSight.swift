import SwiftUI
import UIKit

/// Tells how far the keyboard reaches over the foot of the view it lies behind, also while a finger pulls it down.
/// It is for places whose hosts leave the keyboard out of their safe area.
struct KeyboardSight: UIViewRepresentable {
    let told: (CGFloat) -> Void

    /// The system's own curve for the keyboard.
    private static let curve = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)

    func makeUIView(context: Context) -> Sight { Sight() }

    func updateUIView(_ sight: Sight, context: Context) {
        sight.told = { covered, moves in
            if moves { withAnimation(Self.curve) { told(covered) } } else { told(covered) }
        }
    }

    final class Sight: UIView {
        /// Hears how much is covered and whether the keyboard goes there by itself.
        fileprivate var told: (CGFloat, Bool) -> Void = { _, _ in }
        private let mark = UIView()
        private var covered: CGFloat = 0

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            keyboardLayoutGuide.usesBottomSafeArea = false
            // A finger that pulls a list takes the keyboard along as soon as it is over the field on top of it.
            keyboardLayoutGuide.keyboardDismissPadding = 56
            mark.translatesAutoresizingMaskIntoConstraints = false
            addSubview(mark)
            NSLayoutConstraint.activate([
                mark.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
                mark.leadingAnchor.constraint(equalTo: leadingAnchor),
                mark.widthAnchor.constraint(equalToConstant: 1),
                mark.heightAnchor.constraint(equalToConstant: 1),
            ])
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            let next = max(0, bounds.maxY - mark.frame.minY)
            guard abs(next - covered) > 0.5 else { return }
            covered = next
            told(next, UIView.inheritedAnimationDuration > 0)
        }
    }
}
