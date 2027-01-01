import SwiftUI

extension ShelfLink {
    /// The page behind a shelf of the account `provider`. A whole shelf is named after itself.
    func route(provider: String, name: String) -> Route {
        switch self {
        case .releases: .releases(provider: provider)
        case .picks: .browse(provider: provider, page: .picks, name: Words.navNew)
        case .recents: .recents
        case .shelf(let id): .browse(provider: provider, page: .shelf(id: id), name: name)
        }
    }
}

extension Genre {
    var route: Route { .browse(provider: provider, page: .genre(id: id, title: name), name: name) }
}

/// The heading of a shelf, which opens the page behind it where there is one.
struct ShelfHead: View {
    let title: String
    var more: Route?

    @Environment(Shell.self) private var shell

    var body: some View {
        if let more {
            Button {
                shell.go(more)
            } label: {
                HStack(spacing: 3) {
                    Text(title).type(.title3).foregroundStyle(Theme.title).lineLimit(2).multilineTextAlignment(.leading)
                    Icon("chevron-right", size: 19, weight: 2.4).foregroundStyle(Theme.muted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.gutter)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.99))
            .accessibilityAddTraits(.isHeader)
        } else {
            SectionHead(title)
        }
    }
}

/// A genre as a tile on its own ground, with the name at the foot.
struct GenreTile: View {
    let genre: Genre

    @Environment(Shell.self) private var shell

    static let height: CGFloat = 112

    var body: some View {
        Button {
            shell.go(genre.route)
        } label: {
            GenreFace(genre: genre)
                .frame(height: Self.height)
                .clipShape(.smooth(Radius.card))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.96, dim: 0.85))
    }
}

/// The ground of a genre in whatever size it is given, with the name on it. One that waits for its picture
/// stands there plain. A light takes no time, and until then the tile looks like the ghost it came for.
private struct GenreFace: View {
    let genre: Genre

    @Environment(\.displayScale) private var scale
    @State private var drawn: UIImage?

    private struct Ask: Equatable {
        let genre: Genre
        let size: CGSize
    }

    var body: some View {
        GeometryReader { box in
            let size = CGSize(width: box.size.width.rounded(), height: box.size.height.rounded())
            let picture = GenreGround.ready(genre, size) ?? drawn
            let waits = picture == nil && genre.cover == nil
            ZStack(alignment: .bottomLeading) {
                waits ? Theme.mist : Theme.surface
                if let picture {
                    Image(uiImage: picture).resizable().transition(.opacity)
                }
                Text(genre.name)
                    .type(.subheadSemi)
                    // Its ground is a dark picture in the light theme too.
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 11)
                    .opacity(waits ? 0 : 1)
            }
            .task(id: Ask(genre: genre, size: size)) {
                guard GenreGround.ready(genre, size) == nil else { return }
                let picture = await GenreGround.draw(genre, size, scale: scale)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { drawn = picture }
            }
        }
    }
}

/// Genres two to a line.
struct GenreGrid: View {
    let genres: [Genre]

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(placed(genres, by: \.id)) { GenreTile(genre: $0.row) }
        }
        .padding(.horizontal, Theme.gutter)
    }
}

/// Receives a page of shelves from the core's thread.
private final class ShelvesSink: BrowseSink, @unchecked Sendable {
    private let deliver: @MainActor (BrowseDetail) -> Void

    init(_ deliver: @escaping @MainActor (BrowseDetail) -> Void) { self.deliver = deliver }

    func page(page: BrowseDetail) {
        Task { @MainActor in deliver(page) }
    }
}

/// A page of shelves: a genre, what the editors picked, or one shelf of the home page in full.
struct BrowseView: View {
    let provider: String
    let page: BrowsePage
    let name: String

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var load: Load<BrowseDetail>
    /// Whether the whole page is in and not only its first shelves.
    @State private var whole: Bool
    @State private var attempt = 0

    /// A page that was read a short while ago is there from the first frame.
    init(provider: String, page: BrowsePage, name: String, core: Sonora?) {
        (self.provider, self.page, self.name) = (provider, page, name)
        let kept = core?.keptBrowse(provider: provider, page: page)
        _load = State(initialValue: kept.map { .loaded($0) } ?? .loading)
        _whole = State(initialValue: kept != nil)
    }

