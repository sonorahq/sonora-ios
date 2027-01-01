import SwiftUI

/// How many songs and how long, for the line under a page's name.
private func tally(_ tracks: [Track]) -> [String] {
    guard !tracks.isEmpty else { return [] }
    // A server can name any length, and a sum that does not fit would end the app.
    let total = tracks.reduce(UInt64(0)) { total, track in
        let (sum, overflows) = total.addingReportingOverflow(track.durationMs)
        return overflows ? .max : sum
    }
    let count = Words.countSongs(tracks.count)
    return total > 0 ? [count, runtime(total)] : [count]
}

/// During the first opening DetailPage holds the list back and only the heading changes. After that a
/// response waits out a drag, including a dismissal the listener can still turn back.
@MainActor
func canShowDetail(on card: PageCard?) async -> Bool {
    guard !Task.isCancelled else { return false }
    if let card, card.near || card.leaving { await card.rests() }
    return !Task.isCancelled && card?.leaving != true
}

struct AlbumPage: View {
    let provider: String
    let id: String
    let name: String
    let cover: String?

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @ScaledMetric(relativeTo: .callout) private var line: CGFloat = 54
    @State private var load: Load<AlbumDetail> = .loading
    @State private var more: AlbumMore?
    @State private var attempt = 0
    private let last: Album?

    init(provider: String, id: String, name: String, cover: String?, app: AppModel) {
        (self.provider, self.id, self.name, self.cover) = (provider, id, name, cover)
        last = app.lastShown.value(of: "album/\(provider)/\(id)", in: app.session)
    }

    var body: some View {
        let album = load.value?.album ?? last
        let tracks = load.value?.tracks ?? []
        // Read here, since what only the lazy list reads does not draw it anew.
        let more = more
        DetailPage(
            title: name.isEmpty ? album?.name ?? "" : name, cover: album?.cover ?? cover, opened: cover, numbered: true,
            waits: load.waits, who: album?.artists ?? "", makers: album?.artistRefs.routes(on: provider) ?? [],
            facts: album.map { [$0.kindName] + ($0.year > 0 ? [String($0.year)] : []) + tally(tracks) } ?? [],
            tracks: tracks, origin: Origin(kind: .album, id: id, name: album?.name ?? name), saved: (.album, id, provider)
        ) {
            LoadView(load: load, retry: { attempt += 1 }, waiting: { GhostNumbers() }) { detail in
                Gradual(steps: min(6, (detail.tracks.count + 1) / 2)) { step in
                    songs(detail, more: more, upTo: step == .max ? .max : step * 2)
                }
            }
        }
        .task(id: attempt) { await read() }
    }

    /// The first `count` songs, with room for as many more as the waiting page had.
    private func songs(_ detail: AlbumDetail, more: AlbumMore?, upTo count: Int) -> some View {
        let origin = Origin(kind: .album, id: id, name: detail.album.name)
        let discs = Set(detail.tracks.map(\.discNumber)).count > 1
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(detail.tracks.prefix(count).enumerated()), id: \.offset) { index, track in
                let opens = index == 0 || discs && detail.tracks[index - 1].discNumber != track.discNumber
                if discs, opens {
                    Text(Words.albumDisc(number: max(1, track.discNumber)))
                        .type(.footnoteSemi)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                }
                TrackRow(
                    track: track, queue: detail.tracks, index: index,
                    look: .number(track.trackNumber > 0 ? Int(track.trackNumber) : index + 1), origin: origin,
                    showsArtist: !track.artists.isEmpty && track.artists != detail.album.artists, ruled: !opens)
            }
            if count < .max { Color.clear.frame(height: CGFloat(max(0, 9 - count)) * max(54, line)) }
            if count == .max, let rights = detail.album.rights {
                Text(rights)
                    .type(.footnote)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 12)
            }
            if count == .max, let more, !more.versions.isEmpty {
                ShelfView(title: Words.albumVersions, items: more.versions.map { .album(album: $0) }, versions: true)
                    .padding(.top, 30)
            }
            if count == .max, let more, !more.alsoLike.isEmpty {
                let own = more.alsoLike.allSatisfy { $0.artists == detail.album.artists || $0.artists.isEmpty }
                ShelfView(
                    title: own ? Words.albumMoreBy(artist: detail.album.artists) : Words.albumAlsoLike,
                    items: more.alsoLike.map { .album(album: $0) }, credits: !own
                )
                .padding(.top, 30)
            }
            if count == .max, let more, !more.similar.isEmpty {
                ShelfView(title: Words.albumSimilarArtists, items: more.similar.map { .artist(artist: $0) }, faces: true)
                    .padding(.top, 30)
            }
        }
    }

    /// Even a hit copies every track across the bridge. Only the heading is needed to open.
    @concurrent private static func first(_ core: Sonora, provider: String, id: String) async throws -> KeptAlbum {
        if let kept = core.keptAlbum(provider: provider, id: id) { return kept }
        try Task.checkCancellation()
        return try await KeptAlbum(detail: core.album(provider: provider, id: id), more: nil)
    }

    private func read() async {
        guard let core = app.core, more == nil else { return }
        do {
            if load.value == nil {
                load = .loading
                let session = app.session
                let album = try await Self.first(core, provider: provider, id: id)
                guard await canShowDetail(on: card) else { return }
                app.lastShown.keep(album.detail.album, of: "album/\(provider)/\(id)", in: session)
                load = .loaded(album.detail)
                more = album.more
            }
            guard more == nil, let detail = load.value else { return }
            let artist = detail.album.artistRefs.first?.id
            if let found = try? await core.albumMore(provider: provider, id: id, artistId: artist) {
                await card?.rests()
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { more = found }
            }
        } catch {
            guard !Task.isCancelled else { return }
            await card?.rests()
            if !Task.isCancelled { load = .failed(error.reason) }
        }
    }
}

