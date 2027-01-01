import Foundation
import Observation

/// What the shown account keeps: its hearts, its playlists and, on Apple Music, the library beside
/// the favorites. A list that could not be read is nil rather than empty, so a heart never claims
/// that a song is not liked when nobody knows.
@MainActor
@Observable
final class LibraryModel {
    /// Something that happened to a playlist, for the pages that show it.
    struct PlaylistChange: Equatable {
        enum Kind: Equatable {
            /// Songs came, went or moved.
            case songs
            /// Its name or its visibility changed, and its picture too when `cover` says so.
            case edited(Playlist, cover: Bool)
            case deleted
        }

        let provider: String
        let id: String
        let kind: Kind
        /// Tells two changes of the same kind apart.
        let serial: Int
    }

    /// A heart or a library mark.
    private struct Mark: Hashable {
        let kind: ItemKind
        let id: String
        var library = false
    }

    private let core: Sonora?
    @ObservationIgnored private let say: (String) -> Void

    private(set) var slug = ""
    private(set) var abilities = Abilities.none
    private(set) var liked: Set<String>? {
        didSet { heartsChanged() }
    }
    /// Called whenever a heart may look different, for the buttons the system draws.
    @ObservationIgnored var heartsChanged: () -> Void = {}
    /// Told of a playlist that is gone from the service.
    @ObservationIgnored var onDelete: (Playlist) -> Void = { _ in }
    /// The liked songs themselves, newest first where the provider says.
    private(set) var likedTracks: [Track] = []
    /// Every playlist of the account, its own and the ones it follows.
    private(set) var playlists: [Playlist]?
    private(set) var change: PlaylistChange?
    /// Goes up when a song is taken out of the plays on this phone.
    private(set) var forgotten = 0
    private var saved: [ItemKind: Set<String>] = [:]
    /// What the library holds where it is apart from the favorites.
    private var held: [ItemKind: Set<String>] = [:]
    /// What the listener last asked of the marks the provider has yet to answer for. They show it at
    /// once, whatever the lists say.
    private var wanted: [Mark: Bool] = [:] {
        didSet { heartsChanged() }
    }
    /// Counts the accounts shown, so an answer for the last one is dropped.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The last change `file` started.
    @ObservationIgnored private var filing: Task<Void, Never>?

    init(core: Sonora?, say: @escaping (String) -> Void) {
        self.core = core
        self.say = say
    }

    /// Whether hearts are shown at all, which a guest has no use for.
    var likes: Bool { abilities.playlists }

    /// Turns to another account and reads what it keeps.
    func show(_ account: Account?) {
        turn += 1
        reading?.cancel()
        reading = nil
        slug = account?.slug ?? ""
        abilities = account.flatMap { core?.abilities(provider: $0.slug) } ?? .none
        (liked, likedTracks, playlists, saved, held, wanted) = (nil, [], nil, [:], [:], [:])
        if likes { read() }
    }

    /// Reads whatever is still unknown. A read under way is waited for instead of started twice.
    @discardableResult
    func read() -> Task<Void, Never> {
        if let reading { return reading }
        let turn = turn
        let task = Task {
            async let songs: Void = readLikes(turn)
            async let pages: Void = readSaved(turn)
            async let library: Void = readLibrary(turn)
            _ = await (songs, pages, library)
            if turn == self.turn { reading = nil }
        }
        reading = task
        return task
    }

    private func readLikes(_ turn: Int) async {
        guard let core, liked == nil else { return }
        guard let tracks = try? await core.likedTracks(provider: slug), turn == self.turn else { return }
        likedTracks = tracks
        liked = Set(tracks.map(\.id))
    }

    private func readSaved(_ turn: Int) async {
        guard let core, playlists == nil || saved[.album] == nil || saved[.artist] == nil else { return }
        guard let found = try? await core.savedIds(provider: slug), turn == self.turn else { return }
        if let albums = found.albums { saved[.album] = Set(albums) }
        if let artists = found.artists { saved[.artist] = Set(artists) }
        if let lists = found.playlists {
            playlists = lists
            saved[.playlist] = Set(lists.map(\.id))
        }
    }

