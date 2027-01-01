import SwiftUI

/// Where a tap on a card or a link goes.
enum Route: Hashable {
    case album(provider: String, id: String, name: String, cover: String?)
    case playlist(provider: String, id: String, name: String, cover: String?)
    case artist(provider: String, id: String, name: String, cover: String?)
    case profile(provider: String, id: String, name: String, cover: String?)
    /// A shelf of an account's page in full, by its title.
    case profileShelf(provider: String, id: String, shelf: String, name: String)
    /// Who follows an account, or whom it follows.
    case people(provider: String, id: String, circle: ProfileCircle, name: String)
    case song(provider: String, id: String, name: String, cover: String?)
    /// The comments on a song that is not playing.
    case comments(provider: String, id: String, name: String)
    case library(LibraryShelf)
    case downloads
    /// Every play of the account.
    case recents
    /// A folder of playlists.
    case folder(provider: String, id: String, name: String)
    /// Every song of an artist, or with `favorites` the listener's favorites among them.
    case artistSongs(provider: String, id: String, name: String, favorites: Bool)
    /// A genre, the editors' picks or a whole shelf of the home page.
    case browse(provider: String, page: BrowsePage, name: String)
    /// The new releases of the artists the account follows.
    case releases(provider: String)
}

extension Album {
    var route: Route { .album(provider: provider, id: id, name: name, cover: cover) }
}

extension Playlist {
    var route: Route { .playlist(provider: provider, id: id, name: name, cover: cover) }
    /// Whose it is, in the listener's words.
    var maker: String { owned ? Words.devicesJamYou : owner }
    /// The page of whoever made it, where the service keeps one.
    var makers: [(name: String, route: Route)] {
        ownerId.map { [(owner, .profile(provider: provider, id: $0, name: owner, cover: nil))] } ?? []
    }
}

extension ArtistCard {
    var route: Route { .artist(provider: provider, id: id, name: name, cover: cover) }
}

extension AccountCard {
    var route: Route { .profile(provider: provider, id: id, name: name, cover: cover) }
}

extension Route {
    /// The picture the link that opens the page shows.
    var cover: String? {
        switch self {
        case .album(_, _, _, let cover), .playlist(_, _, _, let cover), .artist(_, _, _, let cover),
            .profile(_, _, _, let cover), .song(_, _, _, let cover): cover
        case .profileShelf, .people, .comments, .library, .downloads, .recents, .folder, .artistSongs, .browse, .releases: nil
        }
    }

    /// The account the page belongs to, or nil for one that shows whichever account is active.
    var provider: String? {
        switch self {
        case .album(let provider, _, _, _), .playlist(let provider, _, _, _), .artist(let provider, _, _, _),
            .profile(let provider, _, _, _), .profileShelf(let provider, _, _, _), .people(let provider, _, _, _),
            .song(let provider, _, _, _), .comments(let provider, _, _),
            .folder(let provider, _, _), .artistSongs(let provider, _, _, _), .browse(let provider, _, _),
            .releases(let provider): provider
        case .library, .downloads, .recents: nil
        }
    }

    /// Whether both lead to one page. Links to a page may name it differently or lack its cover.
    func leads(to other: Route) -> Bool {
        switch (self, other) {
        case (.album(let provider, let id, _, _), .album(let otherProvider, let otherID, _, _)),
            (.playlist(let provider, let id, _, _), .playlist(let otherProvider, let otherID, _, _)),
            (.artist(let provider, let id, _, _), .artist(let otherProvider, let otherID, _, _)),
            (.profile(let provider, let id, _, _), .profile(let otherProvider, let otherID, _, _)),
            (.song(let provider, let id, _, _), .song(let otherProvider, let otherID, _, _)),
            (.comments(let provider, let id, _), .comments(let otherProvider, let otherID, _)),
            (.folder(let provider, let id, _), .folder(let otherProvider, let otherID, _)):
            provider == otherProvider && id == otherID
        case (
            .artistSongs(let provider, let id, _, let favorites),
            .artistSongs(let otherProvider, let otherID, _, let otherFavorites)
        ):
            provider == otherProvider && id == otherID && favorites == otherFavorites
        case (.browse(let provider, let page, _), .browse(let otherProvider, let otherPage, _)):
            provider == otherProvider && page == otherPage
        case (.people(let provider, let id, let circle, _), .people(let otherProvider, let otherID, let otherCircle, _)):
            provider == otherProvider && id == otherID && circle == otherCircle
        default: self == other
        }
    }
}

