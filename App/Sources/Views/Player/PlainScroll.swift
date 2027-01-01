import SwiftUI
import UIKit

/// Whether lyrics without times still scroll along with their song. A finger that scrolls them
/// stops that until the lyrics are opened again.
@MainActor
final class PlainPace {
    fileprivate(set) var follows = false
    fileprivate weak var mover: PlainScroll.Mover?

    /// Puts the text where the song is before it comes on screen.
    func place() { mover?.place() }
}

/// Lies in the text of a scroll view and scrolls it over the length of the song.
struct PlainScroll: UIViewRepresentable {
    let pace: PlainPace
    /// Whether the listener wants the text to scroll by itself, and whether it is on screen to do so.
    let wanted: Bool
    let runs: Bool

    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var still

    func makeUIView(context: Context) -> Mover { Mover(pace) }

    func updateUIView(_ mover: Mover, context: Context) {
        mover.player = player
        mover.still = still
        mover.wanted = wanted
        mover.runs = wanted && runs
    }

    static func dismantleUIView(_ mover: Mover, coordinator: ()) { mover.runs = false }

    final class Mover: UIView {
        fileprivate weak var player: Player?
        fileprivate var still = false
        fileprivate var wanted = false
        fileprivate var runs = false {
            didSet {
                guard runs != oldValue else { return }
                pace.follows = runs && !UIAccessibility.isVoiceOverRunning
                link?.invalidate()
                link = nil
                if pace.follows { start() }
            }
        }
        private let pace: PlainPace
        private var link: CADisplayLink?
        /// Where the text belonged in the last frame, and whether it went on with the song then.
        private var last: (goal: CGFloat, flows: Bool)?
        /// Whether the text is after a finger on the seek bar, which it follows however far that goes.
        private var chases = false {
            didSet { if chases != oldValue { link?.preferredFrameRateRange = chases ? Self.quick : Self.calm } }
        }

        private static let calm = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 60)
        private static let quick = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

        /// How long before the end of the song the end of its text is in view.
        private static let tail: TimeInterval = 10

        fileprivate init(_ pace: PlainPace) {
            self.pace = pace
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            pace.mover = self
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("made in code only") }

        private func start() {
            let link = CADisplayLink(target: Ticker { [weak self] in self?.step($0) }, selector: #selector(Ticker.tick))
            link.preferredFrameRateRange = chases ? Self.quick : Self.calm
            link.add(to: .main, forMode: .common)
            self.link = link
            last = nil
        }

        private func stop() {
            pace.follows = false
            link?.invalidate()
            link = nil
        }

        private func step(_ time: CFTimeInterval) {
            guard let list = enclosingScroll else { return }
            if list.isTracking || list.isDragging { return stop() }
            guard let player, let goal = goal(in: list) else { return }
            // The text goes along with the song. What it was off by before, or is after a seek, a pause
            // or a move of a finger on the seek bar, is made up for on the way.
            let before = last ?? (goal, flows)
            let leapt = player.scrubbed != nil || abs(goal - before.goal) > 1 || flows != before.flows
            let gap = (leapt ? goal : before.goal) - list.bounds.minY
            last = (goal, flows)
            if player.scrubbed != nil { chases = true } else if abs(gap) <= 1 { chases = false }
            // A seek nearby glides there. A far one is put there.
            let glides = !still && abs(gap) >= 0.02 && (chases || abs(gap) <= list.bounds.height)
            scroll(list, to: goal - (glides ? gap * exp(-time * (chases ? 10 : 6)) : 0))
        }

        /// Whether the text moves with the song, which neither a pause nor a finger on the seek bar holds.
        private var flows: Bool { player.map { $0.isPlaying && $0.scrubbed == nil } ?? false }

        /// Scrolls to exactly `place`. The scroll view's own offset takes only whole pixels, which the
        /// slow way through a song would cross in jerks.
        private func scroll(_ list: UIScrollView, to place: CGFloat) {
            if list.bounds.minY != place { list.bounds.origin.y = place }
        }

        fileprivate func place() {
            guard wanted, !UIAccessibility.isVoiceOverRunning, let list = enclosingScroll, let goal = goal(in: list) else { return }
            scroll(list, to: goal)
        }

        /// How far the text is scrolled at this point of the song.
        private func goal(in list: UIScrollView) -> CGFloat? {
            let inset = list.adjustedContentInset
            let reach = list.contentSize.height + inset.top + inset.bottom - list.bounds.height
            guard let player, reach > 0, player.duration > 0 else { return nil }
            let span = player.duration - Self.tail
            let along = span > 0 ? min(1, max(0, player.place(at: .now) / span)) : 1
            let goal = reach * along - inset.top
            // A text that stands still is sharp only on whole pixels.
            return flows ? goal : (goal * traitCollection.displayScale).rounded() / traitCollection.displayScale
        }

        private var enclosingScroll: UIScrollView? {
            var next = superview
            while let here = next {
                if let list = here as? UIScrollView { return list }
                next = here.superview
            }
            return nil
        }
    }

    /// Stands between the view and its display link, which would keep the view alive.
    private final class Ticker: NSObject {
        let run: (CFTimeInterval) -> Void

        init(run: @escaping (CFTimeInterval) -> Void) { self.run = run }

        @objc func tick(_ link: CADisplayLink) { run(link.targetTimestamp - link.timestamp) }
    }
}