    private func readLibrary(_ turn: Int) async {
        guard let core, abilities.editableLibrary, held.isEmpty else { return }
        guard let ids = try? await core.libraryIds(provider: slug), turn == self.turn else { return }
        held = [.track: Set(ids.tracks), .album: Set(ids.albums)]
    }

    func isLiked(_ track: Track) -> Bool {
        track.provider == slug && (wanted[Mark(kind: .track, id: track.id)] ?? liked?.contains(track.id)) == true
    }

    func isSaved(_ kind: ItemKind, id: String, in provider: String) -> Bool {
        provider == slug && (wanted[Mark(kind: kind, id: id)] ?? saved[kind]?.contains(id)) == true
    }

    /// Flips a song's heart at once and puts it back if the provider refuses. While the likes are
    /// unknown they are read first, and a song that turns out to be liked stays so.
    func toggleLike(_ track: Track) {
        guard let core, track.provider == slug, !track.id.isEmpty else { return }
        let before = likedTracks.firstIndex { $0.id == track.id } ?? 0
        wish(
            Mark(kind: .track, id: track.id), !isLiked(track), now: { [self] in liked?.contains(track.id) },
            show: { [self] on, back in setLiked(track, on, at: back ? before : 0) },
            send: { try await core.setTrackLiked(provider: track.provider, id: track.id, liked: $0) },
            refused: { [self] in refused(track.name, $0) })
    }

    /// Keeps a page among the favorites, or a playlist in the library, or drops it.
    func toggleSaved(_ page: PageRef) {
        guard let core, page.provider == slug else { return }
        wish(
            Mark(kind: page.kind, id: page.id), !isSaved(page.kind, id: page.id, in: page.provider),
            now: { [self] in saved[page.kind].map { $0.contains(page.id) } },
            show: { [self] on, _ in set(page.id, on, in: page.kind) },
            send: { try await core.setSaved(provider: page.provider, kind: page.saved, id: page.id, saved: $0) },
            landed: { [self] keep in
                guard page.kind == .playlist else { return }
                say(keep ? Words.toastPlaylistAdded : Words.toastPlaylistRemoved)
                if !keep { playlists?.removeAll { $0.id == page.id } }
            },
            refused: { [self] in refused(page.name, $0, library: page.kind == .playlist) })
    }

    /// Shows a mark as the listener wants it and tells the provider. A mark that is flipped again
    /// meanwhile waits for the answer, and then only the last wish is sent. A refusal puts the mark
    /// back to what the provider holds.
    ///
    /// `now` answers what the lists say, or nil while they are not read. `show` changes them and
    /// learns whether that takes a wish back.
    private func wish(
        _ mark: Mark, _ on: Bool, now: @escaping () -> Bool?, show: @escaping (_ on: Bool, _ back: Bool) -> Void,
        send: @escaping (Bool) async throws -> Void, landed: @escaping (Bool) -> Void = { _ in },
        refused: @escaping (Bool) -> Void
    ) {
        Haptic.tap()
        let known = now()
        let underway = wanted.updateValue(on, forKey: mark) != nil
        if known != nil { show(on, false) }
        guard !underway else { return }
        let turn = turn
        Task {
            defer { if turn == self.turn { wanted[mark] = nil } }
            if known == nil {
                guard await knows({ now() != nil }), turn == self.turn else { return }
            }
            guard var holds = known ?? now() else { return }
            let first = holds
            while let next = wanted[mark], next != holds {
                show(next, false)
                do {
                    try await send(next)
                    guard turn == self.turn else { return }
                    holds = next
                } catch {
                    guard turn == self.turn else { return }
                    show(holds, true)
                    if wanted[mark] != holds { refused(next) }
                    return
                }
            }
            if holds != first { landed(holds) }
        }
    }

    /// Reads what is missing when `there` says it is, and tells the listener when it stays missing.
    private func knows(_ there: () -> Bool) async -> Bool {
        if there() { return true }
        let turn = turn
        await read().value
        if turn == self.turn, !there() { say(Words.libraryUnread) }
        return there()
    }

