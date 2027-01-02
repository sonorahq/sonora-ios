import Foundation
import Observation
import SwiftUI
import UIKit

/// Receives the core's player reports on its background thread and hands them to the main actor.
final class PlayerEvents: Listener, @unchecked Sendable {
    /// Set once on the main actor before the first call that makes the core report anything.
    weak var player: Player?
    weak var sessions: Sessions?

    func playback(playback: Playback) {
        Task { @MainActor [player] in player?.apply(playback) }
    }

    func progress(positionMs: UInt64, durationMs: UInt64) {
        Task { @MainActor [player] in player?.progress(positionMs: positionMs, durationMs: durationMs) }
    }

    func queue(queue: Queue) {
        Task { @MainActor [player] in player?.apply(queue) }
    }

    func problem(problem: Problem) {
        Task { @MainActor [player] in player?.onProblem?(problem) }
    }

    func notice(notice: PlayerNotice) {
        Task { @MainActor [player] in player?.onNotice?(notice) }
    }

    func session(together: Together) {
        Task { @MainActor [sessions] in sessions?.apply(together) }
    }

    func sessionNotice(notice: SessionNotice) {
        Task { @MainActor [sessions] in sessions?.tell(notice) }
    }

    func sessionFollows(slug: String) {
        Task { @MainActor [sessions] in sessions?.follow?(slug) }
    }
}

/// Hands lyrics that are there before the last source has answered to the main actor.
private final class EarlyLyrics: LyricsListener, @unchecked Sendable {
    private let show: @MainActor (LyricsAnswer) -> Void

    init(show: @escaping @MainActor (LyricsAnswer) -> Void) { self.show = show }

    func early(answer: LyricsAnswer) {
        Task { @MainActor in show(answer) }
    }
}

/// What plays, as the views show it. The core decides everything. This only mirrors its reports
/// and passes the listener's taps on. The core answers a tap at once with what it will lead to, which
/// shows until the core's own report about that tap is here.
@MainActor
@Observable
final class Player {
    private let core: Sonora?
    private let system = SystemMedia()

    private(set) var playback: Playback
    /// The song that plays. It is kept beside `playback`, so that whoever shows it hears of another song
    /// only and not of every report.
    private(set) var track: Track?
    /// The song the pages mark as the playing one. While the player hides them it follows a frame later.
    private(set) var marked: Track?
    /// The colours of the marked song's cover, which are there in the frame of the mark while `palette`
    /// still has those of the song before. Nil until they are known.
    private var markedSleeve: Palette?
    /// What the pages draw the marked song in.
    var markedAccent: Color? { (Appearance.shared.adaptive ? markedSleeve : .neutral)?.accent }
    /// Whether the pages are out of sight.
    @ObservationIgnored var hidden: () -> Bool = { false }
    /// Told as soon as there is another song, with its cover where that is in memory.
    @ObservationIgnored var turned: () -> Void = {}
    /// Told once the core has said where the last tap led, which may be the song that was there.
    @ObservationIgnored var settled: () -> Void = {}
    private(set) var queue = Queue(past: [], current: nil, upcoming: [], source: nil)
    /// The last position the core reported and when, which `position(at:)` counts on from.
    private(set) var position: TimeInterval = 0
    private(set) var stamp = Date()
    /// How far what is shown was ahead of that report when it came. The count stands until the song is
    /// there too, as the words of a lyrics line must never run back. Behind it, it goes twice as fast.
    private var ahead: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// Whether a seek is on its way, which holds the clock at its target until sound comes from there.
    private(set) var parked = false
    /// When the core last reported. A song whose sound stopped arriving is not counted on for long.
    @ObservationIgnored private var heard = Date()
    /// Whether a report from before the running seek was passed over already.
    @ObservationIgnored private var passedOver = false
    /// The number of the last tap while the core has not reported on it. Reports about earlier ones
    /// are out of date.
    @ObservationIgnored private var awaited: UInt64?
    @ObservationIgnored private var patience: Task<Void, Never>?
    /// Whether the core has yet to say where the last tap led.
    var waits: Bool { awaited != nil }
    @ObservationIgnored var onProblem: ((Problem) -> Void)?
    @ObservationIgnored var onNotice: ((PlayerNotice) -> Void)?
    /// Told of everything the core reports and of every seek, once it is taken in.
    @ObservationIgnored var onReport: ((Playback) -> Void)?
    /// Whether a song is liked and what flips that, for the system's buttons. Nil where the song's
    /// account has no hearts.
    @ObservationIgnored var heart: ((Track) -> (on: Bool, toggle: () -> Void)?)?
    /// Shows the listener a few words.
    @ObservationIgnored var onMessage: ((String) -> Void)?
    /// The collection or station that plays once its songs are read.
    private(set) var opening: Origin?
    /// The minutes until the sleep timer stops the music, counted up to the next full one.
    private(set) var sleepMinutes: Int?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?

