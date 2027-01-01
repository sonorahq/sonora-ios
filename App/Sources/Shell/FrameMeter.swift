import Foundation
import QuartzCore
import UIKit

/// Tells how smooth an animation was. A build made with `--meter` logs one line for each, every
/// other build does nothing here.
///
/// `late` is the time frames came after they were due, as a share of the animation in milliseconds
/// a second. Apple calls under 5 good and over 10 bad. `busy` is what the main thread worked in
/// the average and in the worst turn, and a screen at 120 Hz gives it 8.3 ms. Late frames with a
/// free main thread point at the drawing itself, such as blurs, masks and shadows.
@MainActor
enum FrameMeter {
    #if METER
        /// How fast the stage's springs run. `PACE=0.1` in the environment shows them ten times slower.
        nonisolated static let pace = ProcessInfo.processInfo.environment["PACE"].flatMap(Double.init) ?? 1
    #else
        nonisolated static let pace = 1.0
    #endif

    /// Watches the frames for `length` seconds from now under the given name.
    static func watch(_ name: String, for length: Double = 0.8) {
        #if METER
            watcher?.finish()
            watcher = Watcher(name, length: length)
        #endif
    }

    #if METER
        private static var watcher: Watcher?

        private final class Watcher: NSObject {
            private let name: String
            private let length: Double
            private var link: CADisplayLink?
            private var observer: CFRunLoopObserver?
            private let began = CACurrentMediaTime()
            private var due: Double?
            private var frames = 0
            private var late = 0.0
            private var gap = 0.0
            private var woke = CACurrentMediaTime()
            private var turns: [Double] = []

            init(_ name: String, length: Double) {
                self.name = name
                self.length = length
                super.init()
                let link = CADisplayLink(target: self, selector: #selector(frame))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                self.link = link
                // Last of all the observers, so that SwiftUI's and Core Animation's own work counts.
                let stages = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue
                let observer = CFRunLoopObserverCreateWithHandler(nil, stages, true, .max) { [weak self] _, stage in
                    MainActor.assumeIsolated { self?.turn(stage) }
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
                self.observer = observer
            }

            private func turn(_ stage: CFRunLoopActivity) {
                let now = CACurrentMediaTime()
                if stage == .afterWaiting { woke = now } else { turns.append(now - woke) }
            }

            @objc private func frame(_ link: CADisplayLink) {
                if let due {
                    let behind = link.timestamp - due
                    if behind > 0.001 { late += behind }
                    gap = max(gap, behind)
                }
                frames += 1
                due = link.targetTimestamp
                if link.timestamp - began > length { finish() }
            }

            func finish() {
                guard let link else { return }
                link.invalidate()
                self.link = nil
                if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
                let time = max(0.001, CACurrentMediaTime() - began)
                // Turns too short to have drawn anything would only flatter the average.
                let worked = turns.filter { $0 > 0.0002 }
                let busy = worked.reduce(0, +) / Double(max(1, worked.count))
                NSLog(
                    "[frames] %@: %.0f fps, late %.0f ms/s, worst %.1f ms, busy %.1f ms, at most %.1f ms", name,
                    Double(frames) / time, late / time * 1000, gap * 1000, busy * 1000, (worked.max() ?? 0) * 1000)
            }
        }
    #endif
}
