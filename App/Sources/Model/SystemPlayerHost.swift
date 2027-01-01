import MediaPlayer
import StoreKit
import UIKit

/// Plays Apple Music with the player iOS keeps for apps, on the phone's own Apple account. The core
/// says what it plays and works out what it did. This only passes the calls on and reports what the
/// player is at.
///
/// It is the player of the MediaPlayer framework rather than MusicKit's, whose songs come from
/// requests that need a developer token. A copy of Sonora somebody signed themselves has none.
///
/// The core calls it from its own threads, one call at a time.
final class SystemPlayerHost: SystemPlayer, @unchecked Sendable {
    private let deck: SystemDeck

    init(core: Sonora) {
        deck = SystemDeck(core: core)
    }

    func ask() { onDeck { $0.ask() } }
    func start(song: SystemSong, at: Double) { onDeck { $0.start(song, at: at) } }
    func line(song: SystemSong?) { onDeck { $0.line(song) } }
    func advance() { onDeck { $0.advance() } }
    func play() { onDeck { $0.play() } }
    func pause() { onDeck { $0.pause() } }
    func seek(at: Double) { onDeck { $0.seek(at) } }
    func stop() { onDeck { $0.stop() } }
    func output(needed: AppleOutput) { LentOutput.shared.lend(needed) }

    /// Says whether another device has the music, during which the system must not offer the song this one paused.
    func stands(aside: Bool) { onDeck { $0.stands(aside: aside) } }

    private func onDeck(_ act: @escaping @Sendable (SystemDeck) -> Void) {
        deck.queue.async { [deck] in act(deck) }
    }
}

/// The player itself. It answers from another process and holds up whoever asks, so everything here
/// happens on a queue of its own. On the main thread the lyrics would stop on their way to a tapped line.
private final class SystemDeck: @unchecked Sendable {
    /// How long the player is looked at after it was told something, whatever state it is in.
    private static let watched: TimeInterval = 4
    /// How long the system may take to say what the account can do.
    private static let patience: TimeInterval = 5

    /// Everything below is touched only from here.
    let queue = DispatchQueue(label: "org.sonorahq.sonora.system-deck", qos: .userInitiated)
    private weak var core: Sonora?
    /// Reports reach the core one after the other and from a queue of their own, since the core may
    /// hold them up while the output changes hands.
    private let reports = DispatchQueue(label: "org.sonorahq.sonora.system-player", qos: .userInitiated)
    private lazy var player = MPMusicPlayerController.applicationQueuePlayer
    private var observed = false
    /// The songs in the player's queue, by their place in it.
    private var songs: [SystemSong] = []
    /// Whether another device has the music.
    private var aside = false
    /// Where the first of `songs` goes on after the player was emptied, which the core never hears of. Nil while the
    /// player holds them.
    private var emptied: Double?
    /// The song the player still fetches, and whether it should sound once it is there.
    private var starting: (serial: UInt64, sounds: Bool)?
    private var clock: DispatchSourceTimer?
    /// Counts the times the player was looked at more often, so that a new one ends the one before.
    private var hurry = 0
    private var told = Date.distantPast
    /// Counts the questions about the account, so that each gets one answer.
    private var questions = 0

    init(core: Sonora) {
        self.core = core
    }

