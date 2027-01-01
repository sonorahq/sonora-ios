import SwiftUI

/// Everything kept on the phone from the account the pages show, and what is still on its way.
struct DownloadsPage: View {
    @Environment(AppModel.self) private var app
    @State private var showsStorage = false

    var body: some View {
        let provider = app.active?.slug ?? ""
        let list = app.downloads.list(of: provider)
        SubPage(title: Words.settingsGroupDownloads) {
            VStack(alignment: .leading, spacing: 0) {
                Underway(provider: provider)
                kept(list, provider: provider)
                StorageLink(songs: list.songs.count, shown: showsStorage) { showsStorage = true }
            }
            .animation(.smooth(duration: 0.35), value: list)
        }
        .sheet(isPresented: $showsStorage) {
            if let core = app.core { SettingsSheet(core: core, at: [.storage]) }
        }
    }

    @ViewBuilder private func kept(_ list: DownloadList, provider: String) -> some View {
        if list.collections.isEmpty, list.songs.isEmpty {
            NothingYet(provider: provider)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                FavoritesRow(provider: provider)
                ForEach(list.collections.map(Entry.init)) { KeptRow(entry: $0) }
                if !list.songs.isEmpty {
                    songs(list.songs, headed: !list.collections.isEmpty || app.downloads.keeps(.favorites(of: provider)))
                }
            }
        }
    }

    @ViewBuilder private func songs(_ songs: [Track], headed: Bool) -> some View {
        let origin = Origin(kind: .library, id: "downloads", name: Words.settingsGroupDownloads)
        if headed { SectionHead(Words.navSongs).padding(.top, 26) }
        HStack(spacing: 14) {
            PlayCapsule(tracks: songs, origin: origin, palette: app.player.palette)
            RoundButton(icon: "shuffle", label: Words.playerShuffle) { app.player.shuffle(songs, from: origin) }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 12)
        ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
            TrackRow(track: track, queue: songs, index: index, look: .cover(time: true), origin: origin)
        }
    }
}

/// What an empty page says, unless something is on its way.
private struct NothingYet: View {
    let provider: String

    @Environment(AppModel.self) private var app

    var body: some View {
        let favorites = app.favoritesEntry(of: provider)?.underway ?? false
        if !favorites, app.downloads.underway(of: provider).active.isEmpty {
            Notice(icon: "download", title: Words.noDownloads, action: (Words.commonSearch, { app.shell.slid(to: .search) }))
                .padding(.top, 60)
                .padding(.bottom, 40)
        }
    }
}

/// The downloads on their way, with how long they should take or why they wait. It is a view of
/// its own, so the songs under it do not draw again with every step.
private struct Underway: View {
    let provider: String

    @Environment(AppModel.self) private var app

    var body: some View {
        let list = app.downloads.underway(of: provider)
        let entries = [app.favoritesEntry(of: provider)].compactMap { $0 }.filter(\.underway) + list.active.map(Entry.init)
        ZStack {
            if !entries.isEmpty { rows(entries, left: list.left) }
        }
        .animation(.smooth(duration: 0.35), value: entries.map(\.id))
    }

    private func rows(_ entries: [Entry], left: DownloadsLeft?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(headline(left))
                    .type(.subhead)
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                if left != nil {
                    Button(Words.downloadsCancelAll) { app.downloads.cancelAll(of: provider) }
                        .type(.subheadMedium)
                        .foregroundStyle(Theme.body)
                        .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, Theme.gutter)
            .frame(minHeight: 40)
            ForEach(entries) { ActiveRow(entry: $0, provider: provider) }
        }
        .padding(.bottom, 12)
    }

    private func headline(_ left: DownloadsLeft?) -> String {
        guard let left else { return Words.downloadsActive }
        switch left.pause {
        case .offline: return Words.troubleOffline
        case .metered: return Words.waitingWifi
        case .resting(let seconds): return Words.downloadsPaused(seconds: seconds)
        case nil: break
        }
        guard let seconds = left.seconds else { return Words.downloadsActive }
        return Words.downloadsEta(minutes: max(1, Int((Double(seconds) / 60).rounded())))
    }
}

/// What a row of the page shows: a collection, or a song on its way.
@MainActor
private struct Entry: Identifiable {
    let id: String
    let title: String
    let detail: String
    let cover: String?
    var icon = "music"
    let route: Route?
    let state: DownloadState
    let done: UInt32
    let total: UInt32
    let share: Float
    /// Takes it off the phone, or cancels it while it is on its way.
    let remove: (Downloads) -> Void

    var underway: Bool { state == .waiting || state == .running }
}

extension Entry {
    init(_ entry: Downloaded) {
        let words = entry.item.words
        self.init(
            id: entry.item.key, title: words.title, detail: words.detail, cover: words.cover, route: entry.item.route,
            state: entry.state, done: entry.done, total: entry.total, share: entry.share
        ) { downloads in
            if case .track(let track) = entry.item { return downloads.remove([track]) }
            if let whole = entry.item.route?.page?.downloadable { downloads.remove(whole) }
        }
    }
}

