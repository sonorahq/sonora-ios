import SwiftUI

/// Receives the home feed from the core's thread and hands each lot to the page.
final class FeedSink: HomeSink, @unchecked Sendable {
    private let deliver: @MainActor (HomeFeed) -> Void
    private let settle: @MainActor (HomeFeed) -> Void
    private let lock = NSLock()
    private var held: HomeFeed?

    /// The last lot that came to be shown at once.
    var last: HomeFeed? { lock.withLock { held } }

    init(_ deliver: @escaping @MainActor (HomeFeed) -> Void, settle: @escaping @MainActor (HomeFeed) -> Void) {
        self.deliver = deliver
        self.settle = settle
    }

    func feed(feed: HomeFeed) {
        lock.withLock { held = feed }
        Task { @MainActor in deliver(feed) }
    }

    func settled(feed: HomeFeed) {
        Task { @MainActor in settle(feed) }
    }
}

struct HomePage: View {
    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(\.scenePhase) private var phase
    @State private var load: Load<HomeFeed> = .loading
    /// The session whose feed is on the page.
    @State private var shown = ""
    @State private var attempt = 0
    /// Counts the reads, so what an older one still brings is dropped.
    @State private var turn = 0
    /// The read whose service has answered, whose later finds are shown as they come.
    @State private var answered = 0
    /// The feed in the service's own order, which goes in place while nobody looks.
    @State private var settled: HomeFeed?

    var body: some View {
        TabPage(title: Words.navHome, refresh: { await read() }) {
            // The page stands from the first frame on, so only a failure takes the place of all of it.
            LoadView(load: standing, retry: { attempt += 1 }, waiting: {}) { feed in
                if let feed, feed.quickPicks.isEmpty, !feed.picking, feed.shelves.isEmpty {
                    Notice(icon: "house", title: Words.genreEmpty).padding(.top, Notice.drop)
                } else {
                    VStack(alignment: .leading, spacing: 26) {
                        if feed?.picking != false || feed?.quickPicks.isEmpty == false {
                            QuickPicks(items: feed?.quickPicks ?? []).transition(.opacity)
                        }
                        shelves(feed?.shelves)
                    }
                    .animation(.easeOut(duration: 0.25), value: feed?.picking)
                }
            }
            .animation(.easeOut(duration: 0.25), value: load.stage)
        }
        .task(id: "\(app.session)#\(attempt)") {
            // The task also runs when the page comes back from under another one.
            guard shown != app.session else { return }
            load = .loading
            await read()
        }
        // Home is the first page there is, so it has the library filled for the whole app, and what
        // a lost network left out filled in.
        .task(id: "\(app.session)#\(app.downloads.returns)") {
            guard let account = app.active, account.authenticated else { return }
            if app.library.likes { app.library.read() }
            await app.catalogue.open(account.slug)
        }
        .onChange(of: load.stage, initial: true) { _, stage in
            if stage != 0 { app.arrival?.ready = true }
        }
        .onChange(of: shell.tab == .home && phase != .background) { _, seen in
            guard !seen, let feed = settled else { return }
            settled = nil
            show(feed)
        }
    }

    /// The load with a feed that is on its way as an empty page, which draws its own ghosts.
    private var standing: Load<HomeFeed?> {
        switch load {
        case .loading: .loaded(nil)
        case .loaded(let feed): .loaded(feed)
        case .failed(let reason): .failed(reason)
        }
    }

    /// The shelves, or a ghost of one until there are any to draw.
    private func shelves(_ shelves: [Shelf]?) -> some View {
        ZStack(alignment: .top) {
            if let shelves {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(Array(shelves.enumerated()), id: \.offset) { _, shelf in
                        let title = Words.translated(shelf.title)
                        ShelfView(
                            title: title, items: shelf.items,
                            more: shelf.more?.route(provider: app.active?.slug ?? "", name: title))
                    }
                }
                .transition(.opacity)
            } else {
                Ghosts { GhostShelf(head: 170) }.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: shelves == nil)
    }

    /// Puts a feed on the page. Quick picks that are there already stay until the feed has its own.
    private func show(_ feed: HomeFeed) {
        var feed = feed
        if feed.picking, case .loaded(let before) = load, !before.quickPicks.isEmpty {
            (feed.quickPicks, feed.picking) = (before.quickPicks, false)
        }
        load = .loaded(feed)
        app.widgets.follow(feed)
    }

    /// Fills an empty page lot by lot. A page that is read again keeps what it shows until the
    /// service has answered, so nothing on it jumps. What the core still finds after that is
    /// added to it.
    private func read() async {
        guard let core = app.core, let slug = app.active?.slug else { return }
        let session = app.session
        turn += 1
        let mine = turn
        settled = nil
        let sink = FeedSink { feed in
            guard mine == turn, session == app.session, shown != session || answered == mine else { return }
            show(feed)
        } settle: { feed in
            guard mine == turn, session == app.session else { return }
            settled = feed
        }
        do {
            try await core.home(provider: slug, sink: sink)
            guard mine == turn, session == app.session else { return }
            // A provider with no home feed sends nothing at all.
            show(sink.last ?? HomeFeed(quickPicks: [], shelves: []))
            shown = session
            answered = mine
        } catch {
            guard mine == turn, session == app.session else { return }
            answered = mine
            if case .loaded = load { return }
            load = .failed(error.reason)
        }
    }
}

/// What the account played lately and what the service picks for it, five to a column. Without items
/// they are still on their way, and ghosts keep their place.
private struct QuickPicks: View {
    let items: [Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionHead(Words.homeQuickPicks)
            ZStack(alignment: .top) {
                if items.isEmpty {
                    Ghosts { GhostRows(count: 5) }.transition(.opacity)
                } else {
                    Deck(items: items) { _, item in
                        ItemRow(item: item)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: items.isEmpty)
        }
    }
}