struct PlaylistPage: View {
    let provider: String
    let id: String
    let name: String
    let cover: String?

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @RowPitch private var pitch
    @State private var load: Load<Playlist> = .loading
    /// The songs as far as they are read, in the order the listener wants them.
    @State private var list: SongList?
    /// Whether what is on the page was read before it opened, so the service may have changed it.
    @State private var stale = false
    /// Whether the rest of a long playlist did not come.
    @State private var broken = false
    @State private var finishing = false
    /// Whether it was deleted, after which there is nothing to read.
    @State private var gone = false
    @State private var attempt = 0
    @State private var arranging: Arranging

    /// Keep just the heading for the next opening. The core can sort and copy hundreds of songs
    /// even for a playlist in memory, so the first frame never asks for them.
    private let last: Playlist?
    private let session: String

    init(provider: String, id: String, name: String, cover: String?, app: AppModel) {
        (self.provider, self.id, self.name, self.cover) = (provider, id, name, cover)
        session = app.session
        last = app.lastShown.value(of: "playlist/\(provider)/\(id)", in: session)
        _arranging = State(initialValue: Arranging(key: "playlist-\(provider)-\(id)"))
    }

    var body: some View {
        let playlist = load.value ?? last
        // The library tells before the page is read, so the heart has its place from the start.
        let own = playlist?.owned ?? app.library.playlist(id, in: provider)?.owned ?? false
        let tracks = list?.rows ?? []
        let origin = Origin(kind: .playlist, id: id, name: playlist?.name ?? name)
        let choices = list.flatMap { $0.state.total > 0 ? $0.state.choices : nil }
        DetailPage(
            title: playlist?.name ?? name, cover: playlist?.cover ?? cover, opened: cover,
            waits: load.waits, who: playlist?.maker ?? "", makers: playlist?.makers ?? [], facts: facts(tracks),
            tracks: tracks, origin: origin,
            saved: own ? nil : (.playlist, id, provider),
            arrange: choices.map { (arranging, $0) }, hollow: list.map { $0.state.total == 0 && !$0.state.loading } ?? false,
            provider: provider
        ) {
            LoadView(load: load, retry: { attempt += 1 }, waiting: { GhostRows(timed: true) }) { _ in
                if let list {
                    Gradual(steps: 6) { step in
                        rows(list, origin: origin, upTo: step == .max ? .max : step * 2)
                    }
                } else { Ghosts { GhostRows(timed: true) } }
            }
        }
        .task(id: attempt) { await read() }
        .onAppear { card?.returns = recall }
        .onChange(of: load.value) { _, playlist in
            if let playlist { app.lastShown.keep(playlist, of: "playlist/\(provider)/\(id)", in: session) }
        }
        .onChange(of: arranging.wanted) { Task { await arrange() } }
        .onChange(of: app.library.change) { _, change in
            if let change, change.id == id, change.provider == provider { follow(change.kind) }
        }
        // The core takes in what changes about the library by itself, and the page asks for it.
        .onChange(of: app.catalogue.revisions[provider]) {
            if load.value != nil, !broken, !gone { Task { await finish() } }
        }
    }

