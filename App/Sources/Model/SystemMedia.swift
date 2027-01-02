import AVFAudio
import MediaPlayer
import UIKit

/// The parts of iOS a music player answers to: the audio session, the lock screen and Control
/// Center, and the buttons of headphones and CarPlay.
@MainActor
final class SystemMedia {
    /// Whether the audio output is ours, as far as the system said.
    private var active = false
    /// Whether an interruption stopped music that should go on after it.
    private var interrupted = false
    private var release: Task<Void, Never>?
    /// Taking and releasing the output can block for a good part of a second, so both happen here,
    /// one after the other.
    private static let session = DispatchQueue(label: "org.sonorahq.sonora.session", qos: .userInitiated)
    /// Whether the app is out of sight, which is when the output may hold more sound at a time.
    private var resting = false
    /// How many frames the output asks for at once while the app is in sight, as the core has it, and while it is not.
    private static let frames: (seen: Double, resting: Double) = (2048, 4096)
    private var artwork: (url: String, image: UIImage)?
    private var artworkTask: Task<Void, Never>?
    /// The animated artwork the lock screen was given for the cover it is named by. It is kept so
    /// that the system hands out the same instance for as long as the cover does not change, and
    /// let go the moment another song or none is on.
    private var animated: (id: String, value: AnyObject)?
    /// The key of the song on the lock screen, so that a picture which arrives for an older song is
    /// not put on the newer one.
    private var showing: String?

