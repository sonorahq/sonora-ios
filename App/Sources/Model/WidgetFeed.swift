import CryptoKit
import UIKit
import WidgetKit

/// Keeps the widgets in step with the app. It writes down what they show, with the covers beside it, and has
/// the system draw them anew when that is something else than before.
@MainActor
final class WidgetFeed {
    private let core: Sonora?
    private var board = WidgetShelf.read()
    private var playback: Playback?
    /// When the core said so. The place of the song in `playback` is the one it had then.
    private var heard = Date.distantPast
    /// Whether the song on the board stays when nothing is left to play. That of another listener does not.
    private var lasts = true
    /// Whether the last song was on another device of the listener, which the board forgets once nothing plays there.
    private var visiting: Bool
    /// The account whose music they show.
    private var slug: String?
    /// Whether the app has said which account that is. It has none for a moment after its start, and until then all
    /// of the last launch stays.
    private var told = false
    private var recents: [Track] = []
    private var picks: [Item] = []
    /// Whether the lists were read since the app started.
    private var knows = (recents: false, picks: false)
    private var writing: Task<Void, Never>?
    /// Whether something changed while the board was being written.
    private var again = false
    private var reading: Task<Void, Never>?
    private var tints: [String: WidgetBoard.Hue?] = [:]

    /// The longest side of the covers in pixels, for the song in use and for the tiles.
    private static let sides: (song: CGFloat, tile: CGFloat) = (600, 260)
    /// The most tiles any widget has room for.
    private static let most = 12
    /// How long a cover may hold the board up. It comes with the next change otherwise.
    private static let patience: Duration = .seconds(4)
    /// How far the place of the song may be off before the widgets are drawn anew for it.
    private static let slack: TimeInterval = 2

    init(core: Sonora?) {
        self.core = core
        visiting = board.song?.device != nil
    }

    /// Turns to another account, whose lists come as they are read. Nil has nobody signed in, and `handed` tells of
    /// another listener on the same service.
    func show(_ account: String?, handed: Bool = false) {
        guard account != slug || handed else { return }
        let first = !told
        (slug, told) = (account, true)
        // The lists of the last launch are this account's, unless it is another one now.
        let kept = board.picks + board.recents
        if handed { (playback, lasts) = (nil, false) }
        if !first || kept.contains(where: { TileName($0.id)?.provider != account }) {
            (recents, picks, knows) = ([], [], (true, true))
        }
        publish()
        readRecents()
    }

    /// Takes in what the core reports about the player.
    func follow(_ playback: Playback) {
        let other = !Track.same(playback.track, self.playback?.track)
        (self.playback, heard) = (playback, .now)
        if playback.track != nil { (lasts, visiting) = (true, playback.away != nil) }
        publish()
        if other, playback.track != nil { readRecents(after: .seconds(3)) }
    }

    /// Takes the song of another device off the board, since the listener signed out of the account it came by.
    func partFromDevices() {
        guard visiting else { return }
        lasts = false
        publish()
    }

    /// Takes in the start page of the shown account. Without quick picks the first shelf with something to play
    /// stands in for them, but not the one of what was played last.
    func follow(_ feed: HomeFeed) {
        guard !feed.picking else { return }
        var found = feed.quickPicks.filter { TileName($0) != nil }
        if found.isEmpty {
            found = feed.shelves.lazy.filter { $0.more != .recents }.map { $0.items.filter { TileName($0) != nil } }
                .first { $0.count >= 4 } ?? []
        }
        (picks, knows.picks) = (found, true)
        publish()
    }