    /// Takes in what a menu or the editor did to the playlist. The songs on the page stay until the
    /// core has the changed list, which it may have to read again.
    private func follow(_ change: LibraryModel.PlaylistChange.Kind) {
        switch change {
        case .songs: if load.value != nil { Task { await finish() } }
        case .edited(let playlist, let cover):
            guard let shown = load.value else { return }
            var edited = playlist
            // The library may list an older picture than the one the page has read.
            if !cover { edited.cover = shown.cover }
            withAnimation(.smooth(duration: 0.3)) { load = .loaded(edited) }
        case .deleted:
            gone = true
            card?.keeps = false
        }
    }

    /// Reopen with the existing rows. The new task checks the core off the main thread.
    private func recall() {
        (stale, broken) = (true, false)
        attempt += 1
    }

    /// While the songs are on their way only their number is known, not how long they are.
    private func facts(_ tracks: [Track]) -> [String] {
        let counted = list.map { $0.state.loading ? $0.state.total : 0 } ?? (load.value ?? last)?.trackCount ?? 0
        return counted > 0 ? [Words.countSongs(counted)] : tally(tracks)
    }

    /// The first `count` songs, with room for as many more as the waiting page had.
    @ViewBuilder private func rows(_ list: SongList, origin: Origin, upTo count: Int) -> some View {
        let tracks = list.rows
        LazyVStack(spacing: 0) {
            if tracks.isEmpty, !list.state.loading {
                Notice(
                    icon: list.state.total == 0 ? "list-music" : "search",
                    title: list.state.total == 0 ? Words.noSongs : Words.libraryNoMatches,
                    action: list.state.total == 0 && load.value?.owned == true
                        ? (Words.commonSearch, { app.shell.slid(to: .search) }) : nil
                )
                .padding(.top, 60)
            }
            ForEach(Array(placed(count == .max ? tracks : Array(tracks.prefix(count)), by: \.id).enumerated()), id: \.element.id) {
                index, placed in
                TrackRow(track: placed.row, queue: tracks, index: index, look: .cover(time: true), origin: origin)
            }
            if count < .max {
                Color.clear.frame(height: CGFloat(max(0, 9 - count)) * pitch)
            } else if broken {
                VStack(spacing: 12) {
                    Text(Words.troubleNotLoaded).type(.footnote).foregroundStyle(Theme.muted)
                    WideButton(title: Words.troubleRetry) { Task { await finish() } }
                }
                .padding(.top, 16)
            } else if list.state.loading {
                Waiting()
            }
        }
    }

    /// Read alongside the opening spring. Only the heading and controls can change in flight.
    private func read() async {
        guard let core = app.core else { return }
        if load.value == nil {
            load = .loading
            do {
                let wanted = arranging.wanted
                let first = try await Self.first(core, provider: provider, id: id, wanted: wanted)
                guard await canShowDetail(on: card) else { return }
                stale = first.stale
                load = .loaded(first.playlist)
                if wanted == arranging.wanted { list = first.songs }
            } catch {
                guard !Task.isCancelled else { return }
                await card?.rests()
                if !Task.isCancelled { load = .failed(error.reason) }
                return
            }
        } else if stale {
            await update(from: core, animated: false)
        }
        if list == nil { await arrange() }
        await card?.rests()
        guard !Task.isCancelled, !gone, card?.leaving != true else { return }
        if list?.state.loading == true {
            if !broken { await finish() }
        } else if stale {
            await renew()
        }
    }

    /// The kept copy already includes the arranged rows for a short playlist.
    @concurrent private static func first(_ core: Sonora, provider: String, id: String, wanted: Arrangement)
        async throws -> (playlist: Playlist, songs: SongList?, stale: Bool)
    {
        if (try? await core.recallPlaylist(provider: provider, id: id)) == true,
            let kept = await snapshot(core, provider: provider, id: id, wanted: wanted)
        {
            return (kept.playlist, kept.songs, true)
        }
        try Task.checkCancellation()
        let playlist = try await core.playlist(provider: provider, id: id).playlist
        try Task.checkCancellation()
        let songs = try? await core.playlistRows(provider: provider, id: id, wanted: wanted)
        return (playlist, songs, false)
    }