    /// The colours of the playing cover, which the full player wears.
    private(set) var sleeve = Palette.neutral
    /// The colours the rest of the app wears, which are the cover's while the theme is adaptive.
    var palette: Palette { Appearance.shared.adaptive ? sleeve : .neutral }
    /// The playing cover at its large size, once it loaded.
    private(set) var artwork: UIImage?
    /// The lyrics of the playing song. Nil until a view asked for them.
    private(set) var lyrics: Load<LyricsAnswer>?
    /// The source the listener picked for the playing song, instead of the one that ranks first.
    private var lyricsSource: String?
    /// The source another device showed for the playing song. It stays when the music comes over to the phone.
    private var lyricsThere: String?
    /// What the listener set about the lyrics.
    private(set) var look: LyricsPreferences
    /// The large cover of every album looked up so far, by the address of its small one.
    private var larges: [String: String] = [:]
    /// The original behind a Subsonic track's cover that may hold a cover's moving frames, by the
    /// address of its small one. A server files a song's own cover and its album's as different
    /// pictures, and the album's is the one that carries the animation.
    private var movingOriginals: [String: String] = [:]
    /// The small covers whose moving original has been looked for, found or not.
    @ObservationIgnored private var movingLooked = Set<String>()
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var lyricsTask: Task<Void, Never>?

    var isPlaying: Bool { playback.status == .playing }
    /// Whether the play button shows pause, which it also does while a song loads.
    var wantsPlay: Bool { playback.status == .playing || playback.status == .loading }
    /// The other device all of this is about, while that is the chosen one.
    var away: AwayDevice? { playback.away }
    /// Whether music plays or is about to on this phone itself.
    var soundsHere: Bool { wantsPlay && away == nil }

    init(core: Sonora?) {
        self.core = core
        // The core knows the settings of the last launch before it reports anything.
        playback = core?.playback() ?? Playback(
            track: nil, origin: nil, status: .idle, positionMs: 0, durationMs: 0, shuffle: false, repeat: .off,
            hasNext: false, hasPrevious: false, autoplay: true, quality: nil, lossless: false,
            sleep: nil, skipped: [], tap: 0, device: nil, away: nil)
        look = core?.lyricsPreferences() ?? LyricsPreferences(
            on: true, karaoke: true, blur: true, scrollPlain: true, romanized: true, romanizedFirst: false,
            systems: [], scale: 100, smaller: true, larger: true, sources: [], wordedFirst: true)
        (track, marked) = (playback.track, playback.track)
        system.attach(self)
    }

    private static let longestCount: TimeInterval = 1.5
    /// How long a tap shows without a word from the core before the core's last report counts again.
    private static let longestWait: TimeInterval = 3
    /// How far a report may be from the count and still agree with it. Taking its few milliseconds
    /// in would make the lyrics tremble twice a second.
    private static let tolerance: TimeInterval = 0.08
    /// The most a report may differ from what is shown and be made up for. Anything further is a jump.
    private static let bridged: TimeInterval = 0.6

    /// Where the song is at `date`, counted on from the last report while it plays.
    func position(at date: Date) -> TimeInterval {
        guard !parked else { return position }
        // A song that stops stays where it was shown.
        guard isPlaying else { return position + ahead }
        let passed = passed(at: date)
        let left = ahead == 0 ? 0 : max(0, 1 - passed / abs(ahead))
        let counted = position + passed + ahead * left
        return duration > 0 ? min(counted, duration) : counted
    }