    /// Reads the songs played last. One joins them a moment after it starts.
    func readRecents(after delay: Duration = .zero) {
        reading?.cancel()
        guard let core, let slug else { return }
        reading = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let plays = (try? await core.keptRecents(provider: slug))?.plays ?? []
            guard !Task.isCancelled, slug == self.slug else { return }
            recents = plays.map(\.track).filter(\.playable)
            knows.recents = true
            publish()
        }
    }

    /// What the song came out on, which has one cover for all its songs.
    private static func record(_ track: Track) -> String {
        track.albumId ?? (track.album.isEmpty ? nil : "\(track.album)\n\(track.artists)") ?? track.cover ?? track.id
    }

    /// The last songs, one of each record, since the widgets show little more than their covers. The record that
    /// plays has the large cover already.
    private func tilesPlayed() async -> [WidgetBoard.Tile] {
        // After a start of the app only the board knows the song.
        let song = playback?.track ?? recents.first { TileName(.track(track: $0))?.text == board.song?.id }
        var seen = Set(song.map { [Self.record($0)] } ?? [])
        let songs = recents.filter { seen.insert(Self.record($0)).inserted }
        return await tiles(songs.prefix(Self.most).map { .track(track: $0) })
    }

    /// Writes the board down once the covers on it are there. What changes meanwhile goes into another one.
    func publish() {
        again = true
        guard told, writing == nil else { return }
        writing = Task {
            while again {
                again = false
                let next = await draw()
                // What came in meanwhile may belong to another song or account than the rest.
                guard !again, next != board else { continue }
                do {
                    try WidgetShelf.write(next)
                    board = next
                    WidgetCenter.shared.reloadAllTimelines()
                } catch {
                    NSLog("the widgets were not told: %@", String(describing: error))
                }
            }
            writing = nil
            clean()
        }
    }

    /// The song on the widgets.
    var song: WidgetBoard.Song? { board.song }

    /// What the widgets call the tile of that id.
    func title(of tile: String) -> String? {
        tile == song?.id ? song?.title : (board.recents + board.picks).first { $0.id == tile }?.title
    }

    /// Returns once the widgets have all that is known now.
    func settle() async { await writing?.value }

    private func draw() async -> WidgetBoard {
        var next = board
        next.song = await song()
        if knows.recents {
            next.recents = await tilesPlayed()
        }
        if knows.picks {
            next.picks = await tiles(Array(picks.prefix(Self.most)))
        }
        return next
    }

    private func song() async -> WidgetBoard.Song? {
        guard let playback, let track = playback.track, track.provider == slug || playback.away != nil else {
            // A queue that is gone, as after a start of the app, leaves the song there to be played again.
            guard lasts, var last = board.song, TileName(last.id)?.provider == slug else { return nil }
            if last.playing { (last.playing, last.began, last.position) = (false, .distantPast, 0) }
            last.device = nil
            return last
        }
        let position = TimeInterval(playback.positionMs) / 1000
        let playing = playback.status == .playing || playback.status == .loading
        let id = TileName(.track(track: track))?.text ?? ""
        var began = heard.addingTimeInterval(-position)
        if let before = board.song, before.playing == playing, before.id == id,
            abs(before.began.timeIntervalSince(began)) < Self.slack
        {
            began = before.began
        }
        let face = await largeCover(track.cover, of: track.provider)
        return WidgetBoard.Song(
            id: id, title: track.name, artists: track.artists, device: playback.away?.name, explicit: track.explicit,
            cover: face?.file, tint: face?.tint, playing: playing, began: playing ? began : .distantPast,
            position: playing ? 0 : position, duration: TimeInterval(playback.durationMs) / 1000)
    }

    private func tiles(_ items: [Item]) async -> [WidgetBoard.Tile] {
        await withTaskGroup(of: (Int, WidgetBoard.Tile?).self) { group in
            for (index, item) in items.enumerated() {
                group.addTask { (index, await self.tile(item)) }
            }
            var found = [WidgetBoard.Tile?](repeating: nil, count: items.count)
            for await (index, tile) in group { found[index] = tile }
            return found.compactMap { $0 }
        }
    }

    private func tile(_ item: Item) async -> WidgetBoard.Tile? {
        guard let name = TileName(item) else { return nil }
        let (detail, address, explicit): (String, String?, Bool) = switch item {
        case .track(let track): (track.artists, track.cover, track.explicit)
        case .album(let album): (album.artists, album.cover, album.explicit)
        case .playlist(let playlist): (playlist.maker.isEmpty ? Words.kindPlaylist : playlist.maker, playlist.cover, false)
        case .artist(let artist): (Words.kindArtist, artist.cover, false)
        case .station(let station): (Words.kindProviderStation, station.cover, false)
        case .genre, .account: ("", nil, false)
        }
        let face = await cover(address, side: Self.sides.tile)
        return WidgetBoard.Tile(
            id: name.text, title: item.name, detail: detail, explicit: explicit, cover: face?.file,
            round: name.kind == "artist")
    }

    /// The cover in the largest size the service has, or as it is at `address` when that one does not come.
    private func largeCover(_ address: String?, of provider: String) async -> (file: String, tint: WidgetBoard.Hue?)? {
        let large = address.flatMap { core?.coverLarge(provider: provider, cover: $0) }
        if let face = await cover(large, side: Self.sides.song, tinted: true) { return face }
        return await cover(address, side: Self.sides.song, tinted: true)
    }

    /// The file of the cover at `address`, made on the first call for it, and its hue if `tinted` asks for that.
    private func cover(_ address: String?, side: CGFloat, tinted: Bool = false) async -> (file: String, tint: WidgetBoard.Hue?)? {
        guard let address, let folder = WidgetShelf.folder else { return nil }
        let digest = SHA256.hash(data: Data(coverKey(address: address).utf8)).prefix(12)
        let file = digest.map { String(format: "%02x", $0) }.joined() + "-\(Int(side)).jpg"
        let place = folder.appendingPathComponent(file)
        let adaptive = Appearance.shared.adaptive
        if FileManager.default.fileExists(atPath: place.path) {
            if !tinted { return (file, nil) }
            if let known = tints[file] { return (file, adaptive ? known : nil) }
        }
        guard let image = await image(address) else { return nil }
        let tint = await Task.detached { () -> WidgetBoard.Hue?? in
            let part = min(1, side / max(image.size.width, image.size.height, 1))
            let size = CGSize(width: image.size.width * part, height: image.size.height * part)
            guard let small = image.preparingThumbnail(of: size), let data = small.jpegData(compressionQuality: 0.85)
            else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard (try? data.write(to: place, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
            else { return nil }
            return .some(!tinted ? nil : Palette.of(small).tint.map { .init(hue: $0.hue, saturation: $0.saturation) })
        }.value
        guard let tint else { return nil }
        if tinted { tints[file] = tint }
        return (file, adaptive ? tint : nil)
    }

    private func image(_ address: String) async -> UIImage? {
        await withTaskGroup(of: UIImage?.self) { group in
            group.addTask { await ImageStore.shared.image(for: address) }
            group.addTask {
                try? await Task.sleep(for: Self.patience)
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// Deletes the covers no widget shows any longer. The ones of the last hour stay, since a widget may still
    /// be drawn from the board before this one.
    private func clean() {
        guard let folder = WidgetShelf.folder else { return }
        let used = Set((board.recents + board.picks).compactMap(\.cover) + [board.song?.cover].compactMap { $0 })
        Task.detached(priority: .utility) {
            let old = Date(timeIntervalSinceNow: -3600)
            let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
            for file in files ?? [] where file.pathExtension == "jpg" && !used.contains(file.lastPathComponent) {
                let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if written ?? old <= old { try? FileManager.default.removeItem(at: file) }
            }
        }
    }
}

/// How a tile names what it plays, for as long as that exists.
struct TileName: Equatable {
    /// `track` for a song and what `Offer` calls the rest.
    let kind: String
    let provider: String
    let id: String

    init?(_ text: String) {
        guard let parts = try? JSONDecoder().decode([String].self, from: Data(text.utf8)), parts.count == 3 else { return nil }
        (kind, provider, id) = (parts[0], parts[1], parts[2])
    }

    /// Nil for what cannot be played by itself.
    init?(_ item: Item) {
        let (kind, id): (String, String) = switch item {
        case .track(let track): (track.playable ? "track" : "", track.id)
        case .album(let album): ("album", album.id)
        case .playlist(let playlist): ("playlist", playlist.id)
        case .artist(let artist): ("artist", artist.id)
        case .station(let station): ("station", station.id)
        case .genre, .account: ("", "")
        }
        guard !kind.isEmpty else { return nil }
        (self.kind, provider, self.id) = (kind, item.provider, id)
    }

    var text: String {
        (try? JSONEncoder().encode([kind, provider, id])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

extension AppModel {
    /// Has the buttons of the widgets act on this app.
    func answerWidgets() {
        WidgetActions.play = { [weak self] in await self?.play(tile: $0) }
        WidgetActions.toggle = { [weak self] in
            guard let self else { return }
            guard player.track != nil else {
                if let song = widgets.song { await play(tile: song.id) }
                return
            }
            if player.away == nil {
                player.toggle()
            } else {
                // The app may have slept since the other device was last heard of, so what the widget shows counts.
                let plays = widgets.song.map { $0.playing && ($0.ends ?? .distantFuture) > .now } ?? false
                if plays { player.pause() } else { player.resume() }
                own.linger()
            }
            await widgets.settle()
        }
    }

    /// Plays what a tile names on the account it belongs to and returns once it sounds. When it does not, the
    /// app says why the next time it is open.
    private func play(tile: String) async {
        guard let name = TileName(tile) else { return }
        let title = widgets.title(of: tile) ?? Words.thisSong
        guard accounts.contains(where: { $0.slug == name.provider }) else {
            return offerSignIn(Words.signInAgain(name: title), slug: name.provider)
        }
        if name.provider != active?.slug { activeSlug = name.provider }
        if let offer = Offer(identifier: tile, name: title) {
            await player.start(offer.origin, of: offer.provider)
        } else if name.kind == "track" {
            await player.start(track: name.id, of: name.provider)
        }
        await widgets.settle()
    }
}