    @concurrent private static func snapshot(_ core: Sonora, provider: String, id: String, wanted: Arrangement)
        async -> KeptPlaylist?
    {
        guard !Task.isCancelled, var kept = core.keptPlaylist(provider: provider, id: id, wanted: wanted) else { return nil }
        if kept.songs == nil {
            kept.songs = try? await core.playlistRows(provider: provider, id: id, wanted: wanted)
        }
        return kept
    }

    /// Reads a playlist the page had from before again and puts in what changed. The page keeps
    /// what it has when that fails.
    private func renew() async {
        guard let core = app.core, (try? await core.renewPlaylist(provider: provider, id: id)) != nil else { return }
        stale = false
        await update(from: core, animated: true)
    }

    private func update(from core: Sonora, animated: Bool) async {
        let wanted = arranging.wanted
        guard let new = await Self.snapshot(core, provider: provider, id: id, wanted: wanted), !Task.isCancelled else { return }
        await card?.rests()
        guard !gone, !Task.isCancelled, card?.leaving != true else { return }
        if let songs = new.songs, wanted == arranging.wanted, songs != list {
            withAnimation(animated ? .smooth(duration: 0.35) : nil) { list = songs }
        }
        if new.playlist != load.value {
            withAnimation(animated ? .smooth(duration: 0.3) : nil) { load = .loaded(new.playlist) }
        }
    }

    /// Reads the rest of a long playlist, from where the last try stopped.
    private func finish() async {
        guard let core = app.core, !finishing else { return }
        (broken, finishing) = (false, true)
        do {
            try await core.finishPlaylist(provider: provider, id: id)
        } catch {
            broken = !Task.isCancelled
        }
        await arrange()
        finishing = false
    }

    private func arrange() async {
        let wanted = arranging.wanted
        guard let core = app.core,
            let rows = try? await core.playlistRows(provider: provider, id: id, wanted: wanted)
        else { return }
        await card?.rests()
        guard wanted == arranging.wanted, rows != list else { return }
        withAnimation(list == nil ? nil : .smooth(duration: 0.35)) { list = rows }
    }
}

/// Receives the parts of an artist's page that are ready before the rest.
private final class PartsSink: ArtistSink, @unchecked Sendable {
    private let deliver: @MainActor (ArtistMore) -> Void

    init(_ deliver: @escaping @MainActor (ArtistMore) -> Void) { self.deliver = deliver }

    func more(more: ArtistMore) {
        Task { @MainActor in deliver(more) }
    }
}

struct ArtistPage: View {
    let provider: String
    let id: String
    let name: String
    let cover: String?

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var load: Load<ArtistDetail> = .loading
    @State private var similar: [ArtistCard] = []
    @State private var appearsOn: [Album] = []
    @State private var playlists: [Playlist] = []
    /// Whether the whole discography is in and not only the overview.
    @State private var whole = false
    /// The releases as the core lists them, or nothing until it has the whole discography. The
    /// overview names only a part of them, which would change under the listener's eyes.
    @State private var releases: ReleasePage?
    @State private var attempt = 0

    private struct Heading {
        let name: String
        let cover: String?
        let listeners: UInt64?
    }

    private let last: Heading?

    init(provider: String, id: String, name: String, cover: String?, app: AppModel) {
        (self.provider, self.id, self.name, self.cover) = (provider, id, name, cover)
        last = app.lastShown.value(of: "artist/\(provider)/\(id)", in: app.session)
    }

    /// Whether the service counts an artist's listeners, whose line has its place from the start.
    private var counts: Bool { ["spotify", "deezer"].contains { provider.hasPrefix($0) } }

