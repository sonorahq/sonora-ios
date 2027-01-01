import SwiftUI

/// Playlists and the folders they are filed into, a row each.
struct PlaylistRows: View {
    let rows: [PlaylistRow]

    @Environment(AppModel.self) private var app

    var body: some View {
        ForEach(placed(rows, by: \.key)) { placed in
            switch placed.row {
            case .folder(let folder):
                PageLink(route: folder.route, style: RowPressStyle()) {
                    RowBody(title: folder.name, detail: folder.holding, cover: nil, icon: "folder")
                }
            case .playlist(let playlist):
                PageLink(route: playlist.route, style: RowPressStyle()) {
                    RowBody(
                        title: playlist.name, detail: line(under: playlist), cover: playlist.cover,
                        icon: "list-music")
                }
                .rowActions(actions(on: playlist))
            }
        }
    }

    /// An own playlist is deleted, which asks first, and a kept one leaves the library.
    private func actions(on playlist: Playlist) -> [RowAction] {
        let library = app.library
        guard playlist.provider == library.slug else { return [] }
        // The library's own copy knows what may be done with it.
        let known = library.playlist(playlist.id, in: playlist.provider) ?? playlist
        if known.rights.edit {
            return [RowAction(title: Words.playlistDeleteTitle, icon: "trash-2", destroys: true) { app.deleting = known }]
        }
        guard app.canLike, !known.owned, let page = playlist.route.page,
            library.isSaved(.playlist, id: playlist.id, in: playlist.provider)
        else { return [] }
        return [
            RowAction(title: HeartItem.words(on: true, library: true), icon: "library-big-off") { library.toggleSaved(page) }
        ]
    }

    /// Who made a playlist, or how long an own one is where the service says so.
    private func line(under playlist: Playlist) -> String {
        guard playlist.owned else { return playlist.owner }
        return playlist.trackCount > 0 ? Words.countSongs(playlist.trackCount) : Words.devicesJamYou
    }
}

/// The folders and playlists directly inside one folder.
struct FolderPage: View {
    let provider: String
    let id: String
    let name: String

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    /// The rows, or nil inside when the library has no such folder any more.
    @State private var load: Load<[PlaylistRow]?>
    @State private var attempt = 0

    init(provider: String, id: String, name: String, app: AppModel) {
        (self.provider, self.id, self.name) = (provider, id, name)
        let last: [PlaylistRow]? = app.lastShown.value(of: "folder/\(id)", in: app.session)
        _load = State(initialValue: last.map { .loaded($0) } ?? .loading)
    }

    var body: some View {
        SubPage(title: name) {
            LoadView(load: load, retry: { attempt += 1 }, waiting: { GhostRows() }) { rows in
                if let rows, !rows.isEmpty {
                    LazyVStack(spacing: 0) { PlaylistRows(rows: rows) }
                } else {
                    Notice(icon: "folder", title: rows == nil ? Words.folderMissing : Words.folderEmpty)
                        .padding(.top, Notice.drop)
                }
            }
        }
        .task(id: "\(app.catalogue.revisions[provider, default: 0])#\(attempt)") { await read() }
    }

    private func read() async {
        guard let core = app.core else { return }
        do {
            let session = app.session
            let rows = try await core.folderPlaylists(provider: provider, id: id)
            await card?.rests()
            guard !Task.isCancelled else { return }
            load = .loaded(rows)
            if let rows { app.lastShown.keep(rows, of: "folder/\(id)", in: session) }
        } catch {
            if !Task.isCancelled, load.value == nil { load = .failed(error.reason) }
        }
    }
}

extension PlaylistRow {
    /// Tells the rows apart, where a folder and a playlist may share an id.
    fileprivate var key: String {
        switch self {
        case .folder(let folder): "folder/\(folder.id)"
        case .playlist(let playlist): playlist.id
        }
    }
}

extension PlaylistFolder {
    fileprivate var route: Route { .folder(provider: provider, id: id, name: name) }

    /// What sits directly inside, in words.
    fileprivate var holding: String {
        let lists = Words.countPlaylists(playlists)
        return folders == 0 ? lists : "\(lists) · \(Words.countFolders(folders))"
    }
}