    /// The place a finger holds the seek bar at. The song plays on where it is until the finger lifts.
    private(set) var scrubbed: TimeInterval?

    /// The place the player shows, which is the finger's while one holds the seek bar.
    func place(at date: Date) -> TimeInterval { scrubbed ?? position(at: date) }

    /// A finger takes hold of the seek bar where the song is.
    func grabBar() {
        guard track != nil, duration > 0 else { return }
        scrubbed = position(at: .now)
    }

    /// Takes the held bar to `seconds`. Does nothing once another song has taken it from the finger.
    func scrub(to seconds: TimeInterval) {
        guard scrubbed != nil else { return }
        let place = min(duration, max(0, seconds))
        if scrubbed != place { scrubbed = place }
    }

    /// Lets go of the bar, which sends the song there.
    func releaseBar() {
        guard let place = scrubbed else { return }
        seek(to: place)
        scrubbed = nil
    }

    /// How long the song has gone on since the last report that was taken in.
    private func passed(at date: Date) -> TimeInterval {
        max(0, min(date, heard.addingTimeInterval(Self.longestCount)).timeIntervalSince(stamp))
    }

    /// Whether a report says what the count from the last one does.
    private func agrees(_ reported: TimeInterval, at now: Date) -> Bool {
        abs(reported - position - (isPlaying && !parked ? passed(at: now) : 0)) <= Self.tolerance
    }

    /// Counts on from `reported`. The `same` song gets there from the place `shown` without a step.
    private func count(from reported: TimeInterval, shown: TimeInterval, at now: Date, same: Bool) {
        let gap = shown - reported
        ahead = same && abs(gap) <= Self.bridged ? gap : 0
        parked = false
        heard = now
        position = reported
        stamp = now
    }

    /// Takes a report of the core in, unless it is from before the last tap.
    func apply(_ playback: Playback) {
        if let awaited, playback.tap < awaited { return }
        awaited = nil
        patience?.cancel()
        take(playback)
        settled()
    }

    /// Shows what a tap will lead to in the same frame and waits for the core to confirm it.
    private func expect(_ foreseen: Playback?) {
        guard var foreseen else { return }
        awaited = foreseen.tap
        if Track.same(foreseen.track, track) {
            // The clock on screen goes on from where it is. Only a song that starts over jumps.
            let here = position(at: .now)
            let jumps = abs(TimeInterval(foreseen.positionMs) / 1000 - here) > 0.5
            if !jumps { foreseen.positionMs = UInt64(milliseconds: here) }
            take(foreseen)
            if jumps { (parked, passedOver, ahead) = (isPlaying, false, 0) }
        } else {
            take(foreseen)
        }
        patience?.cancel()
        patience = Task {
            try? await Task.sleep(for: .seconds(Self.longestWait))
            guard !Task.isCancelled else { return }
            awaited = nil
            if let core { take(core.playback()) }
            settled()
        }
    }

    private func take(_ playback: Playback) {
        let changedTrack = !Track.same(playback.track, track)
        let news = playback.track != track
        // A song that came from another device gets the cover of the listener's own server later.
        let dressed = !changedTrack && track?.cover == nil && playback.track?.cover != nil
        let carriesOn = !changedTrack && playback.status == self.playback.status
        let reported = TimeInterval(playback.positionMs) / 1000
        let now = Date()
        // A change of shuffle or of the queue comes with the position too, which then says nothing new.
        let agrees = carriesOn && (parked || self.agrees(reported, at: now))
        let shown = position(at: now)
        if playback.sleep != self.playback.sleep { countDown(to: playback.sleep) }
        // Reports that only bring the clock along leave alone what is on screen.
        if !playback.tells(sameAs: self.playback) { self.playback = playback }
        if news { track = playback.track }
        let length = TimeInterval(playback.durationMs) / 1000
        if duration != length { duration = length }
        heard = now
        if !agrees { count(from: reported, shown: shown, at: now, same: !changedTrack) }
        system.update(self, artworkChanged: changedTrack)
        if changedTrack {
            scrubbed = nil
            stepped = stepping
            lyricsTask?.cancel()
            lyrics = nil
            lyricsSource = nil
            lyricsThere = nil
            loadArtwork()
        } else if dressed {
            loadArtwork()
        }
        if let there = playback.away?.lyrics, there != lyricsThere {
            lyricsThere = there
            tellLyrics()
        }
        onReport?(playback)
        guard news else { return }
        turned()
        if hidden() { afterFrame { [weak self] in self?.mark() } } else { mark() }
    }

