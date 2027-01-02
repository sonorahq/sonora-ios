import Intents
import SwiftUI
import UIKit

/// An album, a playlist or an artist as a menu takes it, whichever card, row or header it is on.
struct PageRef: Hashable {
    let kind: ItemKind
    let provider: String
    let id: String
    let name: String
    var cover: String?

    var origin: Origin { Origin(kind: from, id: id, name: name) }

    private var from: OriginKind {
        switch kind {
        case .album, .track: .album
        case .playlist: .playlist
        case .artist: .artist
        }
    }

    var saved: SavedKind {
        switch kind {
        case .album, .track: .album
        case .playlist: .playlist
        case .artist: .artist
        }
    }

    /// The kind in the desktop's words, as "Album plays next" uses it.
    var word: String {
        switch kind {
        case .track: Words.kindSong
        case .album: Words.kindAlbum
        case .playlist: Words.kindPlaylist
        case .artist: Words.kindArtist
        }
    }

    /// What the button that plays it says.
    var playing: String {
        switch kind {
        case .track: Words.commonPlay
        case .album: Words.menuPlayAlbum
        case .playlist: Words.menuPlayPlaylist
        case .artist: Words.menuPlayArtist
        }
    }
}

extension Route {
    /// The album, playlist or artist the route leads to.
    var page: PageRef? {
        switch self {
        case .album(let provider, let id, let name, let cover):
            PageRef(kind: .album, provider: provider, id: id, name: name, cover: cover)
        case .playlist(let provider, let id, let name, let cover):
            PageRef(kind: .playlist, provider: provider, id: id, name: name, cover: cover)
        case .artist(let provider, let id, let name, let cover):
            PageRef(kind: .artist, provider: provider, id: id, name: name, cover: cover)
        default: nil
        }
    }
}

extension Item {
    var route: Route? {
        switch self {
        case .album(let album): album.route
        case .playlist(let playlist): playlist.route
        case .artist(let artist): artist.route
        case .account(let account): account.route
        case .track, .genre, .station: nil
        }
    }
}

extension OriginKind {
    /// The kind of page an origin of this kind has.
    var item: ItemKind? {
        switch self {
        case .album: .album
        case .playlist: .playlist
        case .artist: .artist
        case .library, .search, .home, .radio, .station: nil
        }
    }
}

extension Origin {
    /// The list of songs played lately, whose menu can take one out.
    static let recents = Origin(kind: .home, id: "recents", name: Words.navHistory)

    var isRecents: Bool { kind == Self.recents.kind && id == Self.recents.id }
}

extension Station {
    var origin: Origin { Origin(kind: .station, id: id, name: name) }
}

extension [ArtistRef] {
    /// The pages of everyone named, for those that have one.
    func routes(on provider: String) -> [(name: String, route: Route)] {
        compactMap { artist in
            guard let id = artist.id, !id.isEmpty else { return nil }
            return (artist.name, .artist(provider: provider, id: id, name: artist.name, cover: nil))
        }
    }
}

/// What can be done with one song, the same wherever the song is.
struct TrackActions: View {
    let track: Track
    /// The list the song was pressed in, which decides what can be taken out of where.
    var origin: Origin?
    /// Takes one play of the song out of the history. Without it every play of the song goes.
    var forget: (() -> Void)?
    /// Whether the menu is the player's own. It holds the sleep timer as well, and leaves out the way to
    /// the album and the artist, whose names stand beside it.
    var sleeps = false
    /// Whether the menu is on the song's own page, which has no way to itself.
    var paged = false
    /// The cover the song's page grows out of, where the song shows one.
    var source: CardSource?

    @Environment(AppModel.self) private var app

    /// Whether the song is the shown account's, whose hearts and playlists the app knows.
    private var own: Bool { track.provider == app.library.slug && !track.id.isEmpty }

    var body: some View {
        // Nothing of another account opens or plays from the page of this one.
        if let forget, track.provider != app.active?.slug { forgets(forget) } else { all }
    }