    private func set(_ id: String, _ on: Bool, in kind: ItemKind) {
        if on { saved[kind, default: []].insert(id) } else { saved[kind]?.remove(id) }
    }

    /// Marks a song and keeps the list of liked ones in step, so an artist's favorites agree with
    /// the hearts.
    private func setLiked(_ track: Track, _ on: Bool, at index: Int = 0) {
        if on { liked?.insert(track.id) } else { liked?.remove(track.id) }
        likedTracks.removeAll { $0.id == track.id }
        if on { likedTracks.insert(track, at: min(index, likedTracks.count)) }
    }

    private func refused(_ name: String, _ adding: Bool, library: Bool = false) {
        switch (library, adding) {
        case (true, true): say(Words.toastLibraryAddFailed(name: name))
        case (true, false): say(Words.toastLibraryRemoveFailed(name: name))
        case (false, true): say(Words.favoriteAddFailed(name: name))
        case (false, false): say(Words.favoriteRemoveFailed(name: name))
        }
    }

    /// Whether the library holds an item, or nil where there is no such library or it is not read.
    func holds(_ kind: ItemKind, id: String, in provider: String) -> Bool? {
        guard abilities.editableLibrary, provider == slug, let ids = held[kind] else { return nil }
        return wanted[Mark(kind: kind, id: id, library: true)] ?? ids.contains(id)
    }

    /// Puts a song or an album into the library or takes it out, which drops its heart as well.
    func toggleHeld(_ kind: ItemKind, id: String, name: String, track: Track? = nil) {
        guard let core, let present = holds(kind, id: id, in: slug) else { return }
        let slug = slug
        wish(
            Mark(kind: kind, id: id, library: true), !present, now: { [self] in held[kind]?.contains(id) },
            show: { [self] on, _ in if on { held[kind]?.insert(id) } else { held[kind]?.remove(id) } },
            send: { try await core.setInLibrary(provider: slug, kind: kind, id: id, present: $0) },
            landed: { [self] kept in
                say(kept ? Words.toastLibraryAdded : Words.toastLibraryRemovedOne(name: name))
                guard !kept else { return }
                if let track { setLiked(track, false) } else { set(id, false, in: kind) }
            },
            refused: { [self] in refused(name, $0, library: true) })
    }

    /// The playlist as the library lists it, which knows what may be done to it.
    func playlist(_ id: String, in provider: String) -> Playlist? {
        provider == slug ? playlists?.first { $0.id == id } : nil
    }

    /// The playlists songs can be added to.
    var takingSongs: [Playlist] { playlists?.filter(\.rights.songs) ?? [] }

    /// Takes over what the core's library of the account holds now. A heart on its way to the
    /// provider is ahead of it, so nothing is taken over before that has landed.
    func follow(_ provider: String, likes: Bool = false) {
        guard let core, provider == slug, self.likes, reading == nil else { return }
        let turn = turn
        Task {
            async let found = try? core.savedIds(provider: provider, fresh: false)
            async let tracks = likes ? try? core.likedTracks(provider: provider, fresh: false) : nil
            let (saves, songs) = await (found, tracks)
            guard turn == self.turn, wanted.isEmpty else { return }
            if let songs { (likedTracks, liked) = (songs, Set(songs.map(\.id))) }
            if let albums = saves?.albums { saved[.album] = Set(albums) }
            if let artists = saves?.artists { saved[.artist] = Set(artists) }
            if let lists = saves?.playlists {
                if playlists != lists { playlists = lists }
                saved[.playlist] = Set(lists.map(\.id))
            }
        }
    }

    private func report(_ playlist: Playlist, _ kind: PlaylistChange.Kind) {
        change = PlaylistChange(
            provider: playlist.provider, id: playlist.id, kind: kind, serial: (change?.serial ?? 0) + 1)
    }

    /// Runs a change to the playlists of the account `slug`, which may no longer be the shown one
    /// once it is through. Tells the listener why when it fails and answers whether it went through.
    private func write(on slug: String, _ work: (Sonora, String) async throws -> Void) async -> Bool {
        guard let core else { return false }
        do {
            try await work(core, slug)
            return true
        } catch {
            say((error as? PlaylistError)?.words ?? Words.toastPlaylistFailed)
            return false
        }
    }

