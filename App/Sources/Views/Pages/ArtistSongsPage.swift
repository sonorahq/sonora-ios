import SwiftUI

/// Every song of an artist, newest release first. The core has to read them all before it lists them, so
/// ghosts stand there until then. A page narrowed down to the listener's favorites has those at once.
struct ArtistSongsPage: View {
    let provider: String
    let id: String
    let name: String
    /// Whether the page opens with its filter for favorites on.
    let favorites: Bool

    private struct Listing {
        /// The order and the filters the songs are in.
        let wanted: Arrangement
        let songs: SongList

        /// Whether the songs are in this order and under these filters. A page made anew has another seed,
        /// which only a random order depends on.
        func answers(_ other: Arrangement) -> Bool { wanted == other || wanted.stands(for: other) }
    }

    private struct Failure {
        let reason: String?
    }

    /// What the songs on the page are an answer to.
    private struct Ask: Equatable {
        let revision: Int
        let wanted: Arrangement
        let finished: Int
        let attempt: Int
    }

    /// Whether the songs that are missing are wanted, and for which time.
    private struct Rest: Equatable {
        let wanted: Bool
        let attempt: Int
    }

    /// What stands under the last song of a list that is not whole.
    private enum Ending { case waiting, broken }

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var listing: Listing?
    /// Whether the core has yet to read the rest of the songs.
    @State private var partial: Bool
    /// Why the last read did not come through.
    @State private var failure: Failure?
    /// Goes up when the core has read every song.
    @State private var finished = 0
    /// What `finished` was when the list that landed last was asked for.
    @State private var seen = 0
    @State private var attempt = 0
    /// Goes up with every list that lands, so an open search looks through the new one.
    @State private var turn = 0
    @State private var arranging: Arranging
    @State private var finding = Finding()
    private let session: String

    init(provider: String, id: String, name: String, favorites: Bool, app: AppModel) {
        (self.provider, self.id, self.name, self.favorites) = (provider, id, name, favorites)
        session = app.session
        let arranging = Arranging(key: "artist-songs", visit: Self.filters(favorites))
        let last: Listing? = app.lastShown.value(of: "artist-songs/\(provider)/\(id)", in: app.session)
        _arranging = State(initialValue: arranging)
        let kept = last.flatMap { $0.answers(arranging.wanted) ? $0 : nil }
        _listing = State(initialValue: kept)
        _partial = State(initialValue: kept?.songs.state.loading ?? false)
    }

    /// The filters the page opens with.
    private static func filters(_ favorites: Bool) -> Sieve {
        var sieve = Sieve.open
        sieve.favorites = favorites
        return sieve
    }

    private var ending: Ending? {
        // The list is still in the order or under the filters it had before.
        if failure != nil, listing?.answers(arranging.wanted) != true { return .broken }
        // The favorites are all there from the start, so a list of those waits for nothing.
        guard partial, !arranging.sieve.favorites else { return nil }
        return failure == nil ? .waiting : .broken
    }

    private var load: Load<Listing> {
        let empty = (listing?.songs.state.total ?? 0) == 0
        if empty, let failure { return .failed(failure.reason) }
        guard let listing, !empty || ending == nil else { return .loading }
        return .loaded(listing)
    }

    /// What the list can be sorted and filtered by, or nil for one without songs.
    private var choices: Choices? {
        listing.flatMap { $0.songs.state.total > 0 ? $0.songs.state.choices : nil }
    }

    /// The list of the library whose name the page goes by, which follows the filter.
    private var shelf: LibraryShelf { arranging.sieve.favorites ? .favorites : .songs }

    var body: some View {
        let (choices, ending, hits) = (self.choices, self.ending, finding.hits)
        SubPage(
            title: shelf.title, under: name, finding: choices == nil ? nil : finding,
            tool: choices.map { AnyView(ArrangeButton(arranging: arranging, choices: $0)) }
        ) {
            LoadView(load: load, retry: retry, waiting: { GhostSongs() }) { listing in
                content(listing, hits: hits, ending: ending)
            }
        }
        .task(
            id: Ask(
                revision: app.catalogue.revisions[provider, default: 0], wanted: arranging.wanted, finished: finished,
                attempt: attempt)
        ) { await read() }
        .task(id: Rest(wanted: partial && !arranging.sieve.favorites, attempt: attempt)) { await finish() }
        .task(id: "\(turn)#\(finding.words)") { await find() }
        .onAppear { card?.returns = revisit }
    }