    var body: some View {
        let artist = load.value
        let top = artist?.topTracks ?? []
        let title = artist?.name ?? last?.name ?? name
        let origin = Origin(kind: .artist, id: id, name: title)
        let count = artist == nil ? last?.listeners : artist?.monthlyListeners
        // Read here, since what only the lazy list reads does not draw it anew.
        let shown = (releases: releases, appearsOn: appearsOn, playlists: playlists, similar: similar)
        let listeners = count.map { [Words.artistMonthlyListeners($0, value: $0.formatted())] }
        DetailPage(
            title: title, cover: artist?.cover ?? last?.cover ?? cover, opened: cover, artist: true,
            waits: load.waits, facts: listeners ?? (counts ? [] : nil), tracks: top, origin: origin, saved: (.artist, id, provider)
        ) {
            LoadView(
                load: load, retry: { attempt += 1 },
                waiting: {
                    VStack(alignment: .leading, spacing: 44) {
                        VStack(spacing: 14) {
                            GhostDeck(detailed: false)
                            GhostButton()
                        }
                        VStack(alignment: .leading, spacing: Releases.gap) {
                            GhostHead().frame(minHeight: Releases.head)
                            AlbumGrid(albums: [], credits: false, ghosts: Releases.few)
                        }
                    }
                }
            ) { artist in
                Gradual(steps: 3) { step in
                    LazyVStack(alignment: .leading, spacing: 30) {
                        if !artist.topTracks.isEmpty { popular(artist, origin: origin).padding(.bottom, 14) }
                        if step > 1 {
                            shelves(of: artist, shown.releases, shown.appearsOn, shown.playlists, shown.similar)
                        } else {
                            Color.clear.frame(height: 200)
                        }
                    }
                }
            }
        }
        .task(id: attempt) { await read() }
    }

    @ViewBuilder private func shelves(
        of artist: ArtistDetail, _ releases: ReleasePage?, _ appearsOn: [Album], _ playlists: [Playlist], _ similar: [ArtistCard]
    ) -> some View {
        if releases?.lists.isEmpty != true {
            Releases(page: releases) { await readOn($0) }
        }
        if !appearsOn.isEmpty {
            ShelfView(title: Words.artistAppearsOn, items: appearsOn.map { .album(album: $0) })
        }
        if !playlists.isEmpty {
            ShelfView(title: Words.navPlaylists, items: playlists.map { .playlist(playlist: $0) })
        }
        if !similar.isEmpty {
            ShelfView(title: Words.albumSimilarArtists, items: similar.map { .artist(artist: $0) }, faces: true)
        }
        if let biography = artist.biography, !biography.isEmpty { About(title: Words.artistAbout, text: biography) }
    }

    private func popular(_ artist: ArtistDetail, origin: Origin) -> some View {
        let favorites = app.favorites(of: id, in: provider)
        return VStack(alignment: .leading, spacing: 7) {
            SectionHead(title: Words.artistPopular) {
                if !favorites.isEmpty {
                    Button {
                        app.shell.go(.artistSongs(provider: provider, id: id, name: artist.name, favorites: true))
                    } label: {
                        HStack(spacing: 3) {
                            Text(Words.artistFavoriteSongsCount(favorites.count)).type(.footnoteMedium).monospacedDigit()
                            Icon("chevron-right", size: 14)
                        }
                        .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(PressStyle(scale: 0.97))
                }
            }
            Deck(items: artist.topTracks) { index, track in
                TrackRow(
                    track: track, queue: artist.topTracks, index: index, look: .cover(time: true), origin: origin,
                    showsArtist: false, swipes: false)
            }
            WideButton(title: Words.commonShowAll) {
                app.shell.go(.artistSongs(provider: provider, id: id, name: artist.name, favorites: false))
            }
            .padding(.top, 7)
        }
    }

    @concurrent private static func first(_ core: Sonora, provider: String, id: String) async throws -> KeptArtist {
        if var kept = core.keptArtist(provider: provider, id: id) {
            if let more = kept.more { kept.detail.take(more) }
            return kept
        }
        try Task.checkCancellation()
        return try await KeptArtist(detail: core.artist(provider: provider, id: id), more: nil, releases: nil)
    }

    private func read() async {
        guard let core = app.core else { return }
        do {
            if load.value == nil {
                load = .loading
                let session = app.session
                let first = try await Self.first(core, provider: provider, id: id)
                guard await canShowDetail(on: card) else { return }
                let artist = first.detail
                let heading = Heading(name: artist.name, cover: artist.cover, listeners: artist.monthlyListeners)
                app.lastShown.keep(heading, of: "artist/\(provider)/\(id)", in: session)
                load = .loaded(artist)
                if let more = first.more {
                    similar = more.similar
                    appearsOn = more.appearsOn
                    playlists = more.playlists
                    whole = true
                }
                releases = first.releases
            }
            if whole {
                if releases == nil { await readOn(.all) }
                return
            }
            guard let artist = load.value else { return }
            let sink = PartsSink { part in
                Task {
                    await card?.rests()
                    if !whole { take(part) }
                    if let page = part.releases { show(page) }
                }
            }
            guard
                let more = try? await core.artistMore(
                    provider: provider, id: id, known: artist.topTracks.map(\.id), albumId: artist.albums.first?.id,
                    sink: sink)
            else {
                if !Task.isCancelled, releases == nil { show(.nothing) }
                return
            }
            await card?.rests()
            guard !Task.isCancelled else { return }
            take(more)
            whole = true
        } catch {
            guard !Task.isCancelled else { return }
            await card?.rests()
            if !Task.isCancelled { load = .failed(error.reason) }
        }
    }

    /// Puts what came on the page. A list that came back empty leaves the one that is there.
    private func take(_ more: ArtistMore) {
        guard var artist = load.value else { return }
        artist.take(more)
        withAnimation(.easeOut(duration: 0.3)) {
            load = .loaded(artist)
            if !more.similar.isEmpty { similar = more.similar }
            if !more.appearsOn.isEmpty { appearsOn = more.appearsOn }
            if !more.playlists.isEmpty { playlists = more.playlists }
        }
    }

    private func show(_ page: ReleasePage) {
        withAnimation(.easeOut(duration: 0.3)) { releases = page }
    }

    /// Has the core read whatever keeps a list of the releases from showing more.
    private func readOn(_ kind: DiscographyKind) async {
        guard let core = app.core else { return }
        let page = try? await core.growReleases(provider: provider, id: id, kind: kind)
        await card?.rests()
        guard !Task.isCancelled else { return }
        show(page ?? releases?.ended ?? .nothing)
    }
}

extension ArtistDetail {
    /// Puts the songs that came after the overview in the place of its own.
    fileprivate mutating func take(_ more: ArtistMore) {
        if !more.topTracks.isEmpty { topTracks = more.topTracks }
    }
}

extension ReleasePage {
    fileprivate static let nothing = ReleasePage(albums: [], lists: [], settled: 0, more: false)