    private func forgets(_ run: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: run) { Label(Words.searchForget, icon: "trash-2") }.tint(.red)
    }

    @ViewBuilder private var all: some View {
        let library = app.library
        ControlGroup {
            if app.canLike(track) {
                HeartItem(on: app.isLiked(track)) { app.toggleLike(track) }
            }
            if own { HeldItem(kind: .track, id: track.id, name: track.name, track: track) }
            if own, library.abilities.playlists {
                Button {
                    app.sheet = .add(Addition(provider: track.provider, name: track.name, source: .tracks([track.id])))
                } label: {
                    Label(Words.menuAddToPlaylist1, icon: "plus")
                }
            }
            DownloadItem(track: track)
        }
        if track.playable {
            Section {
                QueueItems { app.queue([track], $0) }
            }
        }
        // Both are about this phone alone, which is silent while another device plays.
        if sleeps, app.player.away == nil {
            Section {
                if let device = app.player.playback.device {
                    Button {
                        app.sheet = .devices(track.provider)
                    } label: {
                        Label(app.accounts.first { $0.slug == track.provider }?.service ?? Words.devices, icon: "monitor-speaker")
                        Text(device.name)
                    }
                }
                SleepMenu()
            }
        }
        Section {
            if !sleeps {
                if let route = track.albumRoute, origin?.kind != .album || origin?.id != track.albumId {
                    Button { app.shell.go(route) } label: { Label(Words.menuGoToAlbum, icon: "disc-3") }
                }
                artists
            }
            if track.playable, app.core?.abilities(provider: track.provider).radio == true {
                Button {
                    Haptic.tap()
                    app.player.radio(from: track)
                } label: {
                    Label(Words.menuStartRadio, icon: "radio")
                }
            }
        }
        Section {
            if !paged, !track.id.isEmpty {
                Button { app.shell.go(track.songRoute, from: source) } label: { Label(Words.menuViewDetails, icon: "info") }
            }
            ShareItem(kind: .track, provider: track.provider, id: track.id)
        }
        Section {
            if own, origin?.kind == .playlist, let list = library.playlist(origin?.id ?? "", in: track.provider),
                list.rights.songs
            {
                Button(role: .destructive) {
                    Task { _ = await library.remove([track.id], from: list) }
                } label: {
                    Label(Words.removeFromPlaylist, icon: "minus")
                }
                .tint(.red)
            }
            if origin?.isRecents == true {
                forgets { if let forget { forget() } else { library.forget(track) } }
            }
        }
    }

    @ViewBuilder private var artists: some View {
        let routes = track.artistRefs.routes(on: track.provider).filter { _, route in
            origin?.kind != .artist || route.page?.id != origin?.id
        }
        if routes.count > 1 {
            Menu {
                ForEach(Array(routes.enumerated()), id: \.offset) { _, artist in
                    Button(artist.name) { app.shell.go(artist.route) }
                }
            } label: {
                Label(Words.menuGoToArtist, icon: "guitar")
            }
        } else if let only = routes.first {
            Button { app.shell.go(only.route) } label: { Label(Words.menuGoToArtist, icon: "guitar") }
        }
    }
}

/// What can be done with an album, a playlist or an artist, on its card, its row and its own page.
struct PageActions: View {
    let page: PageRef

    @Environment(AppModel.self) private var app

    var body: some View {
        let library = app.library
        let own = page.provider == library.slug
        let list = page.kind == .playlist ? library.playlist(page.id, in: page.provider) : nil
        ControlGroup {
            // A playlist of one's own is in the library for as long as it exists.
            if own, app.canLike, list?.owned != true {
                HeartItem(
                    on: library.isSaved(page.kind, id: page.id, in: page.provider), library: page.kind == .playlist
                ) {
                    library.toggleSaved(page)
                }
            }
            if own, page.kind == .album {
                HeldItem(kind: .album, id: page.id, name: page.name)
                if library.abilities.playlists {
                    Button {
                        app.sheet = .add(Addition(provider: page.provider, name: page.name, source: .album(page.id)))
                    } label: {
                        Label(Words.menuAddToPlaylist1, icon: "plus")
                    }
                }
            }
            if page.kind != .artist { DownloadItem(page: page) }
        }
        Section {
            Button { app.play(page, shuffled: false) } label: { Label(page.playing, icon: "play") }
            Button { app.play(page, shuffled: true) } label: { Label(Words.playerShuffle, icon: "shuffle") }
            if app.core?.abilities(provider: page.provider).radio == true {
                Button { app.radio(page) } label: { Label(Words.menuStartRadio, icon: "radio") }
            }
        }
        Section {
            QueueItems { app.queue(page, $0) }
        }
        if let list { owner(list) }
        Section {
            ShareItem(kind: page.kind, provider: page.provider, id: page.id)
        }
        if let list, list.rights.edit {
            Section {
                Button(role: .destructive) { app.deleting = list } label: { Label(Words.playlistDeleteTitle, icon: "trash-2") }
                    .tint(.red)
            }
        }
    }

