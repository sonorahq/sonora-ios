import SwiftUI

/// What the artists the account follows brought out lately, by when it came out.
struct ReleasesPage: View {
    let provider: String

    @Environment(\.card) private var card
    @State private var releases: NewReleases
    @State private var opened = false
    /// Goes up when the page is opened again, which reads the feed anew.
    @State private var returns = 0

    init(provider: String, core: Sonora?) {
        self.provider = provider
        let releases = NewReleases(provider: provider, core: core)
        releases.recall()
        _releases = State(initialValue: releases)
    }

    var body: some View {
        SubPage(title: Words.navReleases, tool: AnyView(ReleaseFilterButton(releases: releases))) {
            ReleaseList(releases: releases).padding(.top, 6)
        }
        .onAppear { card?.returns = { (opened, returns) = (false, returns + 1) } }
        .onChange(of: releases.feed != nil && releases.failed == nil, initial: true) { _, fine in card?.keeps = fine }
        .task(id: returns) {
            guard !opened else { return }
            opened = true
            releases.settles = { [weak card] in await card?.rests() }
            await releases.step(.open)
        }
    }
}

/// Picks the kinds of releases on a page.
struct ReleaseFilterButton: View {
    let releases: NewReleases

    var body: some View {
        Menu {
            kind(Words.navAlbums, .albums)
            kind(Words.releasesFilterSingles, .singles)
            kind(Words.releasesFilterCompilations, .compilations)
            kind(Words.artistAppearsOn, .appearsOn)
        } label: {
            Icon("funnel", size: 18)
                .foregroundStyle(Theme.title)
                .frame(width: side, height: side)
                .ground(in: Circle())
                .contentShape(Circle().inset(by: -2))
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Words.filter)
    }

    /// Beside the account on the first page of a tab it is as large as that.
    var side: CGFloat = 40

    private func kind(_ title: String, _ filter: ReleaseFilter) -> some View {
        Toggle(
            title,
            isOn: Binding {
                releases.kinds.contains(filter)
            } set: { on in
                releases.kinds = releases.kinds.filter { $0 != filter } + (on ? [filter] : [])
                // They take a request for every artist, so they are only read once asked for.
                if on, filter == .appearsOn { Task { await releases.step(.appearances) } }
            })
    }
}

/// The releases under the week or the month they came out in, or why there are none.
struct ReleaseList: View {
    let releases: NewReleases

    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let feed = releases.feed, !feed.groups.isEmpty {
                groups(feed)
            } else if let failed = releases.failed, !releases.reads {
                Notice(
                    icon: failed == CoreError.unreachable ? "wifi-off" : "circle-alert",
                    title: failed ?? Words.troubleNotLoaded, action: (Words.troubleRetry, { step(.open) })
                )
                .padding(.top, Notice.drop)
            } else if let feed = releases.feed, !releases.reads {
                Notice(icon: "disc-3", title: empty(feed), action: way(on: feed)).padding(.top, Notice.drop)
            } else {
                Ghosts {
                    VStack(alignment: .leading, spacing: 12) {
                        GhostHead()
                        GhostGrid()
                    }
                }
            }
        }
        .modifier(OnReturn(waits: releases.failed == CoreError.unreachable) { step(.open) })
    }

    private func groups(_ feed: ReleaseFeed) -> some View {
        LazyVStack(alignment: .leading, spacing: 30) {
            ForEach(Array(feed.groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 12) {
                    SectionHead(group.period.title)
                    AlbumGrid(albums: group.releases)
                }
            }
            if releases.reads {
                Waiting()
            } else {
                VStack(spacing: 12) {
                    if feed.incomplete {
                        Text(Words.releasesIncomplete).type(.footnote).foregroundStyle(Theme.muted)
                        WideButton(title: Words.troubleRetry) { step(.retry) }
                    }
                    if feed.more { WideButton(title: Words.releasesLoadMore) { step(.older) } }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.smooth(duration: 0.35), value: feed)
    }

    /// What can be done about an empty page.
    private func way(on feed: ReleaseFeed) -> (label: String, run: () -> Void)? {
        if !feed.supported, app.active?.authenticated == false {
            return (Words.settingsProviderSignIn, { app.signIn(releases.provider) })
        }
        return feed.more ? (Words.releasesLoadMore, { step(.older) }) : nil
    }

    private func empty(_ feed: ReleaseFeed) -> String {
        if !feed.supported {
            return app.active?.authenticated == false
                ? Words.releasesSignIn : Words.releasesUnsupported
        }
        if feed.followed == 0 { return Words.releasesNoArtists }
        return feed.any
            ? Words.releasesFiltered : Words.releasesEmpty
    }

    private func step(_ step: ReleaseStep) { Task { await releases.step(step) } }
}

extension ReleasePeriod {
    fileprivate var title: String {
        switch self {
        case .thisWeek: return Words.releasesThisWeek
        case .lastWeek: return Words.releasesLastWeek
        case .month(let year, let month):
            let date = Calendar.current.date(from: DateComponents(year: Int(year), month: Int(month), day: 1)) ?? .now
            let own = Calendar.current.component(.year, from: .now) == Int(year)
            return own ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.month(.wide).year())
        }
    }
}

/// A quiet button as wide as the page, under a list with more behind it.
struct WideButton: View {
    let title: String
    let action: () -> Void

    static let height: CGFloat = 44

    var body: some View {
        Button(action: action) {
            Text(title)
                .type(.subheadMedium)
                .foregroundStyle(Theme.body)
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .ground(in: Capsule())
        }
        .buttonStyle(GroundPress())
        .padding(.horizontal, Theme.gutter)
    }
}