    /// The same releases with nothing left to wait for.
    fileprivate var ended: ReleasePage {
        var page = self
        for index in page.lists.indices { page.lists[index].whole = true }
        return page
    }
}

/// An artist's releases in two columns, with the lists to pick from on the line of the heading. The
/// core says what each list shows. What may still change has a skeleton in its place.
private struct Releases: View {
    let page: ReleasePage?
    /// Asks for more of a list than the page has.
    let readOn: (DiscographyKind) async -> Void

    /// How many releases a list shows until all of it is asked for.
    static let few = 8
    static let gap: CGFloat = 14
    /// The height of the switch between the lists, which the heading keeps before that is there.
    static let head: CGFloat = 34

    @State private var kind = DiscographyKind.all
    @State private var shown = Releases.few

    /// What a read of the first releases starts over for.
    private struct Want: Hashable {
        let kind: DiscographyKind
        let after: Int
    }

    var body: some View {
        let lists = page?.lists ?? []
        let list = lists.first { $0.kind == kind } ?? lists.first
        let (count, whole) = (list?.seats.count ?? 0, list?.whole ?? false)
        let albums = (list?.seats ?? []).prefix(shown).compactMap { seat in page?.albums[Int(seat)] }
        // One more than is shown tells whether there is a rest to ask for.
        let want = list.flatMap { !whole && count <= Self.few ? Want(kind: $0.kind, after: count) : nil }
        VStack(alignment: .leading, spacing: Self.gap) {
            // With large text or on a small phone the kinds go under the heading.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    segments(lists.map(\.kind))
                }
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    ScrollView(.horizontal) { segments(lists.map(\.kind)) }.scrollIndicators(.hidden)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Theme.gutter)
            AlbumGrid(albums: albums, credits: false, ghosts: whole ? 0 : max(0, Self.few - count))
            if count > shown {
                WideButton(title: Words.commonShowAll) { withAnimation(.smooth(duration: 0.35)) { shown = .max } }
            } else if let list, !whole, count > Self.few {
                // The list asks for more once its end comes in sight.
                LazyVStack { Waiting().task(id: Want(kind: list.kind, after: count)) { await readOn(list.kind) } }
            }
        }
        .task(id: want) { if let want { await readOn(want.kind) } }
    }

    private var heading: some View {
        Text(Words.artistReleases)
            .type(.title3)
            .foregroundStyle(Theme.title)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
            .frame(minHeight: Self.head)
    }

    @ViewBuilder private func segments(_ kinds: [DiscographyKind]) -> some View {
        if kinds.count > 2 {
            Segments(items: kinds.map(\.name), selected: kinds.firstIndex(of: kind) ?? 0) { index in
                withAnimation(.smooth(duration: 0.35)) {
                    kind = kinds[index]
                    shown = Self.few
                }
            }
        }
    }
}