    /// Makes a playlist with the songs in it and answers it.
    func create(_ name: String, with ids: [String]) async -> Playlist? {
        let turn = turn
        var made: Playlist?
        let done = await write(on: slug) { core, slug in
            made = try await core.createPlaylist(provider: slug, name: name, trackIds: ids)
        }
        guard turn == self.turn else { return nil }
        guard done, let made else { return nil }
        playlists?.insert(made, at: 0)
        set(made.id, true, in: .playlist)
        say(Words.toastPlaylistCreated)
        return made
    }

    func add(_ ids: [String], to playlist: Playlist) async -> Bool {
        guard await write(on: playlist.provider, { try await $0.addToPlaylist(provider: $1, id: playlist.id, trackIds: ids) })
        else { return false }
        recount(playlist, by: ids.count)
        report(playlist, .songs)
        redraw(playlist)
        say(Words.toastTrackAdded(name: playlist.name))
        return true
    }

    func remove(_ ids: [String], from playlist: Playlist) async -> Bool {
        guard await write(on: playlist.provider, { try await $0.removeFromPlaylist(provider: $1, id: playlist.id, trackIds: ids) })
        else { return false }
        recount(playlist, by: -ids.count)
        report(playlist, .songs)
        redraw(playlist)
        say(Words.toastTrackRemoved(name: playlist.name))
        return true
    }

    /// Puts songs into a playlist, or takes them out when `taking`, and tells in a message how it
    /// went. Each waits for the one before it, since the core turns a second change away and two at
    /// once could add a song twice.
    func file(_ addition: Addition, _ playlist: Playlist, taking: Bool) {
        let (before, turn) = (filing, turn)
        filing = Task {
            await before?.value
            let unsaved = Words.toastPlaylistFailed
            do {
                let ids = try await songs(of: addition)
                guard let core, !ids.isEmpty, turn == self.turn else { return say(unsaved) }
                if taking { return _ = await remove(ids, from: playlist) }
                // What is there already is never added twice, so not knowing it is a reason to stop.
                let held = try await core.playlistHolds(provider: addition.provider, id: playlist.id, trackIds: ids)
                guard turn == self.turn else { return say(unsaved) }
                let missing = ids.filter { !held.contains($0) }
                if missing.isEmpty { return say(Words.playlistAlready(name: playlist.name)) }
                _ = await add(missing, to: playlist)
            } catch {
                say(error.reason ?? unsaved)
            }
        }
    }

    /// The songs to add, which an album has to be asked for.
    func songs(of addition: Addition) async throws -> [String] {
        switch addition.source {
        case .tracks(let tracks): tracks
        case .album(let album): try await core?.albumTrackIds(provider: addition.provider, id: album) ?? []
        }
    }

    /// Saves what the editor changed, in the order that leaves the least behind if a step fails.
    func save(_ playlist: Playlist, _ edit: PlaylistEdit) async -> Bool {
        var next = playlist
        let owner = playlist.provider
        if edit.name != nil || edit.cover != .keep {
            let done = await write(on: owner) { core, slug in
                let edited = try await core.editPlaylist(
                    provider: slug, id: playlist.id, name: edit.name, cover: edit.cover)
                next.name = edit.name ?? next.name
                if let edited { (next.cover, next.rights.coverOff) = (edited.cover, edited.coverOff) }
            }
            guard done else { return false }
            replace(next, cover: edit.cover != .keep)
        }
        if let open = edit.open {
            let done = await write(on: owner) { try await $0.setPlaylistPublic(provider: $1, id: playlist.id, public: open) }
            guard done else { return false }
            next.public = open
            replace(next)
        }
        if let songs = edit.songs {
            let kept = Set(songs.now.map(\.id))
            let gone = songs.before.map(\.id).filter { !kept.contains($0) }
            let done = await write(on: owner) {
                try await $0.arrangePlaylist(
                    provider: $1, id: playlist.id, seen: songs.before.map(\.id), removed: gone, wanted: songs.now.map(\.id))
            }
            guard done else {
                // Some of it may have gone through, so the page reads the list again.
                report(playlist, .songs)
                return false
            }
            recount(playlist, by: songs.now.count - songs.before.count)
            report(playlist, .songs)
            redraw(playlist)
        }
        say(Words.toastPlaylistUpdated)
        return true
    }