/// The page a route leads to.
struct RoutePage: View {
    let route: Route

    @Environment(AppModel.self) private var app

    var body: some View {
        switch route {
        case .album(let provider, let id, let name, let cover):
            AlbumPage(provider: provider, id: id, name: name, cover: cover, app: app)
        case .playlist(let provider, let id, let name, let cover):
            PlaylistPage(provider: provider, id: id, name: name, cover: cover, app: app)
        case .artist(let provider, let id, let name, let cover):
            ArtistPage(provider: provider, id: id, name: name, cover: cover, app: app)
        case .profile(let provider, let id, let name, let cover):
            ProfilePage(provider: provider, id: id, name: name, cover: cover, app: app)
        case .profileShelf(let provider, let id, let shelf, let name):
            ProfileShelfPage(provider: provider, id: id, shelf: shelf, name: name, app: app)
        case .people(let provider, let id, let circle, let name):
            PeopleView(provider: provider, id: id, circle: circle, name: name, core: app.core)
        case .song(let provider, let id, let name, let cover):
            SongPage(provider: provider, id: id, name: name, cover: cover, core: app.core)
        case .comments(let provider, let id, let name):
            CommentsPage(provider: provider, id: id, name: name, core: app.core)
        case .library(let shelf):
            LibraryShelfPage(shelf: shelf, app: app)
        case .downloads:
            DownloadsPage()
        case .recents:
            RecentsPage(app: app)
        case .folder(let provider, let id, let name):
            FolderPage(provider: provider, id: id, name: name, app: app)
        case .artistSongs(let provider, let id, let name, let favorites):
            ArtistSongsPage(provider: provider, id: id, name: name, favorites: favorites, app: app)
        case .browse(let provider, let page, let name):
            BrowseView(provider: provider, page: page, name: name, core: app.core)
        case .releases(let provider):
            ReleasesPage(provider: provider, core: app.core)
        }
    }
}

extension View {
    /// Marks a cover as the place a page grows out of when the link around it is tapped.
    func zoomSource(radius: CGFloat, round: Bool = false) -> some View {
        modifier(ZoomSource(radius: radius, round: round))
    }
}

private struct ZoomSource: ViewModifier {
    let radius: CGFloat
    let round: Bool

    @Environment(\.cardSource) private var source
    @Environment(\.card) private var card
    @Environment(\.cards) private var cards
    @Environment(\.tab) private var tab

    func body(content: Content) -> some View {
        if let source {
            content
                .opacity(source.lifted ? 0 : 1)
                .background { CardMark(source: source) }
                .onAppear {
                    (source.radius, source.round) = (radius, round)
                    (source.page, source.tab) = (card?.id, tab)
                    cards?.know(source)
                }
        } else {
            content
        }
    }
}

/// A link that opens a page from a cover, as a card or as a row.
struct PageLink<Label: View, Style: ButtonStyle>: View {
    let route: Route
    let style: Style
    @ViewBuilder var label: Label

    @Environment(Shell.self) private var shell
    @State private var source = CardSource()

    var body: some View {
        let _ = source.route = route
        Group {
            if let page = route.page {
                button.modifier(LiftedMenu(inset: 10, row: Style.self == RowPressStyle.self ? RowGround() : nil) {
                    PageActions(page: page)
                } face: {
                    label
                })
            } else {
                button
            }
        }
        .environment(\.cardSource, source)
    }

    private var button: some View {
        Button {
            shell.go(route, from: source)
        } label: {
            label
        }
        .buttonStyle(LitPress(style: style, cover: route.cover))
    }
}

