import QuartzCore
import UIKit

/// The numbers the bar and the player are drawn from. Each goes between two poses, all but `slide`,
/// `turn` and `lens` from 0 to 1.
struct StageNumbers {
    enum Name: Int, CaseIterable {
        /// 0 is the open bar, 1 the folded one with the current tab as a drop beside it.
        case fold
        /// 0 is the song in the bar, 1 the full player.
        case open
        /// 0 is the large cover, 1 the small one in the corner over the lyrics, the queue or the comments.
        case corner
        /// Whether a song is there.
        case song
        /// Whether the music plays on another device, which gives the bar a button for that.
        case away
        case lyrics, queue, comments
        /// Whether the controls have stepped aside for lyrics that are read ahead or for the keyboard.
        case aside
        /// How far the covers are pulled sideways, in points.
        case slide
        /// How far the song in the bar is, in points.
        case turn
        /// The place of the lens over the tabs, counted in tabs from the left.
        case lens
        /// How far that is lifted off the bar.
        case lift
        /// Whether the search is open, which has a button apart from the tabs and leaves them without a pill.
        case apart
    }

    private var values = [CGFloat](repeating: 0, count: Name.allCases.count)

    subscript(_ name: Name) -> CGFloat {
        get { values[name.rawValue] }
        set { values[name.rawValue] = newValue }
    }

    /// Whether nothing but the controls may stand otherwise than in `other`.
    func matches(_ other: StageNumbers) -> Bool {
        Name.allCases.allSatisfy { $0 == .aside || self[$0] == other[$0] }
    }
}

/// How a number gets to its goal.
enum StageCurve {
    case spring(stiffness: Double, damping: Double)
    /// An even start and end over so many seconds.
    case ease(Double)

    /// The desktop's spring for a direct change.
    static let direct = StageCurve.spring(stiffness: 360, damping: 38)
    /// The same without a bounce for a small change, which looks finished after 0.2 s.
    static let small = StageCurve.spring(stiffness: 900, damping: 60)
    /// Ends a way that a finger let go of slowly. It is as good as there after a quarter of a second,
    /// however far it has to go.
    static let finish = StageCurve.spring(stiffness: 560, damping: 45)
    /// The spring that takes the bar from one end to the other.
    /// It is there within 0.3 s and at rest before 0.4 s, in one movement.
    static let fold = StageCurve.spring(stiffness: 240, damping: 29.5)
    /// The lens over the tabs, which goes a little too far and swings back.
    static let lens = StageCurve.spring(stiffness: 420, damping: 29)

    /// The speed something may leave with and still not pass its goal, which is `off` away the other way.
    /// Everything comes to rest in one movement, however hard it was thrown.
    func held(_ speed: Double, from off: Double) -> Double {
        guard case .spring(let stiffness, _) = self else { return speed }
        let most = 0.9 * stiffness.squareRoot() * abs(off)
        return off < 0 ? min(most, speed) : max(-most, speed)
    }

    /// The same change without a throw for people who asked the phone for less motion.
    @MainActor var calm: StageCurve { UIAccessibility.isReduceMotionEnabled ? .ease(0.2) : self }
}

/// What draws the numbers.
@MainActor
protocol StageDrawer: AnyObject {
    /// Draws them as they are, at once.
    func place(_ numbers: StageNumbers)
    /// Plays them from `start` on, one after the other at `rate` a second.
    func play(_ numbers: [StageNumbers], from start: CFTimeInterval, rate: Double)
}

/// Moves the numbers of the stage. A finger sets them directly. A spring is worked out to its end
/// when it starts and handed to Core Animation whole, so it runs on without the main thread, and
/// the same sum tells where it is when a finger catches it.
@MainActor
final class StageMotion {
    weak var drawer: StageDrawer? { didSet { redraw() } }
    /// The pages under the bar, which step back as the player rises.
    weak var pages: PagesView?

    private struct Run {
        let goal: Double
        /// Where it set out, counted from the goal, and how fast.
        let off: Double
        let speed: Double
        let began: CFTimeInterval
        let curve: StageCurve
        var length = 0.0
        let arrived: (() -> Void)?

        func offset(at time: Double) -> Double {
            let t = max(0, time * FrameMeter.pace)
            switch curve {
            case .ease(let whole):
                let share = min(1, t / whole)
                return off * (1 - share * share * (3 - 2 * share))
            case .spring(let stiffness, let damping):
                let pace = stiffness.squareRoot()
                let drag = damping / (2 * pace)
                guard drag < 0.999 else { return exp(-pace * t) * (off + (speed + pace * off) * t) }
                let turn = pace * (1 - drag * drag).squareRoot()
                return exp(-drag * pace * t) * (off * cos(turn * t) + (speed + drag * pace * off) / turn * sin(turn * t))
            }
        }