    @ViewBuilder private func owner(_ list: Playlist) -> some View {
        Section {
            if list.rights.edit || list.rights.songs {
                Button { app.sheet = .edit(list) } label: { Label(Words.playlistEditTitle, icon: "pencil") }
            }
            if list.rights.visibility {
                Button {
                    app.library.setPublic(list, !list.public)
                } label: {
                    Label(list.public ? Words.menuMakePlaylistPrivate : Words.menuMakePlaylistPublic, icon: list.public ? "lock" : "user")
                }
            }
        }
    }
}

/// The three places of the queue.
private struct QueueItems: View {
    let add: (QueuePlace) -> Void

    var body: some View {
        Button { add(.next) } label: { Label(Words.menuPlayNext1, icon: "list-start") }
        Button { add(.end) } label: { Label(Words.menuAddToQueue1, icon: "list-plus") }
        Button { add(.last) } label: { Label(Words.menuPlayLast1, icon: "list-end") }
    }
}

extension AppModel {
    /// Whether the song has a heart to flip, which takes an account that keeps likes and is shown.
    func canLike(_ track: Track) -> Bool {
        canLike && track.provider == library.slug && !track.id.isEmpty
    }
}

struct HeartItem: View {
    let on: Bool
    var library = false
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) { Label(Self.words(on: on, library: library), icon: on ? "heart-filled" : "heart") }
    }

    /// Short enough for a third of the menu's width, which "Remove from Favorites" is not.
    static func words(on: Bool, library: Bool = false) -> String {
        if library { return on ? Words.menuRemovePlaylistFromLibrary : Words.menuAddPlaylistToLibrary }
        return on ? Words.menuRemoveFromLibrary : Words.menuAddToLibrary
    }
}

/// Puts a song or an album into a library that is apart from the favorites.
private struct HeldItem: View {
    let kind: ItemKind
    let id: String
    let name: String
    var track: Track?

    @Environment(AppModel.self) private var app

    var body: some View {
        if let held = app.library.holds(kind, id: id, in: app.library.slug) {
            Button {
                app.library.toggleHeld(kind, id: id, name: name, track: track)
            } label: {
                Label(
                    held ? Words.menuRemovePlaylistFromLibrary : Words.menuAddPlaylistToLibrary, icon: held ? "library-big-off" : "library-big")
            }
        }
    }
}

/// Downloads a song, an album or a playlist, or takes the download away. Empty where the service
/// allows no downloads.
struct DownloadItem: View {
    var track: Track?
    var page: PageRef?

    @Environment(AppModel.self) private var app

    var body: some View {
        switch state {
        case .done:
            Button(action: remove) { Label(Words.menuRemoveDownload, icon: "trash-2") }
        case .waiting, .running:
            Button(action: remove) { Label(Words.downloadsCancel, icon: "x") }
        case .failed:
            Button(action: download) { Label(Words.troubleRetry, icon: "refresh-cw") }
            Button(action: remove) { Label(Words.menuRemoveDownload, icon: "trash-2") }
        case nil:
            if offered { Button(action: download) { Label(Words.menuDownload, icon: "download") } }
        }
    }

    private var state: DownloadState? {
        if let track { return app.downloads.state(of: track) }
        return page?.downloadable.flatMap { app.downloads.state(of: $0) }?.state
    }

    private var offered: Bool {
        if let track { return track.playable && app.downloads.offers(track.provider) }
        return page?.downloadable.map { app.downloads.offers($0.provider) } ?? false
    }

    private func download() {
        if let track { return app.downloads.download([track]) }
        if let whole = page?.downloadable { app.downloads.download(whole) }
    }

    private func remove() {
        if let track { return app.downloads.remove([track]) }
        if let whole = page?.downloadable { app.downloads.remove(whole) }
    }
}

