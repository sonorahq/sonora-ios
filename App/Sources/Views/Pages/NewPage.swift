import SwiftUI

/// New music, made of what the service has: its editors' picks with the releases of the artists the
/// listener follows over them, those releases alone, or the newest albums of the listener's own server.
struct NewPage: View {
    @Environment(AppModel.self) private var app
    @State private var load: Load<Novelty> = .loading
    /// The session the page is made for.
    @State private var shown = ""
    @State private var attempt = 0
    @State private var releases: NewReleases?
    @State private var picks: BrowseDetail?
    @State private var albums: AlbumList?

    /// How many albums of a server are shown.
    private static let most = 100

    var body: some View {
        TabPage(title: Words.navNovelty, refresh: { await read(again: true) }, tool: filter) {
            LoadView(
                load: load, retry: { attempt += 1 },
                waiting: {
                    VStack(alignment: .leading, spacing: 26) {
                        GhostShelf(head: 170)
                        GhostShelf()
                    }
                }
            ) { kind in
                switch kind {
                case .picks: if let picks { page(of: picks) }
                case .releases: if let releases { ReleaseList(releases: releases) }
                case .library: if let albums { page(of: albums) }
                }
            }
        }
        .task(id: "\(app.session)#\(attempt)") {
            // The task also runs when the page comes back from under another one.
            guard shown != app.session else { return }
            load = .loading
            await read()
        }
        .task(id: app.catalogue.revisions[app.active?.slug ?? "", default: 0]) {
            if case .loaded(.library) = load { await read() }
        }
    }

    private var filter: AnyView? {
        guard case .loaded(.releases) = load, let releases, releases.feed?.supported == true else { return nil }
        return AnyView(ReleaseFilterButton(releases: releases, side: 36))
    }

    private func page(of picks: BrowseDetail) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            let newest = (releases?.feed?.groups ?? []).flatMap(\.releases).prefix(20)
            if !newest.isEmpty {
                ShelfView(
                    title: Words.navReleases, items: newest.map { .album(album: $0) },
                    more: releases.map { .releases(provider: $0.provider) })
            } else if releases?.reads == true {
                Ghosts { GhostShelf(head: 170) }
            }
            BrowseShelves(detail: picks, provider: releases?.provider ?? "")
        }
        .animation(.smooth(duration: 0.35), value: releases?.reads)
    }

    @ViewBuilder private func page(of albums: AlbumList) -> some View {
        if albums.rows.isEmpty {
            Notice(icon: "disc-3", title: Words.genreEmpty).padding(.top, Notice.drop)
        } else {
            AlbumGrid(albums: Array(albums.rows.prefix(Self.most)), headings: Array(albums.headings.prefix(Self.most)))
        }
    }

    /// Reads the page, over the one that is there when it is read `again`.
    private func read(again: Bool = false) async {
        guard let core = app.core, let slug = app.active?.slug else { return }
        let session = app.session
        do {
            let kind = try await core.novelty(provider: slug)
            guard session == app.session else { return }
            var found: BrowseDetail?
            var newest: AlbumList?
            if kind != .library, !again || releases?.provider != slug || shown != session {
                let made = NewReleases(provider: slug, core: core)
                releases = made
                Task { await made.open() }
            } else if kind != .library {
                await releases?.step(.open)
            }
            switch kind {
            case .picks: found = try await core.browse(provider: slug, page: .picks, sink: Unheard())
            case .library:
                let wanted = Arrangement(sorting: Sorting(field: .year, descending: true), sieve: .open, seed: 0)
                newest = try await core.libraryAlbums(provider: slug, wanted: wanted)
            case .releases: break
            }
            guard session == app.session else { return }
            (picks, albums) = (found, newest)
            load = .loaded(kind)
            shown = session
        } catch {
            guard session == app.session, !Task.isCancelled else { return }
            if case .loaded = load { return }
            load = .failed(error.reason)
        }
    }
}

/// Drops the first shelves of a page that comes whole.
private final class Unheard: BrowseSink, @unchecked Sendable {
    func page(page: BrowseDetail) {}
}