    var body: some View {
        let named = load.value?.name ?? ""
        SubPage(title: Words.translated(named.isEmpty ? name : named)) {
            LoadView(load: load, retry: { attempt += 1 }, waiting: { ghosts }) { detail in
                if detail.featured.isEmpty, detail.shelves.isEmpty {
                    if whole {
                        Notice(icon: "library-big", title: Words.genreEmpty).padding(.top, Notice.drop)
                    } else {
                        Ghosts { ghosts }
                    }
                } else {
                    BrowseShelves(detail: detail, provider: provider, whole: whole, tiles: isShelf).padding(.top, 6)
                }
            }
        }
        .task(id: attempt) { await read() }
        .onAppear { card?.returns = recall }
    }

    @ViewBuilder private var ghosts: some View {
        if isShelf {
            GhostGrid().padding(.top, 6)
        } else {
            VStack(alignment: .leading, spacing: 26) {
                GhostShelf()
                GhostShelf(head: 170)
                GhostShelf(head: 110)
            }
            .padding(.top, 6)
        }
    }

    private var isShelf: Bool {
        if case .shelf = page { return true }
        return false
    }

    /// Has a page that turned out empty read anew as it is opened again.
    private func recall() {
        guard whole, let detail = load.value, detail.featured.isEmpty, detail.shelves.isEmpty else { return }
        (load, whole) = (.loading, false)
        attempt += 1
    }

    private func read() async {
        guard let core = app.core, !whole else { return }
        if load.value == nil { load = .loading }
        let sink = ShelvesSink { detail in
            Task {
                await card?.rests()
                if !whole { load = .loaded(detail) }
            }
        }
        do {
            let detail = try await core.browse(provider: provider, page: page, sink: sink)
            await card?.rests()
            whole = true
            load = .loaded(detail)
        } catch {
            guard !Task.isCancelled else { return }
            if load.value == nil { load = .failed(error.reason) }
        }
    }
}

/// What a page of shelves shows: the cards it leads with, then one shelf under the other.
struct BrowseShelves: View {
    let detail: BrowseDetail
    let provider: String
    /// Whether nothing more is on its way.
    var whole = true
    /// Shows all of every shelf rather than a row of it.
    var tiles = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            if !detail.featured.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHead(Words.genreFeatured)
                    FeaturedRail(cards: detail.featured)
                }
            }
            ForEach(Array(detail.shelves.enumerated()), id: \.offset) { _, shelf in
                if tiles || detail.directory {
                    VStack(alignment: .leading, spacing: 12) {
                        // The page is named after its one shelf already.
                        if detail.shelves.count > 1, !shelf.title.isEmpty { SectionHead(Words.translated(shelf.title)) }
                        ItemGrid(items: shelf.items)
                    }
                } else {
                    let title = Words.translated(shelf.title)
                    ShelfView(title: title, items: shelf.items, more: shelf.more?.route(provider: provider, name: title))
                }
            }
            if !whole { Waiting() }
        }
    }
}

/// Everything of a shelf at once: songs as rows, anything else two to a line.
struct ItemGrid: View {
    let items: [Item]

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        let tracks = items.compactMap(\.track)
        let genres = items.compactMap { item in if case .genre(let genre) = item { genre } else { nil } }
        if genres.count == items.count {
            GenreGrid(genres: genres)
        } else if tracks.count == items.count {
            LazyVStack(spacing: 0) {
                ForEach(placed(tracks, by: \.id)) { TrackRow(track: $0.row, look: .cover(time: true)) }
            }
        } else {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(placed(items, by: \.key)) { ItemCard(item: $0.row) }
            }
            .padding(.horizontal, Theme.gutter)
        }
    }
}

/// The cards a page leads with, larger than those of a shelf and with the editors' word over each.
private struct FeaturedRail: View {
    let cards: [Featured]

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(card.badge.isEmpty ? " " : card.badge)
                            .type(.footnote).foregroundStyle(Theme.muted).fadesOut(card.badge)
                        ItemCard(item: card.item)
                    }
                    .frame(width: 226)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, Theme.gutter)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}