extension PageRef {
    /// What the page downloads as, or nil when it is no album or playlist.
    var downloadable: Downloadable? {
        switch kind {
        case .album: Downloadable(kind: .album, provider: provider, id: id, name: name)
        case .playlist: Downloadable(kind: .playlist, provider: provider, id: id, name: name)
        case .track, .artist: nil
        }
    }
}

/// Shares an item through the system's sheet: its page on the service, or the one on sono.rs that
/// opens on any service.
private struct ShareItem: View {
    let kind: ItemKind
    let provider: String
    let id: String

    @Environment(AppModel.self) private var app

    var body: some View {
        if let core = app.core, !id.isEmpty {
            let ways = core.shareWays(provider: provider, kind: kind, id: id)
            let service = app.accounts.first { $0.slug == provider }?.service ?? Words.theService
            let own = ways.page != nil || ways.onRequest
            if own, ways.universal {
                Menu {
                    Button(service) { share(ways) }
                    Button("Sonora") { share(nil) }
                } label: {
                    Label(Words.share, icon: "link")
                }
            } else if own || ways.universal {
                Button { share(own ? ways : nil) } label: { Label(Words.share, icon: "link") }
            }
        }
    }

    private func share(_ ways: ShareWays?) {
        if let page = ways?.page { return Share.present(page) }
        app.share(kind, provider: provider, id: id, universal: ways == nil)
    }
}

/// The system's share sheet, over whatever is on screen.
@MainActor
enum Share {
    static func present(_ link: String) {
        guard let url = URL(string: link) else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.first?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // An iPad hangs the sheet from a place on screen and has none to go by here.
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
    }
}

extension AppModel {
    /// Puts songs into the queue and says where, unless they start playing because nothing did.
    func queue(_ tracks: [Track], _ place: QueuePlace) {
        guard let core, let first = tracks.first else { return }
        let placed = core.queueTracks(provider: first.provider, trackIds: tracks.map(\.id), place: place)
        guard placed.count > 0 else { return toast = Words.toastQueueFailed }
        Haptic.tap()
        guard !placed.started else { return }
        toast = tracks.count == 1 ? place.words(first.name) : place.words(count: placed.count)
    }

    func queue(_ page: PageRef, _ place: QueuePlace) {
        guard let core, queueing.insert(page).inserted else { return }
        Haptic.tap()
        Task {
            defer { queueing.remove(page) }
            do {
                let placed = try await core.queueCollection(provider: page.provider, origin: page.origin, place: place)
                if !placed.started { toast = place.words(page.word) }
            } catch {
                toast = error.reason ?? Words.toastQueueFailed
            }
        }
    }

    func play(_ page: PageRef, shuffled: Bool) {
        Haptic.tap()
        player.play(page.origin, of: page.provider, shuffled: shuffled)
    }

    func radio(_ page: PageRef) {
        Haptic.tap()
        player.radio(page.origin, of: page.provider)
    }

    /// Asks for a link that nobody has yet and shares it.
    func share(_ kind: ItemKind, provider: String, id: String, universal: Bool) {
        guard let core else { return }
        Task {
            do {
                Share.present(try await core.shareLink(provider: provider, kind: kind, id: id, universal: universal))
            } catch CoreError.Offline {
                toast = CoreError.unreachable
            } catch {
                toast = universal ? Words.toastUniversalLinkFailed : Words.toastShareFailed
            }
        }
    }

    /// Opens what a link points at, on the account it belongs to. The core waits for an account that
    /// is still being brought back.
    func open(link: String) {
        guard let core else { return }
        let nowhere = Words.toastLinkUnreadable
        Task {
            do {
                switch try await core.openLink(text: link) {
                case .item(let item): show(item)
                case .signIn(let service):
                    offerSignIn(
                        Words.toastLinkSignIn(name: service),
                        slug: services.first { $0.name == service }?.slug ?? "")
                case .jam(let link):
                    jams.peek(link)
                    sheet = .jam
                case .nowhere: toast = nowhere
                case .bare: break
                }
            } catch {
                toast = error.reason ?? nowhere
            }
        }
    }