    /// Hooks the system's transport buttons and interruptions up to `player`.
    func attach(_ player: Player) {
        Self.prepare()

        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak player] _ in Self.ask(player) { $0.resume() } }
        commands.pauseCommand.addTarget { [weak player] _ in Self.ask(player) { $0.pause() } }
        commands.togglePlayPauseCommand.addTarget { [weak player] _ in Self.ask(player) { $0.toggle() } }
        commands.nextTrackCommand.addTarget { [weak player] _ in Self.ask(player) { $0.next() } }
        commands.previousTrackCommand.addTarget { [weak player] _ in Self.ask(player) { $0.previous() } }
        commands.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            return Self.ask(player) { $0.seek(to: position) }
        }

        // CarPlay, Siri and some accessories show these. The lock screen has no place for them.
        commands.changeShuffleModeCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let on = event.shuffleType != .off
            return Self.ask(player) { $0.setShuffle(on) }
        }
        commands.changeRepeatModeCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let mode: Repeat = switch event.repeatType {
            case .one: .one
            case .all: .all
            default: .off
            }
            return Self.ask(player) { $0.setRepeat(mode) }
        }
        commands.likeCommand.localizedTitle = Words.menuAddToLibrary
        commands.likeCommand.addTarget { [weak player] event in
            // The system says when it takes the like back rather than gives it.
            let wanted = (event as? MPFeedbackCommandEvent)?.isNegative != true
            return Self.ask(player) { player in
                guard let track = player.track, let heart = player.heart?(track) else { return }
                if heart.on != wanted { heart.toggle() }
            }
        }

        listen(to: AVAudioSession.interruptionNotification) { [weak self, weak player] info in
            guard let self, let player else { return }
            let kind = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            switch kind {
            case .began:
                interrupted = player.soundsHere
                active = false
                if player.away == nil { player.standAside() }
            case .ended:
                // A call that ended asks for the music back, an alarm the listener dismissed does
                // not. Music that was paused before the call stays paused.
                if interrupted, player.away == nil, options?.contains(.shouldResume) == true { player.resume() }
                interrupted = false
            default: break
            }
        }
        // Headphones that were unplugged or walked away with must not leave the music on the speaker.
        listen(to: AVAudioSession.routeChangeNotification) { [weak player] info in
            let reason = (info[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            if reason == .oldDeviceUnavailable, let player, player.away == nil { player.standAside() }
        }
        // The system's audio server went down and came back without our session. The core opens its
        // output again by itself.
        listen(to: AVAudioSession.mediaServicesWereResetNotification) { [weak self, weak player] _ in
            guard let self else { return }
            active = false
            Self.prepare()
            if player?.soundsHere == true { activate() }
        }
    }

    private func listen(
        to name: Notification.Name, _ act: @escaping @MainActor (_ info: [AnyHashable: Any]) -> Void
    ) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { act(info) }
        }
    }

    /// A music player's session keeps playing with the screen locked and past the silent switch.
    private static func prepare() {
        session.async {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            } catch {
                NSLog("cannot set the audio category: %@", String(describing: error))
            }
        }
    }

    /// Has the phone wake half as often for the next piece of sound while nobody looks at the app. In sight the larger
    /// pieces would make the clock of the lyrics tremble.
    func rest(_ on: Bool) {
        guard resting != on else { return }
        resting = on
        fitPieces()
    }

    /// Asks the system for pieces of the wanted size. The core asks for its own whenever it opens an output, so this is
    /// said again for every song.
    private func fitPieces() {
        let frames = resting ? Self.frames.resting : Self.frames.seen
        Self.session.async {
            let session = AVAudioSession.sharedInstance()
            guard session.sampleRate > 0 else { return }
            let length = frames / session.sampleRate
            guard abs(session.preferredIOBufferDuration - length) > 0.001 else { return }
            do { try session.setPreferredIOBufferDuration(length) } catch {
                NSLog("cannot set how much sound the output takes at once: %@", String(describing: error))
            }
        }
    }

    /// Takes the audio output for Sonora, which silences whatever other app played.
    private func activate() {
        release?.cancel()
        guard !active else { return }
        active = true
        Self.session.async { [weak self] in
            do {
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                NSLog("cannot activate the audio session: %@", String(describing: error))
                Task { @MainActor in self?.active = false }
            }
        }
    }

    /// Gives the output back once the queue is over, so an app the music silenced can go on. It
    /// waits for the last of the sound to leave the speaker.
    private func releaseSoon() {
        release?.cancel()
        guard active else { return }
        release = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            active = false
            Self.session.async {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    /// Shows the playing song on the lock screen and in Control Center, and takes the output as soon
    /// as the core sets out to play, whoever asked for it. What plays on another device is none of the
    /// system's business here.
    func update(_ player: Player, artworkChanged: Bool) {
        if player.soundsHere { activate() }
        // Music that went to another device during a call does not come back when the call ends.
        if player.away != nil { interrupted = false }
        guard let track = player.track, player.away == nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            artworkTask?.cancel()
            animated = nil
            showing = nil
            updateButtons(player)
            releaseSoon()
            return
        }
        showing = track.key
        let cover = player.large(track)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artists,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
            MPNowPlayingInfoPropertyPlaybackRate: Self.rate(player),
        ]
        if let artwork, artwork.url == cover {
            info[MPMediaItemPropertyArtwork] = Self.item(artwork.image)
            if let moving = animatedArtwork(track: track, original: player.movingOriginal(track), still: artwork.image) {
                info[moving.key] = moving.value
            }
        } else {
            animated = nil
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = player.playback.hasNext
        commands.previousTrackCommand.isEnabled = true
        updateButtons(player)

        if resting { fitPieces() }
        if artworkChanged || artwork?.url != cover {
            loadArtwork(cover, track: track, of: player)
        }
    }

    /// Has the player do what a button of the system asks for, unless another device is the chosen one. The
    /// buttons are about this phone alone.
    private nonisolated static func ask(
        _ player: Player?, _ act: @escaping @MainActor @Sendable (Player) -> Void
    ) -> MPRemoteCommandHandlerStatus {
        now { if let player, player.away == nil { act(player) } }
        return .success
    }

    /// Carries out a button before the system is told that it was, so the lock screen has the new state
    /// by then. The system calls on the main thread, though nothing says that it always will.
    private nonisolated static func now(_ act: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(act) } else { Task { @MainActor in act() } }
    }

    /// How fast the lock screen's clock runs. Its button shows pause whenever that is not zero, so a
    /// song that loads creeps on too slowly to be seen.
    private static func rate(_ player: Player) -> Double {
        player.isPlaying ? 1 : player.wantsPlay ? 0.0001 : 0
    }

    /// Shows whether the song is liked and how the queue is played on the system's own buttons.
    func updateButtons(_ player: Player) {
        let commands = MPRemoteCommandCenter.shared()
        let heart = player.away == nil ? player.track.flatMap { player.heart?($0) } : nil
        commands.likeCommand.isEnabled = heart != nil
        commands.likeCommand.isActive = heart?.on == true
        commands.changeShuffleModeCommand.currentShuffleType = player.playback.shuffle ? .items : .off
        commands.changeRepeatModeCommand.currentRepeatType = switch player.playback.repeat {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }

    func updatePosition(_ player: Player) {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.position
        info[MPMediaItemPropertyPlaybackDuration] = player.duration
        info[MPNowPlayingInfoPropertyPlaybackRate] = Self.rate(player)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(_ cover: String?, track: Track, of player: Player) {
        artworkTask?.cancel()
        guard let cover else {
            artwork = nil
            animated = nil
            return
        }
        let key = track.key
        artworkTask = Task {
            guard let image = await ImageStore.shared.image(for: cover), !Task.isCancelled else { return }
            artwork = (cover, image)
            // A picture for a song that has gone by is kept but not shown.
            guard showing == key, var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
            info[MPMediaItemPropertyArtwork] = Self.item(image)
            if let moving = animatedArtwork(track: track, original: player.movingOriginal(track), still: image) {
                info[moving.key] = moving.value
            }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    /// The animated artwork for the lock screen, where the system shows one and the song is a
    /// Subsonic one whose cover has an original behind its sized copy. It is made in the shape of
    /// whichever key the system supports and comes back with that key. The system asks the artwork
    /// for its preview and its movie only where it displays them, so nothing is fetched here. A
    /// song whose cover has not changed gets the very instance it was given before.
    private func animatedArtwork(track: Track, original: String?, still: UIImage) -> (key: String, value: AnyObject)? {
        guard #available(iOS 26.0, *), CoverMotion.isSubsonic(track.provider), let original else {
            animated = nil
            return nil
        }
        // Each iOS takes the shapes it names, and only artwork of a key's own shape. The 1×1 key
        // takes a square; the 3×4 key takes a picture three units wide for every four high.
        let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        let key: String
        let shape: CoverVideo.Shape
        if keys.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork) {
            key = MPNowPlayingInfoProperty1x1AnimatedArtwork
            shape = .square
        } else if keys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
            key = MPNowPlayingInfoProperty3x4AnimatedArtwork
            shape = .tall
        } else {
            animated = nil
            return nil
        }
        // The name is the cover's address without whatever signs the listener in, so a new token
        // does not read as a new cover. The shape is part of it, since each key takes its own.
        let id = coverKey(address: original) + shape.suffix
        if let animated, animated.id == id { return (key, animated.value) }
        let preview = CoverMotion.fitted(still, ratio: shape.ratio)
        let artwork = MPMediaItemAnimatedArtwork(
            artworkID: id,
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in
                await CoverVideo.shared.file(for: original, shape: shape)
            }
        )
        animated = (id, artwork)
        return (key, artwork)
    }

    /// The system asks for the picture on a queue of its own, so nothing here belongs to an actor.
    private nonisolated static func item(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
