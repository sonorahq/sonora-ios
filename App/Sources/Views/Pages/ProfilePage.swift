import SwiftUI

/// The page of an account, the listener's own or anyone else's: who it is, what it wrote about itself
/// and what it shows to everyone.
struct ProfilePage: View {
    let name: String
    let cover: String?

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var profile: ProfileModel
    @State private var attempt = 0

    init(provider: String, id: String, name: String, cover: String?, app: AppModel) {
        (self.name, self.cover) = (name, cover)
        _profile = State(initialValue: ProfileModel(provider: provider, id: id, app: app))
    }

    var body: some View {
        let account = profile.detail?.account
        DetailPage(
            title: account?.name ?? name, cover: account?.cover ?? cover, opened: cover, artist: true,
            waits: profile.load.waits, tracks: [], provider: profile.provider, profile: profile
        ) {
            LoadView(load: profile.load, retry: { attempt += 1 }, waiting: { ghosts }) { detail in
                Gradual(steps: 3) { step in
                    ProfileBody(detail: detail, upTo: step == .max ? .max : step * 2)
                }
            }
        }
        .task(id: attempt) { await profile.read(on: card) }
        .onAppear { card?.returns = { attempt += 1 } }
        .onChange(of: app.catalogue.revisions[profile.provider]) { Task { await profile.follow() } }
    }

    private var ghosts: some View {
        VStack(alignment: .leading, spacing: 30) {
            GhostShelf()
            GhostShelf(head: 170)
        }
    }
}

/// What stands under the top of an account's page.
private struct ProfileBody: View {
    let detail: ProfileDetail
    /// How many shelves are in so far.
    let upTo: Int

    /// The most shelves that show all they hold at once, as the desktop does with a sparse page.
    private static let sparse = 2

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 30) {
            if let about = detail.about, !about.isEmpty { About(text: about) }
            ForEach(Array(detail.shelves.prefix(upTo).enumerated()), id: \.element.title) { _, shelf in
                ProfileShelf(shelf: shelf, account: detail.account, whole: detail.shelves.count <= Self.sparse)
            }
            if detail.shelves.isEmpty {
                Notice(icon: "user-round", title: detail.own ? Words.userEmptyOwn : Words.userEmpty)
                    .padding(.top, 40)
            }
        }
    }
}

/// One shelf of an account: songs as rows, anything else as cards.
private struct ProfileShelf: View {
    let shelf: Shelf
    let account: AccountCard
    /// Whether the page has room for all of it.
    let whole: Bool

    /// How many cards a shelf holds before its heading opens a page of them.
    private static let long = 8

    var body: some View {
        let title = Words.translated(shelf.title)
        let more: Route? = shelf.items.count > Self.long
            ? .profileShelf(provider: account.provider, id: account.id, shelf: shelf.title, name: account.name) : nil
        if let tracks = shelf.tracks {
            VStack(alignment: .leading, spacing: 7) {
                ShelfHead(title: title, more: more)
                Deck(items: tracks) { index, track in
                    TrackRow(track: track, queue: tracks, index: index, look: .cover(time: true), swipes: false)
                }
            }
        } else if whole {
            VStack(alignment: .leading, spacing: 12) {
                SectionHead(title)
                ItemGrid(items: shelf.items)
            }
        } else {
            ShelfView(title: title, items: shelf.items, faces: shelf.items.allSatisfy(\.isRound), more: more)
        }
    }
}

/// A shelf of an account in full.
struct ProfileShelfPage: View {
    let title: String
    let name: String

    @Environment(\.card) private var card
    @State private var profile: ProfileModel
    @State private var attempt = 0

    init(provider: String, id: String, shelf: String, name: String, app: AppModel) {
        (title, self.name) = (shelf, name)
        _profile = State(initialValue: ProfileModel(provider: provider, id: id, app: app))
    }

    var body: some View {
        SubPage(title: Words.translated(title), under: name) {
            LoadView(load: profile.load, retry: { attempt += 1 }, waiting: { GhostGrid().padding(.top, 6) }) { detail in
                let shelf = detail.shelves.first { $0.title == title }
                if let tracks = shelf?.tracks {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(placed(tracks, by: \.id).enumerated()), id: \.element.id) { index, placed in
                            TrackRow(track: placed.row, queue: tracks, index: index, look: .cover(time: true))
                        }
                    }
                } else if let shelf {
                    ItemGrid(items: shelf.items).padding(.top, 6)
                } else {
                    Notice(icon: "user-round", title: Words.genreEmpty).padding(.top, Notice.drop)
                }
            }
        }
        .task(id: attempt) { await profile.read(on: card) }
        .onAppear { card?.returns = { attempt += 1 } }
    }
}

extension Shelf {
    /// Its songs, or nil for a shelf that holds anything else.
    fileprivate var tracks: [Track]? {
        let tracks = items.compactMap(\.track)
        return tracks.count == items.count ? tracks : nil
    }
}

extension Item {
    /// Whether its card is a face.
    fileprivate var isRound: Bool {
        switch self {
        case .artist, .account: true
        case .track, .album, .playlist, .genre, .station: false
        }
    }
}