    @ViewBuilder private func content(_ listing: Listing, hits: [UInt32]?, ending: Ending?) -> some View {
        let tracks = finding.pick(listing.songs.rows)
        if tracks.isEmpty, ending == nil {
            empty(listing, searched: hits != nil)
        } else {
            LazyVStack(spacing: 0) {
                if !tracks.isEmpty {
                    SongRows(
                        tracks: tracks, headings: finding.pick(listing.songs.headings),
                        origin: Origin(kind: .artist, id: id, name: name), plays: hits == nil, listed: true
                    ) { EmptyView() }
                }
                switch ending {
                case .broken:
                    VStack(spacing: 12) {
                        Text(Words.troubleNotLoaded).type(.footnote).foregroundStyle(Theme.muted)
                        WideButton(title: Words.troubleRetry, action: retry)
                    }
                    .padding(.top, 16)
                case .waiting, nil: EmptyView()
                }
            }
        }
    }

    private func empty(_ listing: Listing, searched: Bool) -> some View {
        let liked = !searched && listing.wanted.sieve == Self.filters(true)
        let title = liked ? Words.libraryNoSongs : listing.songs.state.total == 0 ? Words.libraryNoCatalogSongs : Words.libraryNoMatches
        return Notice(icon: liked ? "heart" : "search", title: title).padding(.top, Notice.drop)
    }

    private func retry() {
        (failure, seen) = (nil, finished)
        attempt += 1
    }

    /// Opens the page again as it was asked for, whatever filters it was closed with.
    private func revisit() {
        arranging.visit(Self.filters(favorites))
        if listing?.answers(arranging.wanted) != true { listing = nil }
        retry()
    }

    /// Asks the core for the songs as far as it has them. The page asks again with every change of the
    /// library, which may be a favorite, and every change of the order.
    private func read() async {
        guard let core = app.core else { return }
        let (wanted, finished) = (arranging.wanted, self.finished)
        do {
            let songs = try await core.artistSongs(provider: provider, id: id, wanted: wanted)
            await card?.rests()
            guard !Task.isCancelled else { return }
            if !partial || !songs.state.loading { failure = nil }
            partial = songs.state.loading
            // The core had them all and has let go of them since, which another try mends.
            if partial, finished != seen { failure = Failure(reason: nil) }
            seen = finished
            // It holds the songs of a few artists only. A whole list on the page stays until it has them again.
            if partial, let listing, listing.answers(wanted), !listing.songs.state.loading { return }
            let new = Listing(wanted: wanted, songs: songs)
            withAnimation(listing == nil ? nil : .smooth(duration: 0.35)) { listing = new }
            app.lastShown.keep(new, of: "artist-songs/\(provider)/\(id)", in: session)
            turn += 1
        } catch {
            await card?.rests()
            if !Task.isCancelled { failure = Failure(reason: error.reason) }
        }
    }

    /// Reads the songs the core does not have yet, which can take a request for every album.
    private func finish() async {
        guard partial, !arranging.sieve.favorites, let core = app.core else { return }
        failure = nil
        do {
            try await core.finishArtistSongs(provider: provider, id: id)
            if !Task.isCancelled { finished += 1 }
        } catch {
            await card?.rests()
            if !Task.isCancelled { failure = Failure(reason: error.reason) }
        }
    }

    private func find() async {
        let words = finding.words
        guard !words.isEmpty, let core = app.core, let rows = listing?.songs.rows else {
            finding.hits = nil
            return
        }
        let provider = self.provider
        let hits = await Task.detached { core.findSongs(provider: provider, ids: rows.map(\.id), query: words) }.value
        if !Task.isCancelled { finding.hits = hits }
    }
}