extension DiscographyKind {
    fileprivate var name: String {
        switch self {
        case .all: Words.artistFilterAll
        case .singles: Words.artistFilterSingles
        case .albums: Words.navAlbums
        case .eps: Words.artistFilterEps
        }
    }
}

/// Albums two to a line.
struct AlbumGrid: View {
    let albums: [Album]
    /// The heading each album stands under, or nothing for a grid without headings.
    var headings: [String] = []
    /// Whether an album says who made it, which a page that is all one artist's leaves out.
    var credits = true
    /// How many places after the albums wait for one, in a grid that fills up from the top. Nil for a
    /// grid that never waits, whose albums come and go one by one.
    var ghosts: Int?

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: credits ? 18 : 14) {
            if let ghosts {
                // A place keeps its cell, in which the album fades in over the skeleton as that goes.
                ForEach(0..<albums.count + ghosts, id: \.self) { place in
                    ZStack(alignment: .top) {
                        if place < albums.count {
                            link(albums[place]).id(albums[place].id).transition(.opacity)
                        } else {
                            Ghosts { GhostCard(index: place, detailed: credits) }.transition(.opacity)
                        }
                    }
                }
            } else {
                ForEach(headed(albums, under: headings)) { group in
                    Section {
                        ForEach(group.rows, id: \.id) { album in
                            link(album).transition(.scale(scale: 0.92).combined(with: .opacity))
                        }
                    } header: {
                        if let title = group.title {
                            // The grid keeps the gutter already.
                            SectionHead(title)
                                .padding(.horizontal, -Theme.gutter)
                                .padding(.top, group.start == 0 ? 0 : 12)
                                .padding(.bottom, -6)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
    }

    private func link(_ album: Album) -> some View {
        PageLink(route: album.route) {
            Card(title: album.name, detail: credits ? album.detail : "", cover: album.cover)
        }
    }
}

/// A small switch between a few words. The lit capsule slides to the one that is tapped or that a
/// finger slides to.
struct Segments: View {
    let items: [String]
    let selected: Int
    let pick: (Int) -> Void

    @Namespace private var space
    @State private var places: [Int: CGFloat] = [:]
    @State private var grabbed: Int?

    /// Lights the word nearest to a finger that slides from the one it started on.
    private func slide(by distance: CGFloat) {
        guard let grabbed, let start = places[grabbed] else { return }
        let nearest = places.min { abs($0.value - start - distance) < abs($1.value - start - distance) }
        guard let nearest, nearest.key != selected else { return }
        Haptic.tick()
        pick(nearest.key)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let on = index == selected
                Button {
                    guard !on else { return }
                    Haptic.tick()
                    pick(index)
                } label: {
                    Text(item)
                        .type(.footnoteMedium)
                        .foregroundStyle(on ? Theme.title : Theme.ink.opacity(0.62))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background {
                            if on {
                                Capsule().fill(Theme.ink.opacity(0.15)).matchedGeometryEffect(id: "on", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("segments")).midX } action: { middle in
                    places[index] = middle
                }
            }
        }
        .coordinateSpace(.named("segments"))
        .gesture(
            AxisPan(
                way: .sideways, began: { grabbed = selected }, moved: { slide(by: $0) }, ended: { _, _ in grabbed = nil })
        )
        .padding(3)
        .ground(in: Capsule())
        .fixedSize()
        .animation(.spring(duration: 0.35, bounce: 0.18), value: selected)
    }
}

/// An artist's biography or what an account wrote about itself, a few lines of it until it is tapped.
struct About: View {
    var title: String?
    let text: String

    @State private var whole = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SectionHead(title) }
            Button {
                withAnimation(.smooth(duration: 0.35)) { whole.toggle() }
            } label: {
                Text(text)
                    .type(.subhead)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(whole ? nil : 5)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.gutter)
        }
    }
}