        /// When it is as good as there. `least` is a distance nobody sees.
        func end(within least: Double) -> Double {
            if case .ease(let whole) = curve { return whole / FrameMeter.pace }
            var last = 0
            for tick in 0..<240 where abs(offset(at: Double(tick) / 120 / FrameMeter.pace)) > least { last = tick }
            return Double(last + 1) / 120 / FrameMeter.pace
        }
    }

    private static let rate = 120.0

    /// Told when the bar sets off for its folded or for its open pose.
    var folds: (Bool) -> Void = { _ in }
    private var folded = false { didSet { if folded != oldValue { folds(folded) } } }

    /// Where every number is, or where it goes.
    private var goals = StageNumbers()
    private var runs: [StageNumbers.Name: Run] = [:]
    private var alarm: Timer?

    func goal(_ name: StageNumbers.Name) -> CGFloat { goals[name] }
    func runs(_ name: StageNumbers.Name) -> Bool { runs[name] != nil }

    /// How fast a number moves at this moment, in its own unit a second.
    func speed(_ name: StageNumbers.Name) -> CGFloat { pace(name, at: CACurrentMediaTime()) }

    /// Where a number is drawn at this moment.
    func now(_ name: StageNumbers.Name) -> CGFloat { value(name, at: CACurrentMediaTime()) }

    private func value(_ name: StageNumbers.Name, at time: CFTimeInterval) -> CGFloat {
        guard let run = runs[name], time - run.began < run.length else { return goals[name] }
        return run.goal + run.offset(at: time - run.began)
    }

    private func pace(_ name: StageNumbers.Name, at time: CFTimeInterval) -> Double {
        (value(name, at: time + 0.002) - value(name, at: time)) / 0.002 / FrameMeter.pace
    }

    /// Puts a number somewhere at once and ends the spring that moved it, which then never arrives.
    func set(_ name: StageNumbers.Name, to value: CGFloat) {
        runs[name] = nil
        goals[name] = value
        redraw()
    }

    /// Sends numbers to their goals from wherever they are drawn. `speed` is how fast they leave, in
    /// their own unit a second, and without one they keep the speed they have. `ahead` has the layers set
    /// out before any view answers the change, which may take the main thread a while. It costs a frame of
    /// its own, so what comes while a list is scrolled leaves it out.
    func spring(
        _ wanted: [(name: StageNumbers.Name, goal: CGFloat)], _ curve: StageCurve, speed: CGFloat? = nil,
        ahead: Bool = true, arrived: (() -> Void)? = nil
    ) {
        let now = CACurrentMediaTime()
        for (index, (name, goal)) in wanted.enumerated() {
            let off = value(name, at: now) - goal
            var run = Run(
                goal: goal, off: off, speed: curve.held(speed ?? pace(name, at: now), from: off), began: now,
                curve: curve, arrived: index == 0 ? arrived : nil)
            run.length = run.end(within: name == .slide || name == .turn ? 0.3 : 0.0005)
            runs[name] = run
            goals[name] = goal
        }
        redraw()
        if ahead { CATransaction.flush() }
    }

    /// Draws everything again, for a stage whose size or contents changed.
    func redraw() {
        alarm?.invalidate()
        alarm = nil
        folded = goals[.fold] > 0.5
        guard let last = runs.values.map({ $0.began + $0.length }).max() else {
            drawer?.place(goals)
            return
        }
        let now = CACurrentMediaTime()
        let count = max(2, Int(((last - now) * Self.rate).rounded(.up)) + 1)
        let frames = (0..<count).map { tick in
            var numbers = goals
            let time = now + Double(tick) / Self.rate
            for name in runs.keys { numbers[name] = value(name, at: time) }
            return numbers
        }
        drawer?.play(frames, from: now, rate: Self.rate)
        wake()
    }

    /// Waits for the next number to arrive.
    private func wake() {
        alarm?.invalidate()
        guard let next = runs.values.map({ $0.began + $0.length }).min() else { return }
        let timer = Timer(timeInterval: max(0.001, next - CACurrentMediaTime()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.arrive() }
        }
        RunLoop.main.add(timer, forMode: .common)
        alarm = timer
    }

    private func arrive() {
        let now = CACurrentMediaTime()
        let done = runs.filter { now - $0.value.began >= $0.value.length }
        for name in done.keys { runs[name] = nil }
        if runs.isEmpty { drawer?.place(goals) } else { wake() }
        for run in done.values { run.arrived?() }
    }
}