/// The menu a held row or card opens. What is lifted has a dark backing, since the menu often
/// pushes it over other words, which would show between its own.
struct LiftedMenu<Items: View, Face: View>: ViewModifier {
    /// How far the backing reaches past what it backs.
    var inset: CGFloat = 0
    /// The ground of a row, which is the backing as well, so the row is lifted as it looked under the finger.
    var row: RowGround?
    @ViewBuilder let items: Items
    /// The row or the card once more, as it is lifted.
    @ViewBuilder let face: Face

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(\.growsRows) private var grows
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        if let row {
            menu(on: content.contentShape(.contextMenuPreview, row))
        } else {
            menu(on: content)
        }
    }

    private func menu(on held: some View) -> some View {
        held
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .contextMenu {
                items
            } preview: {
                if let row {
                    lifted
                        .padding(.horizontal, -row.inset)
                        .background(Theme.slab)
                        .contentShape(.contextMenuPreview, .smooth(RowGround.radius))
                } else {
                    lifted.padding(inset).background(Theme.slab)
                }
            }
    }

    /// The face with what it reads, since what is lifted stands outside the page and gets nothing
    /// from its environment.
    private var lifted: some View {
        face
            .environment(app)
            .environment(player)
            .environment(\.growsRows, grows)
            .environment(\.isLifted, true)
            .frame(width: width)
    }
}

extension PageLink where Style == PressStyle {
    init(route: Route, @ViewBuilder label: () -> Label) {
        self.init(route: route, style: PressStyle(scale: 0.96, dim: 0.85), label: label)
    }
}

private struct IsLiftedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the view is the copy a long press lifts, which brings a backing for it.
    var isLifted: Bool {
        get { self[IsLiftedKey.self] }
        set { self[IsLiftedKey.self] = newValue }
    }
}

private struct GrowsRowsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether rows get taller with the text size. The app's pages turn it on. The queue does not,
    /// since it works out where a dragged row lands from the fixed pitch.
    var growsRows: Bool {
        get { self[GrowsRowsKey.self] }
        set { self[GrowsRowsKey.self] = newValue }
    }
}

private struct PageAccentKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    /// The accent of the cover all songs of a page share, which an album page sets. The marked song
    /// takes it until the colours of its own cover are known, since numbered rows never load that one.
    var pageAccent: Color? {
        get { self[PageAccentKey.self] }
        set { self[PageAccentKey.self] = newValue }
    }
}

/// Colours the name of a song or its mark: `plain`, or the accent of its own cover while it is the
/// marked one.
struct MarkedInk: ViewModifier {
    let current: Bool
    var plain = Theme.title

    @Environment(Player.self) private var player
    @Environment(\.pageAccent) private var pageAccent

    func body(content: Content) -> some View {
        let ink = current ? player.markedAccent ?? pageAccent ?? plain : plain
        content.foregroundStyle(ink).animation(.easeOut(duration: 0.25), value: ink)
    }
}

extension Text {
    /// The title of a song whose end, such as the version in brackets, is fainter than the rest. The end
    /// keeps its colour on the marked song too.
    @MainActor init(_ title: String, faint end: String) {
        guard !end.isEmpty, title.hasSuffix(end) else {
            self.init(title)
            return
        }
        self.init("\(Text(title.dropLast(end.count)))\(Text(end).foregroundStyle(Theme.muted))")
    }
}

/// The one shape every row with a cover has: the cover, two lines and whatever stands at the end.
struct RowBody<End: View>: View {
    let title: String
    /// The end of `title` that is drawn fainter, as `Track.subtitle` names it.
    var subtitle = ""
    var detail = ""
    var cover: String?
    var icon = "music"
    var round = false
    var explicit = false
    var liked = false
    var downloaded = false
    /// Whether this is the playing song, whose cover dims under the mark of a playing one.
    var current = false
    var gutter: CGFloat = Theme.gutter
    @ViewBuilder var end: End

    @Environment(\.growsRows) private var grows
    @RowPitch private var pitch

    var body: some View {
        HStack(spacing: 14) {
            Cover(address: cover, icon: icon, round: round)
                .frame(width: Theme.art, height: Theme.art)
                .zoomSource(radius: Radius.thumb, round: round)
                .playingVeil(current)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(title, faint: subtitle)
                        .type(.calloutMedium)
                        .fadesOut(title)
                        .modifier(MarkedInk(current: current))
                    if explicit { ExplicitBadge() }
                    if liked {
                        LikedMark().transition(.scale.combined(with: .opacity))
                    }
                    if downloaded {
                        DownloadedMark().transition(.scale.combined(with: .opacity))
                    }
                }
                if !detail.isEmpty {
                    Text(detail).type(.footnote).foregroundStyle(Theme.muted).fadesOut(detail)
                }
            }
            Spacer(minLength: 0)
            end
        }
        .frame(height: grows ? pitch : Theme.pitch)
        .padding(.horizontal, gutter)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.25), value: current)
        .animation(.spring(duration: 0.3, bounce: 0.3), value: liked)
        .animation(.spring(duration: 0.3, bounce: 0.3), value: downloaded)
    }
}

