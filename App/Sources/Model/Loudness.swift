import AVFAudio
import MediaPlayer
import UIKit

/// The phone's volume in percent, which other devices of the listener show and set. `tell` hears of every change,
/// whoever made it, and of the volume there is at first.
///
/// The system tells of a change only while the app has the audio output, so `look` asks again when the app comes back.
@MainActor
final class Loudness {
    private let tell: (UInt8) -> Void
    private var told: UInt8?
    /// The volume asked for last, until it is set.
    private var wanted: UInt8?
    private var turning: Task<Void, Never>?

    /// How long one look at `wanted` waits for the next. The system's slider also takes that long to find the volume.
    private static let pause = Duration.milliseconds(100)
    /// How many looks without news end the use of the slider.
    private static let looks = 10

    init(tell: @escaping (UInt8) -> Void) {
        self.tell = tell
        Task.detached { [weak self] in
            for await volume in Self.changes() { await self?.take(volume) }
        }
    }

    /// The volume now and after every change. The audio session can hold up whoever asks it, so this is not for the
    /// main thread.
    private nonisolated static func changes() -> AsyncStream<Float> {
        AsyncStream { feed in
            let watch = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { session, _ in
                feed.yield(session.outputVolume)
            }
            feed.onTermination = { _ in watch.invalidate() }
        }
    }

    /// Reads the volume anew.
    func look() {
        Task.detached { [weak self] in
            let volume = AVAudioSession.sharedInstance().outputVolume
            await self?.take(volume)
        }
    }

    private func take(_ volume: Float) {
        let percent = UInt8((min(1, max(0, volume)) * 100).rounded())
        guard percent != told else { return }
        told = percent
        tell(percent)
    }

    /// Turns the phone's volume to `percent`. An app can only do that through the system's own slider, which has to be
    /// in the window. It leaves again soon, since the system shows no volume of its own beside it.
    func set(_ percent: UInt8) {
        wanted = percent
        guard turning == nil else { return }
        turning = Task {
            defer { (turning, wanted) = (nil, nil) }
            guard let window = Self.window else { return }
            let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 200, height: 40))
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            window.addSubview(view)
            defer { view.removeFromSuperview() }
            try? await Task.sleep(for: Self.pause)
            guard let slider = view.subviews.lazy.compactMap({ $0 as? UISlider }).first else {
                return NSLog("the system has no volume slider")
            }
            var idle = 0
            while wanted != nil || idle < Self.looks {
                if let next = wanted {
                    (wanted, idle) = (nil, 0)
                    slider.value = Float(next) / 100
                    slider.sendActions(for: .touchUpInside)
                    take(slider.value)
                } else {
                    idle += 1
                }
                try? await Task.sleep(for: Self.pause)
            }
        }
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
    }
}
