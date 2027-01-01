import AVFAudio

/// Lends the app's audio output to Apple's players, the web view's and the system's. Both sound from
/// a process of their own while the app stays awake beside them.
///
/// The core calls it from its own threads, one call at a time.
final class LentOutput: Sendable {
    static let shared = LentOutput()

    private let silence = Silence()

    func lend(_ needed: AppleOutput) {
        switch needed {
        case .sounding:
            Output.share(true)
            silence.start()
        case .paused:
            silence.stop()
        case .released:
            silence.stop()
            Output.share(false)
        }
    }
}

/// Whose the audio output is. Apple's players have sessions of their own, which would interrupt
/// Sonora's, so Sonora's mixes with them while one of them has the output.
private enum Output {
    /// How long the system gets to announce the change. The engine of another provider that opens
    /// before it did takes the announcement for a lost output and stops.
    private static let patience = DispatchTimeInterval.milliseconds(250)

    static func share(_ on: Bool) {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = on ? .mixWithOthers : []
        guard session.categoryOptions != options else { return }
        let settled = DispatchSemaphore(value: 0)
        let observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { _ in settled.signal() }
        do {
            try session.setCategory(.playback, mode: .default, options: options)
            _ = settled.wait(timeout: .now() + patience)
        } catch {
            NSLog("cannot share the audio session: %@", String(describing: error))
        }
        NotificationCenter.default.removeObserver(observer)
    }
}

/// A loop of silence the app itself plays while one of Apple's players sounds. iOS suspends an app in
/// the background that plays nothing, and what another process plays does not count for the app that
/// has to queue the next song.
private final class Silence: @unchecked Sendable {
    /// The core calls from its own threads and the system from another.
    private let lock = NSLock()
    private var player: AVAudioPlayer?
    private var wanted = false

    init() {
        player = Self.loop()
        // A player made before the system's audio server went down stays silent for good.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.renew() }
    }

    func start() {
        lock.withLock {
            wanted = true
            play()
        }
    }

    func stop() {
        lock.withLock {
            wanted = false
            player?.pause()
        }
    }

    private func renew() {
        lock.withLock {
            player = Self.loop()
            if wanted { play() }
        }
    }

    /// Starts the loop with the lock held.
    private func play() {
        guard let player, !player.isPlaying else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
    }

    private static func loop() -> AVAudioPlayer? {
        let player = try? AVAudioPlayer(data: second)
        player?.numberOfLoops = -1
        return player
    }

    /// One second of 8 kHz mono silence as a WAV file.
    private static var second: Data {
        let rate: UInt32 = 8000
        let bytes = rate * 2
        var data = Data("RIFF".utf8)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        put(36 + bytes)
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16))
        put(UInt16(1))
        put(UInt16(1))
        put(rate)
        put(bytes)
        put(UInt16(2))
        put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(bytes)
        data.append(Data(count: Int(bytes)))
        return data
    }
}