extension RowBody where End == EmptyView {
    init(title: String, detail: String = "", cover: String?, icon: String = "music", round: Bool = false) {
        self.init(title: title, detail: detail, cover: cover, icon: icon, round: round) { EmptyView() }
    }
}

/// The small heart beside the title of a liked song.
private struct LikedMark: View {
    var body: some View {
        Icon("heart-filled", size: 11)
            .foregroundStyle(Theme.ink.opacity(0.42))
            .accessibilityElement()
            .accessibilityLabel(Words.liked)
    }
}

/// One song in a list. A tap plays it inside `queue`, so the rest of the list follows, and a
/// swipe to the right puts it next in the queue. A swipe to the left likes it or takes the like away.
struct TrackRow: View {
    enum Look {
        /// With its cover, the artist and, where asked, its length.
        case cover(time: Bool)
        /// With its place on the album and a line above it.
        case number(Int)
    }

    let track: Track
    /// The list the song plays on in from `index`. Without one it goes on with songs like it.
    var queue: [Track]?
    var index = 0
    var look = Look.cover(time: false)
    var origin: Origin?
    /// Hides the artist line on a page that is all one artist's.
    var showsArtist = true
    /// Off in a list of liked songs only, where a heart on every row says nothing.
    var showsLiked = true
    /// Off inside a deck, where a swipe turns the page.
    var swipes = true
    /// Draws the line over a numbered row, which the first row of a disc goes without.
    var ruled = true
    /// Takes this one play out of the listening history, for a row of it.
    var remove: (() -> Void)?
    /// What stands behind the artists, as the service a song of another account is from.
    var aside: String?

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @RowPitch private var pitch
    /// The cover, which the song's page grows out of when the menu opens that.
    @State private var source = CardSource()
    /// The height of a numbered line that names no artist.
    @ScaledMetric(relativeTo: .callout) private var line: CGFloat = 54

    private var current: Bool { player.plays(track) }

    var body: some View {
        let _ = source.route = track.songRoute
        Button {
            if current {
                player.toggle()
            } else if let queue {
                player.play(queue, at: index, from: origin)
            } else {
                player.radio(from: track)
            }
        } label: {
            face
        }
        .buttonStyle(RowPressStyle())
        .disabled(!track.playable)
        .opacity(track.playable ? 1 : 0.4)
        .modifier(LiftedMenu(row: RowGround()) {
            TrackActions(track: track, origin: origin, forget: remove, source: source)
        } face: {
            face
        })
        .environment(\.cardSource, source)
        .modifier(RowSwipe(track: track, enabled: swipes))
        .accessibilityActions {
            if track.playable { Button(Words.menuPlayNext1) { app.queue([track], .next) } }
            if app.canLike(track) {
                Button(HeartItem.words(on: app.isLiked(track))) { app.toggleLike(track) }
            }
        }
    }

    private var detail: String {
        [showsArtist ? track.artists : "", aside ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var face: some View {
        switch look {
        case .cover(let time):
            RowBody(
                title: track.name, subtitle: track.subtitle, detail: detail, cover: track.cover,
                explicit: track.explicit, liked: liked, downloaded: downloaded, current: current
            ) {
                if time, track.durationMs > 0 { length }
            }
        case .number(let number):
            numbered(number)
        }
    }

    private var liked: Bool { showsLiked && app.isLiked(track) }

    private var downloaded: Bool { app.downloads.state(of: track) == .done }

    private var length: some View {
        Text(clock(TimeInterval(track.durationMs) / 1000))
            .type(.footnote)
            .monospacedDigit()
            .foregroundStyle(Theme.muted)
    }

    private func numbered(_ number: Int) -> some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if current {
                    PlayingMark(playing: player.isPlaying, loading: player.wantsPlay, size: 18)
                        .modifier(MarkedInk(current: true))
                } else {
                    Text("\(number)").type(.subhead).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
            .frame(width: 32, alignment: .leading)
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(track.name, faint: track.subtitle)
                            .type(.calloutMedium)
                            .fadesOut(track.name)
                            .modifier(MarkedInk(current: current))
                        if track.explicit { ExplicitBadge() }
                        if liked { LikedMark() }
                        if downloaded { DownloadedMark() }
                    }
                    if showsArtist {
                        Text(track.artists).type(.footnote).foregroundStyle(Theme.muted).fadesOut(track.artists)
                    }
                }
                Spacer(minLength: 10)
                if track.durationMs > 0 { length }
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .top) {
                if ruled { Theme.hairline.frame(height: 0.5) }
            }
        }
        .frame(height: showsArtist ? pitch : max(54, line))
        .padding(.horizontal, Theme.gutter)
        .contentShape(Rectangle())
    }
}