    /// Shows a playlist as public or private at once and takes that back when it cannot be saved.
    func setPublic(_ playlist: Playlist, _ open: Bool) {
        let show = { (open: Bool) in
            var next = self.playlist(playlist.id, in: playlist.provider) ?? playlist
            next.public = open
            self.replace(next)
        }
        show(open)
        Task {
            guard await write(on: playlist.provider, { try await $0.setPlaylistPublic(provider: $1, id: playlist.id, public: open) })
            else { return show(!open) }
            say(Words.toastPlaylistVisibility)
        }
    }

    /// Takes a playlist off the list at once and puts it back when it cannot be deleted.
    func delete(_ playlist: Playlist) {
        let (turn, place) = (turn, row(of: playlist))
        if let place { playlists?.remove(at: place) }
        Task {
            guard await write(on: playlist.provider, { try await $0.deletePlaylist(provider: $1, id: playlist.id) }) else {
                if turn == self.turn, let place, let count = playlists?.count, row(of: playlist) == nil {
                    playlists?.insert(playlist, at: min(place, count))
                }
                return
            }
            if playlist.provider == slug {
                playlists?.removeAll { $0.id == playlist.id }
                set(playlist.id, false, in: .playlist)
            }
            report(playlist, .deleted)
            onDelete(playlist)
            say(Words.toastPlaylistDeleted)
        }
    }

    private func replace(_ playlist: Playlist, cover: Bool = false) {
        if let index = row(of: playlist) { playlists?[index] = playlist }
        report(playlist, .edited(playlist, cover: cover))
    }

    /// Where the shown account lists a playlist.
    private func row(of playlist: Playlist) -> Int? {
        playlists?.firstIndex { $0.id == playlist.id && $0.provider == playlist.provider }
    }

    /// Fetches the picture of a playlist whose songs have changed.
    private func redraw(_ playlist: Playlist) {
        let turn = turn
        Task {
            let (slug, id) = (playlist.provider, playlist.id)
            guard let core, let drawn = try? await core.redrawPlaylist(provider: slug, id: id), turn == self.turn,
                var row = self.playlist(id, in: slug), let cover = drawn.cover, cover != row.cover
            else { return }
            row.cover = cover
            replace(row, cover: true)
        }
    }

    /// Keeps the count on a playlist's row in step. Zero stands for a count nobody knows.
    private func recount(_ playlist: Playlist, by step: Int) {
        guard let index = row(of: playlist), let now = playlists?[index].trackCount else { return }
        if now > 0 || step > 0 { playlists?[index].trackCount = UInt32(clamping: Int(now) + step) }
    }

    func forget(_ track: Track) {
        core?.removeFromHistory(provider: track.provider, trackId: track.id)
        forgotten += 1
    }
}

/// What the editor changed about a playlist. Whatever is nil stays as it is.
struct PlaylistEdit {
    var name: String?
    var cover = CoverChange.keep
    /// Whether anybody can find it.
    var open: Bool?
    var songs: (before: [Track], now: [Track])?
}

extension Abilities {
    static let none = Abilities(
        radio: false, editableLibrary: false, playlists: false, playlistCovers: false, playlistOrder: false,
        playlistVisibility: false, follows: false)
}

extension PlaylistError {
    /// What the listener is told.
    var words: String {
        switch self {
        case .Running: Words.toastPlaylistBusy
        case .SignedOut: Words.toastPlaylistSignedOut
        case .Offline: CoreError.unreachable
        case .PictureTooLarge: Words.playlistCoverTooLarge
        case .NotAPicture: Words.playlistCoverNotAPicture
        case .Failed: Words.toastPlaylistFailed
        }
    }
}