    private func mark() {
        guard marked != track else { return }
        if !Track.same(marked, track) { markedSleeve = track.flatMap(known) }
        marked = track
    }

    /// The colours of a track's cover if that is in memory, read right here when nobody has read them.
    private func known(_ track: Track) -> Palette? {
        guard let small = track.cover else { return .neutral }
        let images = ImageStore.shared
        if let light = images.lit(large(track)) ?? images.lit(small) { return light.palette }
        return images.ready(small).map(Palette.of)
    }

    /// Takes a new queue in and fetches the covers a swipe would bring on screen.
    func apply(_ queue: Queue) {
        let next = queue.upcoming.first?.track
        if next != self.queue.upcoming.first?.track, case .loaded = lyrics { core?.lyricsAhead() }
        self.queue = queue
        for track in [queue.upcoming.first?.track, queue.past.last?.track].compactMap({ $0 }) {
            Task { await ready(track) }
        }
        // The next ones come up when somebody skips several songs in a row.
        for song in queue.upcoming.dropFirst().prefix(3) {
            Task { _ = await ImageStore.shared.light(of: song.track.cover) }
        }
    }

    /// Fetches all that shows of a song when it starts: its covers and what is read from them.
    private func ready(_ track: Track) async {
        _ = await ImageStore.shared.light(of: track.cover)
        let address = await largest(track)
        _ = await ImageStore.shared.light(of: address)
        _ = await ImageStore.shared.tones(of: address)
    }

    /// The address of a track's cover at the size the player shows, or the small one while the
    /// large one is still being looked up.
    func large(_ track: Track) -> String? {
        track.cover.map { larges[$0] ?? core?.coverLarge(provider: track.provider, cover: $0) ?? $0 }
    }

    /// The same address, looked up on the track's album where the small one does not tell it.
    private func largest(_ track: Track) async -> String? {
        if let core, let cover = track.cover {
            if larges[cover] == nil {
                let found = try? await core.songCover(provider: track.provider, cover: cover, albumId: track.albumId)
                if let found { larges[cover] = found }
            }
            await findMoving(track)
        }
        return large(track)
    }

    /// The original behind a Subsonic track's cover that moves, where one is known: the album's
    /// own cover original once it has been looked for, else the track's own original until then.
    func movingOriginal(_ track: Track?) -> String? {
        guard let track, CoverMotion.isSubsonic(track.provider), let cover = track.cover else { return nil }
        return movingOriginals[cover] ?? CoverMotion.original(large(track))
    }

    /// Looks for the original that holds the frames behind a Subsonic track's cover, once for each
    /// cover. The album's own cover is asked for first: a server keeps the animated picture behind
    /// the album's cover, while a song's own cover is often another, still picture of the same art.
    /// The track's own original stands in where the album has none.
    private func findMoving(_ track: Track) async {
        guard let core, CoverMotion.isSubsonic(track.provider), let cover = track.cover,
            !movingLooked.contains(cover)
        else { return }
        movingLooked.insert(cover)
        let own = CoverMotion.original(large(track))
        var found = own
        if let albumId = track.albumId, !albumId.isEmpty,
            let album = try? await core.album(provider: track.provider, id: albumId).album,
            let original = CoverMotion.original(album.cover)
        {
            found = original
        }
        guard let found else { return }
        movingOriginals[cover] = found
        // The lock screen and the open player's cover are told again now that the right original
        // is known, where the song looked up is still the one on.
        if let playing = self.track, Track.same(playing, track) {
            system.update(self, artworkChanged: false)
        }
    }

    func progress(positionMs: UInt64, durationMs: UInt64) {
        let reported = TimeInterval(positionMs) / 1000
        // It is about the song or the place the last tap has left.
        guard awaited == nil else { return }
        let length = TimeInterval(durationMs) / 1000
        if duration != length { duration = length }
        let now = Date()
        if parked {
            // A report that was on its way here when the seek was made is about the place it left.
            if !passedOver, abs(reported - position) > 1.5 {
                passedOver = true
                return
            }
        } else if isPlaying, agrees(reported, at: now) {
            heard = now
            return
        }
        count(from: reported, shown: position(at: now), at: now, same: true)
        system.updatePosition(self)
    }