extension AppModel {
    /// The downloaded favorites of an account as a row, which leads to the shelf that lists them.
    fileprivate func favoritesEntry(of provider: String) -> Entry? {
        let whole = Downloadable.favorites(of: provider)
        guard let kept = downloads.state(of: whole) else { return nil }
        return Entry(
            id: "favorites", title: whole.name, detail: Words.countSongs(kept.total), cover: nil, icon: "heart",
            route: .library(active?.catalog == true ? .favorites : .songs), state: kept.state, done: kept.done,
            total: kept.total, share: kept.share
        ) { $0.remove(whole) }
    }
}

/// One album, playlist or song on its way, or the favorites.
private struct ActiveRow: View {
    let entry: Entry
    let provider: String

    @Environment(AppModel.self) private var app

    var body: some View {
        RowBody(title: entry.title, detail: detail, cover: entry.cover, icon: entry.icon) {
            Button {
                if entry.state == .failed { app.downloads.retry(provider) } else { remove() }
            } label: {
                ZStack {
                    Ring(share: Double(entry.share), accent: app.player.palette.accent).opacity(entry.state == .failed ? 0 : 1)
                    Icon(entry.state == .failed ? "refresh-cw" : "x", size: entry.state == .failed ? 18 : 12)
                        .foregroundStyle(Theme.body)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.88))
            .padding(.trailing, -9)
            .accessibilityLabel(entry.state == .failed ? Words.troubleRetry : Words.downloadsCancel)
        }
        .rowActions([
            entry.state == .failed
                ? RowAction(title: Words.menuRemoveDownload, icon: "trash-2", destroys: true, leaves: true, run: remove)
                : RowAction(title: Words.downloadsCancel, icon: "x", leaves: true, run: remove)
        ])
    }

    private var detail: String {
        switch entry.state {
        case .failed: Words.downloadFailed
        default: entry.total > 1 ? Words.downloadProgress(done: entry.done, total: entry.total) : entry.detail
        }
    }

    private func remove() { entry.remove(app.downloads) }
}

/// How much of a download has arrived.
struct Ring: View {
    let share: Double
    let accent: Color

    var body: some View {
        ZStack {
            Circle().stroke(Theme.ink.opacity(0.16), lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0.02, share))
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: share)
        }
        .frame(width: 26, height: 26)
    }
}

/// The favorites, once they are on the phone. A view of its own, since where they stand is read
/// with every step of a download.
private struct FavoritesRow: View {
    let provider: String

    @Environment(AppModel.self) private var app

    var body: some View {
        if let entry = app.favoritesEntry(of: provider), !entry.underway { KeptRow(entry: entry) }
    }
}

/// A collection that is on the phone.
private struct KeptRow: View {
    let entry: Entry

    @Environment(AppModel.self) private var app

    var body: some View {
        if let route = entry.route {
            PageLink(route: route, style: RowPressStyle()) {
                RowBody(
                    title: entry.title, detail: entry.state == .failed ? Words.downloadFailed : entry.detail,
                    cover: entry.cover, icon: entry.icon)
            }
            .rowActions([
                RowAction(title: Words.menuRemoveDownload, icon: "trash-2", destroys: true, leaves: true) {
                    entry.remove(app.downloads)
                }
            ])
        }
    }
}

extension Item {
    /// What a row in the downloads says about it.
    fileprivate var words: (title: String, detail: String, cover: String?) {
        switch self {
        case .track(let track): (track.name, track.artists, track.cover)
        case .album(let album): (album.name, "\(album.kindName) · \(album.artists)", album.cover)
        case .playlist(let playlist): (playlist.name, Words.kindPlaylist, playlist.cover)
        default: ("", "", nil)
        }
    }
}

/// The small mark beside the title of a song that plays without a network.
struct DownloadedMark: View {
    var body: some View {
        Icon("circle-arrow-down", size: 12)
            .foregroundStyle(Theme.ink.opacity(0.42))
            .accessibilityElement()
            .accessibilityLabel(Words.filterDownloaded)
    }
}

/// The last row of the page, which opens what the songs take and how they are kept.
private struct StorageLink: View {
    /// How many songs there are, which says when to count again.
    let songs: Int
    /// Whether the storage settings are open, which may change what there is to count.
    let shown: Bool
    let open: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text(Words.settingsPageStorage).type(.calloutMedium).foregroundStyle(Theme.body)
                Spacer()
                if let usage = app.downloads.usage {
                    Text(DownloadUsage.words(usage.downloads + usage.played))
                        .type(.callout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                }
                Icon("chevron-right", size: 16).foregroundStyle(Theme.faint)
            }
            .frame(minHeight: Theme.pitch)
            .padding(.horizontal, Theme.gutter)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .padding(.top, 12)
        .task(id: [songs, shown ? 1 : 0]) { await app.downloads.count() }
    }
}