    private func show(_ item: Item) {
        // A station has no page to show. Any app or website can open a link, so playing it, which may also stop
        // the music of another account, is left to a tap.
        if case .station(let station) = item {
            sheet = nil
            let play = ToastAction(label: Words.commonPlay) { [weak self] in
                guard let self else { return }
                if station.provider != active?.slug { activeSlug = station.provider }
                player.play(station)
            }
            return offer(station.name, play)
        }
        // Another account takes the music and the queue away.
        guard player.track != nil, item.provider != active?.slug else { return enter(item) }
        sheet = nil
        let service = accounts.first { $0.slug == item.provider }?.service ?? Words.theService
        offer(
            Words.linkElsewhere(name: item.name, service: service),
            ToastAction(label: Words.powerbarOpen) { [weak self] in self?.enter(item) })
    }

    /// Opens `item` on its account, which is chosen for it.
    private func enter(_ item: Item) {
        if item.provider != active?.slug { activeSlug = item.provider }
        if let track = item.track {
            sheet = nil
            shell.go(track.songRoute)
        } else if let route = item.route {
            sheet = nil
            shell.go(route)
        }
    }
}

extension QueuePlace {
    /// What is said about `name` once it is there.
    fileprivate func words(_ name: String) -> String {
        switch self {
        case .next: Words.toastNextTrack(name: name)
        case .end: Words.toastQueuedTrack(name: name)
        case .last: Words.toastLastTrack(name: name)
        }
    }

    /// The same about a number of songs.
    fileprivate func words(count: UInt32) -> String {
        switch self {
        case .next: Words.toastNextTracks(count)
        case .end: Words.toastQueuedTracks(count)
        case .last: Words.toastLastTracks(count)
        }
    }
}

/// A sheet that opens from anywhere in the app. One takes the place of another, so what a link
/// leads to never waits behind an open one.
enum AppSheet: Identifiable {
    case accounts
    case add(Addition)
    case create
    case edit(Playlist)
    /// The devices an account plays on in place of Sonora.
    case devices(String)
    /// Everywhere the music can play, with the volume of the chosen device.
    case ownDevices
    case session
    /// The Jam of the Spotify account.
    case jam
    /// A service to sign in to, with the kept sign-in that is renewed where there is one.
    case signIn(Service, KeptAccount?)

    var id: String {
        switch self {
        case .accounts: "accounts"
        case .add(let addition): "add-\(addition.name)"
        case .create: "create"
        case .edit(let playlist): "edit-\(playlist.id)"
        case .devices(let provider): "devices-\(provider)"
        case .ownDevices: "own-devices"
        case .session: "session"
        case .jam: "jam"
        case .signIn(let service, let kept): "sign-in-\(kept?.slug ?? service.slug)"
        }
    }

    /// Whether it shows something of the active account, and so closes with it.
    var belongs: Bool {
        switch self {
        case .add, .create, .edit, .devices: true
        case .accounts, .ownDevices, .session, .jam, .signIn: false
        }
    }
}

/// Shows the sheets of the menus and takes the links other apps open.
struct MenuSheets: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content
            .sheet(item: $app.sheet) { sheet in
                switch sheet {
                case .accounts: AccountSheet()
                case .add(let addition): AddToPlaylist(addition: addition)
                case .create: CreatePlaylist()
                case .edit(let playlist): PlaylistEditor(playlist: playlist)
                case .devices(let provider): DeviceSheet(provider: provider)
                case .ownDevices: OwnDevicesSheet()
                case .session: SessionSheet()
                case .jam: JamSheet()
                case .signIn(let service, let kept):
                    SignInSheet(service: service, guest: app.isGuest(of: service), kept: kept)
                }
            }
            .modifier(DeletePlaylist(playlist: $app.deleting))
            .onOpenURL { app.open(link: $0.absoluteString) }
            // The system opens the app with a suggestion it could not have played behind the lock screen.
            .onContinueUserActivity("INPlayMediaIntent") { activity in
                guard let intent = activity.interaction?.intent as? INPlayMediaIntent else { return }
                Task { await app.play(intent) }
            }
    }
}

/// Asks once before a playlist goes.
struct DeletePlaylist: ViewModifier {
    @Binding var playlist: Playlist?
    var done: () -> Void = {}

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.alert(
            Words.deleteQuestion(name: playlist?.name ?? ""),
            isPresented: Binding(get: { playlist != nil }, set: { if !$0 { playlist = nil } }), presenting: playlist
        ) { list in
            Button(Words.commonDelete, role: .destructive) {
                app.library.delete(list)
                done()
            }
            Button(Words.commonCancel, role: .cancel) {}
        } message: { _ in
            Text(Words.cannotUndo)
        }
    }
}