    /// Plays `tracks` from the one at `index` and queues the rest behind it.
    func play(_ tracks: [Track], at index: Int = 0, from origin: Origin? = nil) {
        guard let first = tracks.first, tracks.indices.contains(index) else { return }
        opening = nil
        expect(core?.play(provider: first.provider, trackIds: tracks.map(\.id), index: UInt32(index), origin: origin))
    }

    /// Has the music play on another device of the listener's Sonora account, or on this phone without an `id`. What
    /// plays goes on there, and the player shows and controls that device from then on.
    func choose(_ id: Int64?) {
        opening = nil
        expect(core?.chooseDevice(id: id))
    }

    /// Brings the music back to this phone, for a start that is meant for it, and returns once it is here.
    private func takeBack() async {
        guard away != nil else { return }
        choose(nil)
        let end = Date(timeIntervalSinceNow: Self.longestWait)
        while away != nil, Date() < end { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Sets the volume of the chosen device, in percent.
    func setAwayVolume(_ percent: UInt8) { core?.setAwayVolume(percent: percent) }

    /// Plays a song from `seconds`, which only moves there while it is the one that plays.
    func play(_ track: Track, from seconds: TimeInterval) {
        if Track.same(track, self.track) {
            seek(to: seconds)
            if !wantsPlay { toggle() }
        } else if track.playable {
            play([track])
            seek(to: seconds)
        }
    }

    /// Plays a whole collection. The core picks the song it opens with, any one while shuffle is on.
    /// `listed` holds it to `tracks`, which may be a part of the collection in an order of their own.
    func playAll(_ tracks: [Track], from origin: Origin? = nil, listed: Bool = false) {
        open(tracks, shuffled: false, from: origin, listed: listed)
    }

    /// Plays `tracks` in a random order.
    func shuffle(_ tracks: [Track], from origin: Origin? = nil, listed: Bool = false) {
        open(tracks, shuffled: true, from: origin, listed: listed)
    }

    private func open(_ tracks: [Track], shuffled: Bool, from origin: Origin?, listed: Bool) {
        guard let first = tracks.first else { return }
        if let origin, origin.kind.isCollection, !listed {
            return play(origin, of: first.provider, shuffled: shuffled, known: tracks.map(\.id))
        }
        opening = nil
        expect(core?.playAll(provider: first.provider, trackIds: tracks.map(\.id), shuffled: shuffled, origin: origin))
    }

    /// Plays a whole album, playlist, artist or library. The core starts with the songs in `known`
    /// when they are all of it and reads the rest first otherwise.
    func play(_ origin: Origin, of provider: String, shuffled: Bool = false, known: [String] = []) {
        if !known.isEmpty,
            let started = core?.playKnown(provider: provider, origin: origin, shuffled: shuffled, known: known)
        {
            opening = nil
            return expect(started)
        }
        read(origin, of: provider, shuffled: shuffled)
    }

    @discardableResult
    private func read(_ origin: Origin, of provider: String, shuffled: Bool = false) -> Task<Bool, Never>? {
        open(origin, or: Words.toastTrackUnplayable(name: origin.name)) {
            try await $0.playCollection(provider: provider, origin: origin, shuffled: shuffled)
        }
    }

    /// Plays a song and then songs like it.
    func radio(from track: Track) {
        opening = nil
        expect(core?.startRadio(provider: track.provider, trackId: track.id))
    }

    /// The cover of the station tapped last, which the core does not name with what plays.
    @ObservationIgnored private var stationCover: (id: String, address: String)?

    /// The cover `origin` was tapped by, where that is known.
    func cover(of origin: Origin) -> String? {
        origin.kind == .station && stationCover?.id == origin.id ? stationCover?.address : nil
    }

    /// Plays a station.
    func play(_ station: Station) {
        stationCover = station.cover.map { (station.id, $0) }
        radio(station.origin, of: station.provider)
    }

    /// How long a collection that was read may take to sound.
    private static let longestStart: TimeInterval = 20

    /// Plays a collection or a station on this phone and returns once it sounds, or false when it does not.
    @discardableResult
    func start(_ origin: Origin, of provider: String) async -> Bool {
        await takeBack()
        let reading = origin.kind == .station ? radio(origin, of: provider) : read(origin, of: provider)
        if let reading, await !reading.value { return false }
        return await sounds { self.plays(origin) }
    }

    /// Plays the song of that id and then songs like it on this phone, and returns once it sounds, or false when it
    /// does not.
    /// The core knows only the songs it has read since it started, so one it does not know is read first.
    @discardableResult
    func start(track id: String, of provider: String) async -> Bool {
        guard let core else { return false }
        await takeBack()
        opening = nil
        var started = core.startRadio(provider: provider, trackId: id)
        if started == nil {
            do { _ = try await core.song(provider: provider, trackId: id) } catch {
                onMessage?(error.reason ?? Words.problemFailed)
                return false
            }
            started = core.startRadio(provider: provider, trackId: id)
        }
        guard let started else { return false }
        expect(started)
        return await sounds { self.track?.id == id && self.track?.provider == provider }
    }

    /// Waits until what was just started plays on this phone.
    private func sounds(_ here: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: Self.longestStart)
        while !(isPlaying && away == nil && here()) {
            guard Date() < end else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    /// Plays songs like those of a collection, or the station `origin` names.
    @discardableResult
    func radio(_ origin: Origin, of provider: String) -> Task<Bool, Never>? {
        open(origin, or: Words.toastRadioFailed(name: origin.name)) {
            try await $0.startCollectionRadio(provider: provider, origin: origin)
        }
    }

    /// Runs a start that may have to read songs first, and says so when it fails while the listener
    /// still waits for it. The task tells whether the songs are there. There is none while the same is
    /// being read already.
    private func open(
        _ origin: Origin, or failure: String, _ start: @escaping (Sonora) async throws -> Void
    ) -> Task<Bool, Never>? {
        guard let core, opening != origin else { return nil }
        opening = origin
        return Task {
            defer { if opening == origin { opening = nil } }
            do {
                try await start(core)
                return true
            } catch {
                if opening == origin { onMessage?(error.reason ?? failure) }
                return false
            }
        }
    }

    /// Whether `other` is the playing song, for a page that marks it.
    func plays(_ other: Track) -> Bool { marked?.id == other.id && marked?.provider == other.provider }

    /// Whether `origin` is what plays.
    func plays(_ origin: Origin?) -> Bool {
        guard let origin, let playing = playback.origin else { return false }
        return playing.kind == origin.kind && playing.id == origin.id && marked != nil
    }

    /// Takes in whether the app is out of sight, where the sound may cost less.
    func rest(_ on: Bool) { system.rest(on) }

    func toggle() { expect(core?.togglePlay()) }

    func pause() { expect(core?.pause()) }

    /// Pauses for a call or for headphones that came off, which stops nobody else in a session.
    func standAside() { expect(core?.standAside()) }

    func resume() { expect(core?.resume()) }

    func next() { step(forward: true) { $0.next() } }
    func previous() { step(forward: false) { $0.previous() } }
    /// Goes to the track before even from the middle of this one, as a swipe across the cover means.
    func stepBack() { step(forward: false) { $0.stepBack() } }

    /// Which way the listener went when the song that plays now took over from its neighbour. Nil when
    /// it came another way.
    @ObservationIgnored private(set) var stepped: Bool?
    /// The same for the step that is being made.
    @ObservationIgnored private var stepping: Bool?

    private func step(forward: Bool, _ go: (Sonora) -> Playback?) {
        guard let core, let foreseen = go(core) else { return }
        stepping = forward
        expect(foreseen)
        stepping = nil
    }

    /// The last place the listener sent a song to.
    @ObservationIgnored private(set) var sought = Seek()

    /// Moves to `seconds`. The clock waits there until the core reports sound from the new place.
    func seek(to seconds: TimeInterval) {
        guard track != nil, seconds.isFinite else { return }
        position = max(0, duration > 0 ? min(seconds, duration) : seconds)
        stamp = Date()
        ahead = 0
        parked = isPlaying
        passedOver = false
        sought = Seek(count: sought.count + 1, place: position)
        core?.seek(positionMs: UInt64(milliseconds: position))
        system.updatePosition(self)
        onReport?(playback(at: position))
    }

    /// The core's last report with the song at `seconds`.
    private func playback(at seconds: TimeInterval) -> Playback {
        var moved = playback
        moved.positionMs = UInt64(milliseconds: seconds)
        return moved
    }

    func toggleShuffle() { setShuffle(!playback.shuffle) }

    /// Steps through off, all and one.
    func cycleRepeat() {
        let next: Repeat = switch playback.repeat {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        setRepeat(next)
    }

    /// Loads the large cover of the playing song and reads the app's colours from it.
    private func loadArtwork() {
        artworkTask?.cancel()
        guard let track, let small = track.cover else {
            artwork = nil
            colour(.neutral)
            return
        }
        // A cover that is in memory shows in the same frame as the title it belongs to.
        artwork = ImageStore.shared.ready(large(track)) ?? ImageStore.shared.ready(small)
        if let light = ImageStore.shared.lit(large(track)) ?? ImageStore.shared.lit(small) { colour(light.palette) }
        artworkTask = Task {
            // The small cover is here first and its colours are the same.
            let light = await ImageStore.shared.light(of: small)
            guard !Task.isCancelled else { return }
            if artwork == nil { artwork = ImageStore.shared.ready(small) }
            // The large one may have been read meanwhile, by whoever asked for it first.
            wear((ImageStore.shared.lit(large(track)) ?? light)?.palette ?? .neutral)
            let address = await largest(track)
            let image = await ImageStore.shared.image(for: address)
            guard !Task.isCancelled, let image else { return }
            if artwork !== image { artwork = image }
            system.update(self, artworkChanged: false)
            // The small one of a music video is a still from it, with other colours than the cover, and one that
            // did not load gave none.
            guard light == nil || address != core?.coverLarge(provider: track.provider, cover: small),
                let own = await ImageStore.shared.light(of: address), !Task.isCancelled
            else { return }
            wear(own.palette)
        }
    }

    /// Colours the app. That touches everything on screen, so the new song itself is drawn first.
    private func colour(_ next: Palette) {
        let (song, cover) = (track?.key, track?.cover)
        afterFrame { [weak self] in
            guard let self, track?.key == song, track?.cover == cover else { return }
            wear(next)
        }
    }

    /// Gives the app and the marked song the colours of the playing cover.
    private func wear(_ next: Palette) {
        if sleeve != next { sleeve = next }
        if markedSleeve != next { markedSleeve = next }
        Appearance.shared.tint = next.tint
    }

    /// Loads a cover that did not come, for when the network is back.
    func missedArtwork() {
        if artwork == nil { loadArtwork() }
    }

    /// Takes in what was set about the lyrics. What changes the lyrics themselves has those of the
    /// playing song looked up again.
    func take(_ look: LyricsPreferences) {
        let same = look.asks(like: self.look)
        self.look = look
        guard !same else { return }
        lyricsTask?.cancel()
        let shown = lyrics != nil
        lyrics = nil
        lyricsSource = nil
        lyricsThere = playback.away?.lyrics
        if shown { needLyrics() }
        tellLyrics()
    }

    /// Looks the lyrics of the playing song up, once per song unless that failed, and never while
    /// lyrics are switched off. The lyrics view calls it when it opens.
    func needLyrics() {
        guard look.on else { return }
        switch lyrics {
        case .none, .failed: break
        case .loading, .loaded: return
        }
        guard let core, let track else { return }
        lyrics = .loading
        let early = EarlyLyrics { [weak self] answer in
            // The song may have changed or the whole answer come before this one.
            guard let self, Track.same(self.track, track), case .loading = lyrics else { return }
            lyrics = .loaded(answer)
            tellLyrics()
        }
        lyricsTask = Task {
            do {
                let answer = try await core.lyrics(provider: track.provider, trackId: track.id, early: early)
                guard !Task.isCancelled else { return }
                lyrics = .loaded(answer)
                tellLyrics()
                core.lyricsAhead()
            } catch {
                guard !Task.isCancelled else { return }
                lyrics = .failed(error.reason)
                tellLyrics()
            }
        }
    }

    /// The lyrics on show and those of the other sources, in the order they rank. On show are those of the source
    /// the listener picked, or else of the one another device shows for its song.
    var sheets: (shown: Lyrics, all: [Lyrics])? {
        guard case .loaded(.found(let best, let others)) = lyrics else { return nil }
        let all = [best] + others
        return (all.first { $0.source == lyricsSource } ?? all.first { $0.source == lyricsThere } ?? best, all)
    }

    /// Shows the lyrics of another source for as long as this song plays.
    func pickLyrics(from source: String) {
        lyricsSource = source
        tellLyrics()
    }

    /// Has the other devices show the lyrics of the same source, whose times may differ from those of another.
    private func tellLyrics() {
        guard let track else { return }
        core?.tellLyrics(provider: track.provider, trackId: track.id, source: sheets?.shown.source)
    }

    /// Tells the system's buttons that the hearts changed.
    func heartsChanged() { system.updateButtons(self) }

    /// Follows the time that is left until the music stops.
    private func countDown(to timer: SleepTimer?) {
        sleepTask?.cancel()
        sleepMinutes = nil
        guard case .at(let millis) = timer else { return }
        let end = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        sleepTask = Task {
            while !Task.isCancelled, case let left = end.timeIntervalSinceNow, left > 0 {
                let minutes = Int((left / 60).rounded(.up))
                if sleepMinutes != minutes { sleepMinutes = minutes }
                try? await Task.sleep(for: .seconds(left - Double(minutes - 1) * 60 + 0.05))
            }
        }
    }

    /// Stops the music in so many minutes.
    func sleep(after minutes: Int) { expect(core?.sleepAfter(minutes: UInt32(minutes))) }
    func sleepAtEndOfTrack() { expect(core?.sleepAtEndOfTrack()) }
    func cancelSleep() { expect(core?.cancelSleep()) }

    /// Puts back what a notice said was taken out of the queue.
    func undoQueue(_ undo: UInt64) { core?.undoQueue(undo: undo) }
    /// Says that such a notice is gone.
    func settleQueue(_ undo: UInt64) { core?.settleQueue(undo: undo) }

    func setShuffle(_ on: Bool) { expect(core?.setShuffle(on: on)) }
    func setRepeat(_ mode: Repeat) { expect(core?.setRepeat(repeat: mode)) }

    func toggleAutoplay() { expect(core?.setAutoplay(on: !playback.autoplay)) }

    func jump(to queued: Queued) { expect(core?.jump(uid: queued.uid)) }
    func remove(_ queued: Queued) { core?.removeQueued(uid: queued.uid) }
    func moveUpcoming(from: Int, toGap gap: Int) { core?.moveUpcoming(from: UInt32(from), gap: UInt32(gap)) }
    func clearUpcoming() { core?.clearUpcoming() }
}

extension Playback {
    /// Whether both say the same but for where the song is.
    fileprivate func tells(sameAs other: Playback) -> Bool {
        var here = self
        (here.positionMs, here.tap) = (other.positionMs, other.tap)
        return here == other
    }
}

extension LyricsPreferences {
    /// How large the text of the lyrics is, as a share of its own size.
    var share: CGFloat { CGFloat(scale) / 100 }

    /// Whether a lookup gives the same lyrics under both.
    fileprivate func asks(like other: Self) -> Bool {
        on == other.on && karaoke == other.karaoke && romanized == other.romanized
            && romanizedFirst == other.romanizedFirst && systems == other.systems && sources == other.sources && wordedFirst == other.wordedFirst
    }
}

extension Track {
    /// Whether both are one song. Two services may give the same id to different songs.
    static func same(_ one: Track?, _ other: Track?) -> Bool { one?.key == other?.key }

    /// Names the song among those of every account.
    var key: String { "\(provider)/\(id)" }
}

extension OriginKind {
    /// Whether the core can read all of its songs by its id.
    var isCollection: Bool {
        switch self {
        case .album, .playlist, .artist, .library: true
        case .search, .home, .radio, .station: false
        }
    }
}