/// Lets a row be pulled to the right to put its song next in the queue, and to the left to like it
/// or take the like away. The row follows the finger and the mark behind it lights up once letting
/// go will count. It stays put on a side the song has no use for.
private struct RowSwipe: ViewModifier {
    private enum Side { case queue, like }

    let track: Track
    let enabled: Bool

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @State private var pull: CGFloat = 0
    @State private var armed = false
    /// What the drag does, decided as it starts so that a finger turning back cannot do the other.
    @State private var side = Side.queue
    /// Whether the song was liked as the drag started, since the mark outlives the change.
    @State private var liked = false

    private static let reach: CGFloat = 72
    /// Where the title of a song begins on the screen. A pull to the right starts from there on and not
    /// from the cover, which lies too close to the edge that goes back.
    private static let title: CGFloat = 80

    func body(content: Content) -> some View {
        content
            .offset(x: pull)
            .background(alignment: side == .queue ? .leading : .trailing) {
                if pull != 0 {
                    Icon(mark, size: 21)
                        .foregroundStyle(armed ? player.palette.accent : Theme.muted)
                        .scaleEffect(armed ? 1.15 : mix(0.6, 1, min(1, abs(pull) / Self.reach)))
                        .opacity(min(1, abs(pull) / 40))
                        .frame(width: 21)
                        .padding(side == .queue ? .leading : .trailing, Theme.gutter + 6)
                        .animation(.spring(duration: 0.25, bounce: 0.5), value: armed)
                }
            }
            .gesture(
                AxisPan(
                    way: .sideways, enabled: enabled, allows: starts, lead: Self.title,
                    moved: { distance in
                        let far = max(0, side == .queue ? distance : -distance)
                        // It follows the finger to where it counts and drags behind it after that.
                        let shown = far < Self.reach ? far : Self.reach + (far - Self.reach) * 0.3
                        pull = side == .queue ? shown : -shown
                        let ready = far > Self.reach
                        if ready != armed {
                            armed = ready
                            Haptic.tap()
                        }
                    },
                    ended: { _, _ in
                        if armed {
                            switch side {
                            case .queue: app.queue([track], .next)
                            case .like: app.toggleLike(track)
                            }
                        }
                        armed = false
                        withAnimation(.spring(duration: 0.4, bounce: 0.2)) { pull = 0 }
                    }))
    }

    private var mark: String {
        switch side {
        case .queue: "list-start"
        case .like: liked ? "heart-off" : "heart"
        }
    }

    /// Takes the drag for the side it sets off to, if the song can do what that side is for.
    private func starts(_ speed: CGFloat) -> Bool {
        let next = speed < 0 ? Side.like : .queue
        guard next == .queue ? track.playable : app.canLike(track) else { return false }
        side = next
        liked = app.isLiked(track)
        return true
    }
}

/// The heading of a part of a page, with something small at its end where there is any.
struct SectionHead<End: View>: View {
    let title: String
    @ViewBuilder var end: End

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).type(.title3).foregroundStyle(Theme.title).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            end
        }
        .padding(.horizontal, Theme.gutter)
    }
}