    func ask() {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized: checkPlan()
        case .notDetermined:
            DispatchQueue.main.async { [self] in
                guard UIApplication.shared.applicationState != .background else { return answer(.later) }
                MPMediaLibrary.requestAuthorization { [self] status in
                    queue.async { [self] in
                        if status == .authorized { checkPlan() } else { answer(.closed) }
                    }
                }
            }
        default: answer(.closed)
        }
    }

    /// Asks StoreKit whether the phone's account plays the catalogue. Its class is deprecated in
    /// favour of MusicKit's, and is the one that is known to need no developer token.
    private func checkPlan() {
        questions += 1
        let question = questions
        let settle: @Sendable (SystemPlayerStanding) -> Void = { [weak self] standing in
            guard let self, question == questions else { return }
            questions += 1
            answer(standing)
        }
        SKCloudServiceController().requestCapabilities { [queue] capabilities, error in
            if let error { NSLog("cannot tell what the Apple Music account may do: %@", String(describing: error)) }
            let closed = switch (error as? SKError)?.code {
            // Nothing plays until the Music app was opened once and its notice accepted.
            case .privacyAcknowledgementRequired, .cloudServicePermissionDenied: true
            case .some: false
            case nil: error == nil && !capabilities.contains(.musicCatalogPlayback)
            }
            queue.async { settle(closed ? .closed : .open) }
        }
        // Without an answer the first song shows whether the account plays.
        queue.asyncAfter(deadline: .now() + Self.patience) { settle(.open) }
    }

    func start(_ song: SystemSong, at: Double) {
        fetch([song], at: at, sounds: true)
    }

    /// Gives the player `queued`, of which the first one opens at `at`.
    private func fetch(_ queued: [SystemSong], at: Double, sounds: Bool) {
        guard let song = queued.first else { return }
        observe()
        songs = queued
        emptied = nil
        starting = (song.serial, sounds)
        inOrder()
        player.setQueue(with: Self.descriptor(song))
        for next in queued.dropFirst() { player.append(Self.descriptor(next)) }
        player.prepareToPlay { [self] error in
            queue.async { [self] in
                guard let begun = starting, begun.serial == song.serial else { return }
                starting = nil
                if let error { return fail(song, error) }
                inOrder()
                if at > 0 { player.currentPlaybackTime = at }
                if begun.sounds { player.play() }
                watch()
                if begun.sounds { closely() }
            }
        }
    }

    /// Order and repeats are the core's to decide. The player would follow the Music app's settings.
    private func inOrder() {
        player.repeatMode = .none
        player.shuffleMode = .off
    }

    func line(_ song: SystemSong?) {
        if emptied != nil {
            songs = Array(songs.prefix(1)) + (song.map { [$0] } ?? [])
            return
        }
        let index = player.indexOfNowPlayingItem
        guard songs.indices.contains(index) else { return }
        songs = Array(songs.prefix(index + 1)) + (song.map { [$0] } ?? [])
        player.perform { queue in
            let items = queue.items
            guard items.indices.contains(index) else { return }
            for item in items.dropFirst(index + 1) { queue.remove(item) }
            if let song { queue.insert(Self.descriptor(song), after: items[index]) }
        } completionHandler: { [self] _, error in
            guard let error else { return }
            NSLog("the system's player did not take the next song: %@", String(describing: error))
            queue.async { [self] in
                if let song { songs.removeAll { $0.serial == song.serial } }
            }
        }
    }

    func advance() {
        if emptied != nil { return fetch(Array(songs.dropFirst()), at: 0, sounds: true) }
        player.skipToNextItem()
        player.play()
        watch()
    }

    func play() {
        if let emptied {
            fetch(songs, at: emptied, sounds: true)
        } else if starting != nil {
            starting?.sounds = true
        } else {
            player.play()
            watch()
            closely()
        }
    }

    func pause() {
        guard emptied == nil else { return }
        if starting != nil {
            starting?.sounds = false
        }
        player.pause()
        watch()
    }

    func seek(_ at: Double) {
        if emptied != nil { return fetch(songs, at: at, sounds: false) }
        player.currentPlaybackTime = at
        watch()
        closely()
    }

    func stop() {
        songs = []
        emptied = nil
        starting = nil
        silence()
    }

    /// Stops the player, which takes its song off the lock screen, and looks at it no longer.
    private func silence() {
        hurry += 1
        clock?.cancel()
        clock = nil
        if observed { player.stop() }
    }

    func stands(aside: Bool) {
        guard aside != self.aside else { return }
        self.aside = aside
        if aside, emptied == nil, !songs.isEmpty { watch() }
    }

    /// Empties a player that has paused for another device. It gets its songs back when the core wants them.
    private func empty() {
        let index = player.indexOfNowPlayingItem
        guard songs.indices.contains(index) else { return }
        let at = player.currentPlaybackTime
        songs = Array(songs[index...])
        emptied = at.isFinite ? at : 0
        silence()
    }

    private func observe() {
        guard !observed else { return }
        observed = true
        player.beginGeneratingPlaybackNotifications()
        for name in [
            Notification.Name.MPMusicPlayerControllerPlaybackStateDidChange,
            .MPMusicPlayerControllerNowPlayingItemDidChange,
        ] {
            NotificationCenter.default.addObserver(forName: name, object: player, queue: nil) { [weak self] _ in
                self?.queue.async { self?.watch() }
            }
        }
    }

    /// Reports now and twice a second from here on, for as long as something sounds or may change.
    private func watch() {
        told = Date()
        report()
        guard clock == nil, emptied == nil, !songs.isEmpty else { return }
        let clock = DispatchSource.makeTimerSource(queue: queue)
        clock.schedule(deadline: .now() + 0.5, repeating: 0.5)
        clock.setEventHandler { [weak self] in self?.tick() }
        clock.activate()
        self.clock = clock
    }

    /// Reports ten times a second until the place moves, so the count of the lyrics begins with the
    /// sound and not up to half a second beside it.
    private func closely() {
        hurry += 1
        look(hurry, last: player.currentPlaybackTime)
    }

    private func look(_ round: Int, last: TimeInterval, looks: Int = 20, steps: Int = 0) {
        guard looks > 0, steps < 3 else { return }
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, hurry == round else { return }
            let here = player.currentPlaybackTime
            report()
            // The first step may lead from the old place to the new one.
            look(round, last: here, looks: looks - 1, steps: here > last && here - last < 0.3 ? steps + 1 : steps)
        }
    }

    private func tick() {
        report()
        let state = player.playbackState
        if aside, state == .paused, starting == nil { return empty() }
        guard state == .paused || state == .stopped, starting == nil, Date().timeIntervalSince(told) > Self.watched
        else { return }
        clock?.cancel()
        clock = nil
    }

    private func report() {
        guard !songs.isEmpty, emptied == nil, starting == nil else { return }
        let item = player.nowPlayingItem
        let index = player.indexOfNowPlayingItem
        // Between two songs the player may name an item that has no place yet.
        guard item == nil || songs.indices.contains(index) else { return }
        let state: SystemPlayerState = switch player.playbackState {
        case .playing, .seekingForward, .seekingBackward: .playing
        case .paused: .paused
        case .interrupted: .interrupted
        case .stopped: .stopped
        @unknown default: .stopped
        }
        let at = player.currentPlaybackTime
        let report = SystemPlayerReport(
            serial: item == nil ? nil : songs[index].serial, state: state, at: at.isFinite ? at : 0,
            length: item?.playbackDuration ?? 0)
        reports.async { [weak core] in core?.systemPlayerSaid(report: report) }
    }

    private func answer(_ standing: SystemPlayerStanding) {
        reports.async { [weak core] in core?.systemPlayerStands(standing: standing) }
    }

    private func fail(_ song: SystemSong, _ error: Error) {
        let trouble = Self.trouble(error as NSError)
        let why = String(describing: error)
        reports.async { [weak core] in core?.systemPlayerFailed(serial: song.serial, trouble: trouble, why: why) }
    }

    private static func trouble(_ error: NSError) -> SystemPlayerTrouble {
        if error.domain == NSURLErrorDomain { return .network }
        if error.domain == MPErrorDomain {
            switch MPError.Code(rawValue: error.code) {
            case .permissionDenied, .cloudServiceCapabilityMissing: return .account
            case .networkConnectionFailed, .requestTimedOut: return .network
            default: return .song
            }
        }
        if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError { return trouble(cause) }
        return .song
    }

    /// Names a song of the catalogue by its id, and one of the library the way Apple Music's API
    /// describes it.
    private nonisolated static func descriptor(_ song: SystemSong) -> MPMusicPlayerQueueDescriptor {
        let library: [String: Any] = ["id": song.id, "kind": "song", "isLibrary": true]
        guard song.library, let parameters = MPMusicPlayerPlayParameters(dictionary: library) else {
            return MPMusicPlayerStoreQueueDescriptor(storeIDs: [song.id])
        }
        return MPMusicPlayerPlayParametersQueueDescriptor(playParametersQueue: [parameters])
    }
}
