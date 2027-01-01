import SwiftUI

/// One of the lists the library tab leads to.
enum LibraryShelf: String, Hashable, CaseIterable {
    case playlists, albums, songs, artists
    /// The liked songs of a library that holds more than those.
    case favorites

    var title: String {
        switch self {
        case .playlists: Words.navPlaylists
        case .albums: Words.navAlbums
        case .songs: Words.navSongs
        case .artists: Words.navArtists
        case .favorites: Words.libraryLikedSongs
        }
    }

    var icon: String {
        switch self {
        case .playlists: "list-music"
        case .albums: "disc-3"
        case .songs: "music"
        case .artists: "user-round"
        case .favorites: "heart"
        }
    }

    /// The order the list is in until the listener picks another.
    var standard: Sorting {
        switch self {
        case .playlists: Sorting(field: .modified, descending: true)
        case .favorites: Sorting(field: .dateLiked, descending: true)
        case .albums, .songs, .artists: Sorting(field: .dateAdded, descending: true)
        }
    }
}

struct LibraryPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    /// Nil until the account has told what it has.
    @State private var recent: [Album]?
    /// The session whose albums are on the page.
    @State private var shown = ""
    @RowPitch private var pitch

    var body: some View {
        TabPage(title: Words.sidebarLibrary, refresh: { await refresh() }) {
            // The account knows from the start which rows it has, so none arrives late and moves the others.
            VStack(spacing: 0) {
                ForEach(LibraryShelf.allCases.filter { app.active?.catalog == true || $0 != .favorites }, id: \.self) { shelf in
                    link(shelf.title, icon: shelf.icon, to: .library(shelf))
                }
                if app.active?.downloads == true || app.downloads.has(app.active?.slug ?? "") {
                    link(Words.settingsGroupDownloads, icon: "download", to: .downloads)
                }
                link(Words.navHistory, icon: "rotate-ccw-clock", to: .recents)
            }
            newest
        }
        .task(id: Ask(session: app.session, revision: app.catalogue.revisions[app.active?.slug ?? "", default: 0], returns: app.downloads.returns)) {
            await read()
        }
    }

    private var newest: some View {
        ZStack(alignment: .top) {
            if let recent {
                if !recent.isEmpty {
                    VStack(spacing: 12) {
                        SectionHead(Words.homeRecentlyAdded)
                        AlbumGrid(albums: recent)
                    }
                    .transition(.opacity)
                }
            } else if app.active?.authenticated == true {
                Ghosts {
                    VStack(alignment: .leading, spacing: 12) {
                        GhostHead()
                        GhostGrid()
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 26)
        .animation(.easeOut(duration: 0.25), value: recent == nil)
    }

    /// What makes the page read its albums again.
    private struct Ask: Equatable {
        let session: String
        let revision: Int
        let returns: Int
    }

    /// Reads the library again from the service, which the lists behind the page follow.
    private func refresh() async {
        guard let slug = app.active?.slug else { return }
        await app.catalogue.open(slug, refresh: true)
        await read()
    }

    private func link(_ title: String, icon: String, to route: Route) -> some View {
        Button {
            shell.go(route)
        } label: {
            HStack(spacing: 12) {
                Icon(icon, size: 21)
                    .foregroundStyle(Theme.body)
                    .frame(width: Theme.art, height: Theme.art)
                    .background(Theme.surface, in: .smooth(Radius.thumb))
                Text(title).type(.calloutMedium).foregroundStyle(Theme.body)
                Spacer()
                Icon("chevron-right", size: 16).foregroundStyle(Theme.faint)
            }
            .frame(height: pitch)
            .padding(.horizontal, Theme.gutter)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func read() async {
        let session = app.session
        if shown != session { (recent, shown) = (nil, session) }
        guard let core = app.core, let account = app.active, account.authenticated else { return }
        let newest = Arrangement(sorting: LibraryShelf.albums.standard, sieve: .open, seed: 0)
        let albums = try? await core.libraryAlbums(provider: account.slug, wanted: newest)
        guard !Task.isCancelled, session == app.session else { return }
        guard let albums else {
            // What came before stays, and the next change of the library asks again.
            if recent == nil { recent = [] }
            return
        }
        // Nothing so far is not an empty library while the first load still runs.
        if albums.rows.isEmpty, albums.state.loading { return }
        let found = Array(albums.rows.prefix(30))
        withAnimation(recent == nil ? nil : .easeOut(duration: 0.3)) { recent = found }
    }
}

/// A whole list of the library: every playlist, album, song or artist.
struct LibraryShelfPage: View {
    let shelf: LibraryShelf

    /// The rows as the core sorted and filtered them.
    private enum Rows {
        case playlists([PlaylistRow])
        case albums([Album])
        case songs([Track])
        case artists([ArtistCard])

        var isEmpty: Bool {
            switch self {
            case .playlists(let rows): rows.isEmpty
            case .albums(let rows): rows.isEmpty
            case .songs(let rows): rows.isEmpty
            case .artists(let rows): rows.isEmpty
            }
        }

        /// The positions of the rows an in-page search finds.
        func hits(for words: String, in core: Sonora, provider: String) -> [UInt32] {
            switch self {
            case .playlists(let rows): findPlaylists(rows: rows, query: words)
            case .albums(let rows): findAlbums(albums: rows, query: words)
            case .songs(let rows): core.findSongs(provider: provider, ids: rows.map(\.id), query: words)
            case .artists(let rows): findArtists(artists: rows, query: words)
            }
        }
    }

    private struct Listing {
        /// The order and the filters the rows are in.
        let wanted: Arrangement
        let rows: Rows
        /// The heading each row stands under, or nothing in an order without headings.
        var headings: [String] = []
        let state: ListState
    }

    /// What the list on the page is an answer to.
    private struct Ask: Equatable {
        let session: String
        let revision: Int
        let wanted: Arrangement
        let attempt: Int
    }

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var load: Load<Listing>
    /// The session whose list is on the page.
    @State private var shown: String
    @State private var attempt = 0
    /// Goes up with every list that lands, so an open search looks through the new one.
    @State private var turn = 0
    @State private var arranging: Arranging
    @State private var finding = Finding()

    init(shelf: LibraryShelf, app: AppModel) {
        self.shelf = shelf
        let arranging = Arranging(key: "library-" + shelf.rawValue, standard: shelf.standard)
        let last: Listing? = app.lastShown.value(of: shelf.rawValue, in: app.session)
        let kept = last.flatMap { $0.wanted.stands(for: arranging.wanted) ? $0 : nil }
        _arranging = State(initialValue: arranging)
        _load = State(initialValue: kept.map { .loaded($0) } ?? .loading)
        _shown = State(initialValue: kept == nil ? "" : app.session)
    }

    var body: some View {
        let choices = load.value.flatMap { $0.state.total > 0 ? $0.state.choices : nil }
        let revision = app.catalogue.revisions[app.active?.slug ?? "", default: 0]
        SubPage(
            title: shelf.title, finding: choices == nil ? nil : finding,
            tool: choices.map { AnyView(ArrangeButton(arranging: arranging, choices: $0)) }
        ) {
            LoadView(load: load, retry: { retry() }, waiting: { ghosts }) { listing in
                if listing.state.total == 0 {
                    VStack(spacing: 0) {
                        if shelf == .playlists { NewPlaylistRow() }
                        Notice(icon: shelf.icon, title: empty(listing.state), action: wayOn)
                            .padding(.top, shelf == .playlists ? 60 : Notice.drop)
                    }
                } else {
                    content(listing.rows, under: finding.pick(listing.headings))
                }
            }
        }
        .task(id: Ask(session: app.session, revision: revision, wanted: arranging.wanted, attempt: attempt)) {
            await read()
        }
        .task(id: "\(turn)#\(finding.words)") { await find() }
    }

    @ViewBuilder private var ghosts: some View {
        switch shelf {
        case .albums: GhostGrid().padding(.top, 6)
        case .artists: GhostRows(round: true, detailed: false)
        case .playlists, .songs, .favorites: GhostRows()
        }
    }

    /// Where an empty shelf leads. New playlists have a row of their own.
    private var wayOn: (String, () -> Void)? {
        if let account = app.active, !account.authenticated { return (Words.settingsProviderSignIn, { app.signIn(account.slug) }) }
        return shelf == .playlists ? nil : (Words.commonSearch, { app.shell.slid(to: .search) })
    }

    private func empty(_ state: ListState) -> String {
        guard app.active?.authenticated != false else { return Words.librarySignIn }
        return switch shelf {
        case .playlists: Words.libraryNoPlaylists
        case .albums: state.catalog ? Words.libraryNoCatalogAlbums : Words.libraryNoAlbums
        case .songs: state.catalog ? Words.libraryNoCatalogSongs : Words.libraryNoSongs
        case .artists: state.catalog ? Words.libraryNoCatalogArtists : Words.libraryNoArtists
        case .favorites: Words.libraryNoSongs
        }
    }

    @ViewBuilder private func content(_ rows: Rows, under headings: [String]) -> some View {
        if rows.isEmpty || finding.hits?.isEmpty == true {
            Notice(icon: "search", title: Words.libraryNoMatches).padding(.top, Notice.drop)
        } else {
            switch rows {
            case .playlists(let playlists):
                LazyVStack(spacing: 0) {
                    if finding.hits == nil { NewPlaylistRow() }
                    PlaylistRows(rows: finding.pick(playlists))
                }
            case .albums(let albums):
                AlbumGrid(albums: finding.pick(albums), headings: headings).padding(.top, 6)
            case .songs(let tracks):
                songs(finding.pick(tracks), under: headings)
            case .artists(let artists):
                LazyVStack(spacing: 0) {
                    ForEach(headed(placed(finding.pick(artists), by: \.id), under: headings)) { group in
                        GroupHead(group: group)
                        ForEach(group.rows) { placed in
                            let artist = placed.row
                            PageLink(route: artist.route, style: RowPressStyle()) {
                                RowBody(title: artist.name, cover: artist.cover, icon: "user-round", round: true)
                            }
                            .rowActions(actions(on: artist))
                        }
                    }
                }
            }
        }
    }

    /// A favorite artist can be dropped where the list is one of favorites. A server lists every artist
    /// it has, and none of those would go.
    private func actions(on artist: ArtistCard) -> [RowAction] {
        guard load.value?.state.catalog == false, app.canLike, let page = artist.route.page,
            app.library.isSaved(.artist, id: artist.id, in: artist.provider)
        else { return [] }
        return [RowAction(title: HeartItem.words(on: true), icon: "heart-off") { app.library.toggleSaved(page) }]
    }

    /// Whether the songs are among more than the liked ones, so that a heart on a row says something.
    /// The library of a streaming service is made of the liked songs alone.
    private var marksLiked: Bool { shelf != .songs || load.value?.state.catalog == true }

    private func songs(_ tracks: [Track], under headings: [String]) -> some View {
        let origin = Origin(kind: .library, id: shelf.rawValue, name: shelf.title)
        return LazyVStack(spacing: 0) {
            SongRows(tracks: tracks, headings: headings, origin: origin, plays: finding.hits == nil, showsLiked: marksLiked) {
                // Every song of the listener's own server is too much to take along with one tap.
                if let slug = app.active?.slug, shelf == .favorites || load.value?.state.catalog == false {
                    DownloadButton(whole: .favorites(of: slug), accent: app.player.palette.accent)
                }
            }
        }
    }

    private func retry() {
        load = .loading
        Task {
            if let slug = app.active?.slug { await app.catalogue.open(slug, refresh: true) }
            attempt += 1
        }
    }

    /// Asks the core for the list as far as it is in. The page asks again with every change of the
    /// library and every change of the order.
    private func read() async {
        guard let core = app.core, let account = app.active else { return }
        let session = app.session
        let slug = account.slug
        if shown != session { (load, shown) = (.loading, session) }
        guard account.authenticated else {
            let none = Choices(
                sorts: [], duration: nil, years: nil, tracks: nil, hideExplicit: false, favorites: false, byYou: false)
            let state = ListState(total: 0, loading: false, catalog: false, choices: none)
            load = .loaded(Listing(wanted: arranging.wanted, rows: .songs([]), state: state))
            return
        }
        let wanted = arranging.wanted
        do {
            let listing: Listing
            switch shelf {
            case .playlists:
                let list = try await core.libraryPlaylists(provider: slug, wanted: wanted)
                listing = Listing(wanted: wanted, rows: .playlists(list.rows), state: list.state)
            case .albums:
                let list = try await core.libraryAlbums(provider: slug, wanted: wanted)
                listing = Listing(wanted: wanted, rows: .albums(list.rows), headings: list.headings, state: list.state)
            case .songs:
                let list = try await core.librarySongs(provider: slug, wanted: wanted)
                listing = Listing(wanted: wanted, rows: .songs(list.rows), headings: list.headings, state: list.state)
            case .favorites:
                let list = try await core.favoriteSongs(provider: slug, wanted: wanted)
                listing = Listing(wanted: wanted, rows: .songs(list.rows), headings: list.headings, state: list.state)
            case .artists:
                let list = try await core.libraryArtists(provider: slug, wanted: wanted)
                listing = Listing(wanted: wanted, rows: .artists(list.rows), headings: list.headings, state: list.state)
            }
            await card?.rests()
            guard !Task.isCancelled, session == app.session else { return }
            // Nothing so far is not an empty library while the first load still runs.
            if listing.rows.isEmpty, listing.state.loading {
                if load.value == nil { load = .loading }
                return
            }
            withAnimation(load.value == nil ? nil : .smooth(duration: 0.35)) { load = .loaded(listing) }
            app.lastShown.keep(listing, of: shelf.rawValue, in: session)
            turn += 1
        } catch {
            guard !Task.isCancelled, session == app.session else { return }
            load = .failed(error.reason)
        }
    }

    private func find() async {
        let words = finding.words
        guard !words.isEmpty, let core = app.core, let slug = app.active?.slug, let rows = load.value?.rows else {
            finding.hits = nil
            return
        }
        let hits = await Task.detached { rows.hits(for: words, in: core, provider: slug) }.value
        if !Task.isCancelled { finding.hits = hits }
    }
}