extension SectionHead where End == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// A cover with two lines under it, for a shelf or a grid.
struct Card: View {
    let title: String
    let detail: String
    let cover: String?
    var round = false
    /// Whether this is the playing song's card, whose name takes the accent.
    var current = false
    var explicit = false

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 8) {
            Cover(address: cover, radius: Radius.card, icon: round ? "user-round" : "music", round: round)
                .zoomSource(radius: Radius.card, round: round)
            if round {
                // A name may be a little wider than its circle, up to where the next name starts. Its
                // second line hangs below the card, since a shelf is as high as its first card and
                // would shrink the circle to fit the name in.
                Text(" ")
                    .type(.footnote)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .top) {
                        Text(title)
                            .type(.footnoteMedium)
                            .foregroundStyle(Theme.body)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, -9)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(title)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(title).type(.subheadMedium).fadesOut(title).modifier(MarkedInk(current: current, plain: Theme.body))
                        if explicit { ExplicitBadge() }
                    }
                    if !detail.isEmpty {
                        Text(detail).type(.footnote).foregroundStyle(Theme.muted).fadesOut(detail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
    }
}

extension Album {
    /// The second line of an album's card: who made it, or what it is when nobody is named.
    var detail: String {
        artists.isEmpty ? released : artists
    }

    /// The year it came out, or nothing when the service does not say.
    var released: String { year > 0 ? String(year) : "" }

    var kindName: String {
        switch kind {
        case .album: Words.kindAlbum
        case .single: Words.releaseSingle
        case .compilation: Words.releaseCompilation
        case .ep: Words.releaseEp
        case .audiobook: Words.releaseAudiobook
        case .podcast: Words.releasePodcast
        }
    }
}

/// One card of a shelf, whatever it holds. A song plays and goes on with songs like it, a station
/// starts, and anything else opens its page.
struct ItemCard: View {
    let item: Item
    /// Whether an album says who made it.
    var credits = true
    /// Whether an album is a version of another, which its year and the explicit mark tell apart.
    var versions = false

    @Environment(Player.self) private var player

    var body: some View {
        switch item {
        case .album(let album):
            PageLink(route: album.route) {
                Card(
                    title: album.name, detail: versions ? album.released : credits ? album.detail : "",
                    cover: album.cover, explicit: versions && album.explicit)
            }
        case .playlist(let playlist):
            PageLink(route: playlist.route) {
                Card(title: playlist.name, detail: playlist.maker, cover: playlist.cover)
            }
        case .artist(let artist):
            PageLink(route: artist.route) { Card(title: artist.name, detail: "", cover: artist.cover, round: true) }
        case .track(let track):
            let current = player.plays(track)
            Button {
                if current { player.toggle() } else { player.radio(from: track) }
            } label: {
                Card(title: track.name, detail: track.artists, cover: track.cover, current: current)
            }
            .buttonStyle(PressStyle(scale: 0.96, dim: 0.85))
            .modifier(LiftedMenu(inset: 10) {
                TrackActions(track: track)
            } face: {
                Card(title: track.name, detail: track.artists, cover: track.cover, current: current)
            })
        case .station(let station):
            StationButton(station: station, style: PressStyle(scale: 0.96, dim: 0.85)) {
                Card(title: station.name, detail: Words.kindProviderStation, cover: station.cover)
            }
        case .genre(let genre):
            GenreTile(genre: genre)
        case .account(let account):
            PageLink(route: account.route) { Card(title: account.name, detail: "", cover: account.cover, round: true) }
        }
    }
}

/// Starts a station, or holds it and goes on while it is what plays. It stays dimmed like under a
/// finger while its songs are read.
private struct StationButton<Face: View, Style: ButtonStyle>: View {
    let station: Station
    let style: Style
    @ViewBuilder let face: Face

    @Environment(Player.self) private var player

    var body: some View {
        let origin = station.origin
        let own = player.plays(origin)
        Button {
            Haptic.tap()
            if own { player.toggle() } else { player.play(station) }
        } label: {
            face
                .opacity(player.opening == origin ? 0.6 : 1)
                .animation(.easeOut(duration: 0.2), value: player.opening == origin)
        }
        .buttonStyle(style)
        .accessibilityLabel("\(station.name), \(Words.kindProviderStation)")
        .accessibilityHint(own && player.wantsPlay ? Words.playPause : Words.commonPlay)
    }
}

/// One row of a list that mixes songs with pages, as Quick picks does. Each row stands alone, so a
/// song goes on with songs like it and not with the rows after it.
struct ItemRow: View {
    let item: Item

    var body: some View {
        switch item {
        case .track(let track):
            TrackRow(track: track, swipes: false)
        case .album(let album):
            link(album.route) {
                RowBody(title: album.name, detail: joined(album.kindName, album.artists), cover: album.cover)
            }
        case .playlist(let playlist):
            link(playlist.route) {
                RowBody(title: playlist.name, detail: joined(Words.kindPlaylist, playlist.maker), cover: playlist.cover)
            }
        case .artist(let artist):
            link(artist.route) {
                RowBody(title: artist.name, detail: Words.kindArtist, cover: artist.cover, icon: "user-round", round: true)
            }
        case .station(let station):
            StationButton(station: station, style: RowPressStyle()) {
                RowBody(title: station.name, detail: Words.kindProviderStation, cover: station.cover)
            }
        case .genre(let genre):
            GenreTile(genre: genre).padding(.horizontal, Theme.gutter)
        case .account(let account):
            link(account.route) {
                RowBody(title: account.name, detail: Words.userEyebrow, cover: account.cover, icon: "user-round", round: true)
            }
        }
    }

    private func link(_ route: Route, @ViewBuilder label: () -> some View) -> some View {
        PageLink(route: route, style: RowPressStyle(), label: label)
    }

    private func joined(_ kind: String, _ who: String) -> String {
        who.isEmpty ? kind : "\(kind) · \(who)"
    }
}

extension Item {
    var key: String {
        switch self {
        case .track(let track): "t:" + track.id
        case .album(let album): "a:" + album.id
        case .playlist(let playlist): "p:" + playlist.id
        case .artist(let artist): "r:" + artist.id
        case .genre(let genre): "g:" + genre.id
        case .station(let station): "s:" + station.id
        case .account(let account): "u:" + account.id
        }
    }

    var track: Track? {
        if case .track(let track) = self { return track }
        return nil
    }

    /// What it is called.
    var name: String {
        switch self {
        case .track(let track): track.name
        case .album(let album): album.name
        case .playlist(let playlist): playlist.name
        case .artist(let artist): artist.name
        case .genre(let genre): genre.name
        case .station(let station): station.name
        case .account(let account): account.name
        }
    }

    /// The account it belongs to.
    var provider: String {
        switch self {
        case .track(let track): track.provider
        case .album(let album): album.provider
        case .playlist(let playlist): playlist.provider
        case .artist(let artist): artist.provider
        case .genre(let genre): genre.provider
        case .station(let station): station.provider
        case .account(let account): account.provider
        }
    }
}

/// Rows in columns of five that turn sideways a column at a time, with the edge of the next one
/// in sight.
struct Deck<Element, RowContent: View>: View {
    let items: [Element]
    @ViewBuilder var row: (Int, Element) -> RowContent

    @RowPitch private var pitch

    private static var rows: Int { 5 }
    /// How much of the next column shows, with the gutter before it.
    private static var peek: CGFloat { 60 }

    var body: some View {
        let columns = (items.count + Self.rows - 1) / Self.rows
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(0..<columns, id: \.self) { column in
                    VStack(spacing: 0) {
                        ForEach(column * Self.rows..<min(items.count, (column + 1) * Self.rows), id: \.self) { index in
                            row(index, items[index])
                        }
                    }
                    // A row brings a gutter for both of its ends and only the first one counts here.
                    .padding(.trailing, columns > 1 ? -Theme.gutter : 0)
                    .containerRelativeFrame(.horizontal) { width, _ in columns > 1 ? width - Self.peek : width }
                }
            }
            .scrollTargetLayout()
            // Lets the last column come to the same edge as the others.
            .padding(.trailing, columns > 1 ? Self.peek : 0)
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollIndicators(.hidden)
        .frame(height: CGFloat(min(items.count, Self.rows)) * pitch)
    }
}

/// A titled row of cards that scrolls sideways.
struct ShelfView: View {
    let title: String
    let items: [Item]
    /// Draws the artists as small faces rather than cards.
    var faces = false
    /// Whether the albums say who made them, which a shelf of one artist's has no need for.
    var credits = true
    /// Whether the albums are versions of the one the page shows.
    var versions = false
    /// The page with the rest of the shelf, which its heading opens.
    var more: Route?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHead(title: title, more: more)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: faces ? 20 : 14) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        ItemCard(item: item, credits: credits, versions: versions)
                            .frame(width: faces ? Theme.face : Theme.cardWidth)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Theme.gutter)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}
