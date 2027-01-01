import SwiftUI

/// Receives the results of one search from the core's thread as they come in.
private final class ResultsSink: SearchSink, @unchecked Sendable {
    private let deliver: @MainActor (SearchResults) -> Void
    private let lock = NSLock()
    private var held: SearchResults?

    /// The last results that came.
    var last: SearchResults? { lock.withLock { held } }

    init(_ deliver: @escaping @MainActor (SearchResults) -> Void) { self.deliver = deliver }

    func results(results: SearchResults) {
        lock.withLock { held = results }
        Task { @MainActor in deliver(results) }
    }
}

/// The genres of a service with a search field over them. A tap on the field takes it to the top of the
/// screen, where it turns into glass over what was searched for before and then over what is found.
struct SearchPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @State private var query = ""
    @State private var load: Load<SearchResults>?
    /// The session and the words that `load` answers.
    @State private var answered: (session: String, text: String) = ("", "")
    /// Whether more of the answer is on its way.
    @State private var searching = false
    /// What the service files its music under, and the session that was read in.
    @State private var genres: (session: String, list: [Genre]) = ("", [])
    @State private var attempt = 0
    @State private var asked: [String] = UserDefaults.standard.stringArray(forKey: "searches") ?? []
    @State private var rise = SearchRise()
    @State private var offset = PageOffset()

    var body: some View {
        ZStack(alignment: .top) {
            page.modifier(SearchLeaves(rise: rise))
            pane.modifier(SearchComes(rise: rise))
            SearchField(query: $query, rise: rise, submit: keep, close: close)
                .modifier(SearchClimbs(rise: rise, open: open))
        }
        .task(id: "\(app.session)#\(attempt)#\(words)") { await search() }
        .task(id: "\(app.session)#\(app.downloads.returns)") { await readGenres() }
        .onChange(of: shell.ascents[.search]) { open() }
    }

    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var page: some View {
        TabPage(title: Words.commonSearch, lift: { rise.above }) {
            SearchFace()
                .background(Theme.surface, in: Capsule())
                .contentShape(Capsule())
                .onTapGesture(perform: open)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isSearchField)
                .accessibilityAction(.default, open)
                .modifier(SearchSeat(rise: rise))
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(PageSpace.content)).minY } action: { rise.place = $0 }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 20)
            ZStack(alignment: .top) {
                if genres.session != app.session {
                    Ghosts { GhostTiles() }.transition(.opacity)
                } else if !genres.list.isEmpty {
                    GenreGrid(genres: genres.list).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.easeOut(duration: 0.25), value: genres.session == app.session)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            rise.scrolled = y
        }
        // The field is in its place long before its spring rests, and must not stay behind when the page goes.
        .onScrollPhaseChange { _, phase in
            if phase == .interacting, rise.lifted, !rise.opened { rise.land() }
        }
    }

    /// What lies under the open field: the searches before this one, or what this one finds.
    private var pane: some View {
        ScrollView {
            ZStack(alignment: .top) {
                if let load {
                    LoadView(load: load, retry: { attempt += 1 }, waiting: { ghosts }) { found in results(found) }
                        .padding(.top, 8)
                        .transition(.opacity)
                } else if !asked.isEmpty {
                    earlier.transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.easeOut(duration: 0.2), value: load == nil)
            // Moved inside the scroll view, which would work out its insets anew if it moved itself.
            .modifier(Lifted { -rise.below })
        }
        .contentMargins(.top, SearchField.height + 12, for: .scrollContent)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            offset.y = y
        }
        .rootPage()
        .ownEdge()
        .overlay(alignment: .top) { SearchShade(offset: offset) }
        .headroom()
        .scrollDismissesKeyboard(.immediately)
        // A tap puts the keyboard away and still does what it was meant for.
        .simultaneousGesture(TapGesture().onEnded { shell.dropKeyboard() })
    }

    /// Takes the field to the top of the screen and gives it the keyboard.
    private func open() {
        if !rise.opened, load != nil { load = nil }
        shell.unfold()
        rise.open()
    }

    /// Ends the search and puts the field back into the page.
    private func close() {
        shell.dropKeyboard()
        if !query.isEmpty { query = "" }
        // What was found fades out with the search and goes once nobody sees it.
        rise.close { if load != nil { load = nil } }
    }

    /// What was searched for before, a tap away from being searched again.
    private var earlier: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Words.searchRecent).type(.footnoteSemi).foregroundStyle(Theme.muted).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeOut(duration: 0.25)) { asked = [] }
                    UserDefaults.standard.removeObject(forKey: "searches")
                } label: {
                    Text(Words.commonClear).type(.footnoteMedium).foregroundStyle(Theme.body)
                        .contentShape(Rectangle().inset(by: -13))
                }
                .buttonStyle(PressStyle(scale: 0.95))
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 6)
            .padding(.bottom, 4)
            ForEach(asked, id: \.self) { text in
                Button {
                    query = text
                } label: {
                    HStack(spacing: 14) {
                        Icon("search", size: 17).foregroundStyle(Theme.muted)
                        Text(text).type(.callout).foregroundStyle(Theme.body).fadesOut(text)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48)
                    .padding(.horizontal, Theme.gutter)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .rowActions([
                    RowAction(title: Words.searchForget, icon: "trash-2", destroys: true, leaves: true) { forget(text) }
                ])
            }
        }
    }

    @ViewBuilder private func results(_ found: SearchResults) -> some View {
        if found.isEmpty {
            if searching {
                Ghosts { ghosts }
            } else {
                Notice(icon: "search", title: Words.libraryNoMatches).padding(.top, 70)
            }
        } else {
            let rest = found.rest
            let here = [!rest.tracks.isEmpty, !rest.artists.isEmpty, !rest.albums.isEmpty, !rest.playlists.isEmpty]
            // While the kinds land one by one only those with nothing missing above them show.
            let ready = searching ? here.firstIndex(of: false) ?? here.count : here.count
            LazyVStack(alignment: .leading, spacing: 28) {
                if let best = found.best {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHead(Words.searchBestMatch)
                        BestMatch(item: best)
                    }
                }
                if here[0] {
                    VStack(alignment: .leading, spacing: 7) {
                        SectionHead(Words.navSongs)
                        Deck(items: rest.tracks) { _, track in
                            TrackRow(track: track, swipes: false)
                        }
                    }
                }
                if here[1], ready > 1 {
                    ShelfView(title: Words.navArtists, items: rest.artists.map { .artist(artist: $0) }, faces: true)
                }
                if here[2], ready > 2 {
                    ShelfView(title: Words.navAlbums, items: rest.albums.map { .album(album: $0) })
                }
                if here[3], ready > 3 {
                    ShelfView(title: Words.navPlaylists, items: rest.playlists.map { .playlist(playlist: $0) })
                }
                if ready == 0 {
                    Ghosts { GhostDeck() }
                } else if ready < here.count {
                    Ghosts { GhostShelf(faces: ready == 1, head: 90) }
                }
            }
            .simultaneousGesture(TapGesture().onEnded(keep))
        }
    }

    private var ghosts: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                GhostHead()
                RoundedRectangle.smooth(Radius.thumb + 10).fill(Theme.ink.opacity(0.07)).frame(height: 96)
                    .padding(.horizontal, Theme.gutter)
            }
            GhostDeck()
        }
    }

    /// Remembers what was searched for once it led somewhere.
    private func keep() {
        let text = words
        guard !text.isEmpty else { return }
        asked = Array(([text] + asked.filter { $0.caseInsensitiveCompare(text) != .orderedSame }).prefix(10))
        UserDefaults.standard.set(asked, forKey: "searches")
    }

    /// Drops one of the recent searches. The heading goes with the last.
    private func forget(_ text: String) {
        withAnimation(.easeOut(duration: 0.25)) { asked.removeAll { $0 == text } }
        UserDefaults.standard.set(asked, forKey: "searches")
    }

    /// Asks the core, which waits for a pause in the typing by itself. The library's own songs are
    /// ranked at once and each kind the service finds joins them as it lands.
    private func search() async {
        let text = words
        let session = app.session
        guard let core = app.core, let slug = app.active?.slug else { return }
        guard !text.isEmpty else {
            // A search that is closing fades out with what it shows.
            if rise.opened { load = nil }
            searching = false
            try? await core.search(provider: slug, query: "", sink: ResultsSink { _ in })
            return
        }
        if load?.value != nil {
            // The page came back from under another one, or only a space was typed.
            if answered == (session, text), !searching { return }
            if answered.session != session { load = .loading }
        } else {
            load = .loading
        }
        if core.leadsElsewhere(provider: slug, text: text) {
            // A link may still be growing under the listener's fingers.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            query = ""
            // One this page has answered is left over from the account before.
            if text != answered.text { app.open(link: text) }
            return
        }
        searching = true
        let sink = ResultsSink { found in
            guard searching, session == app.session, text == words else { return }
            answered = (session, text)
            load = .loaded(found)
        }
        do {
            try await core.search(provider: slug, query: text, sink: sink)
            guard !Task.isCancelled, session == app.session, text == words else { return }
            searching = false
            answered = (session, text)
            if let found = sink.last { load = .loaded(found) }
        } catch {
            guard !Task.isCancelled, session == app.session, text == words else { return }
            searching = false
            // Songs of the library may fit even when the service did not answer.
            if let found = sink.last, !found.isEmpty { return }
            load = .failed(error.reason)
        }
    }

    private func readGenres() async {
        let session = app.session
        guard let core = app.core, let slug = app.active?.slug, genres.session != session || genres.list.isEmpty else { return }
        let found = try? await core.genres(provider: slug)
        guard !Task.isCancelled, session == app.session else { return }
        genres = (session, found ?? [])
    }
}

/// What a search field shows with nothing in it, in the measures of every search field of this page.
private struct SearchFace<Field: View>: View {
    @ViewBuilder var field: Field

    var body: some View {
        HStack(spacing: 10) {
            Icon("search", size: 18).foregroundStyle(Theme.muted)
            field.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 16)
        .frame(height: SearchField.height)
    }
}

extension SearchFace where Field == SearchPrompt {
    init() { self.init { SearchPrompt() } }
}

/// The desktop's question, or one word where larger text would cut it off.
private struct SearchPrompt: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Text(typeSize > .xLarge ? Words.commonSearch : Words.searchPlaceholder)
            .type(.body)
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
    }
}

/// The field at the top of an open search. Its right end stays behind as the button that closes the
/// search while the rest draws back from it, and both turn from the page's surface into glass.
struct SearchField: View {
    @Binding var query: String
    let rise: SearchRise
    let submit: () -> Void
    let close: () -> Void

    @FocusState private var typing: Bool

    static let height: CGFloat = 46
    static let gap: CGFloat = 10

    var body: some View {
        ZStack(alignment: .trailing) {
            SearchGround(rise: rise).accessibilityHidden(true)
            Button(action: close) {
                Icon("x", size: 19, weight: 2.2)
                    .foregroundStyle(Theme.title)
                    .modifier(CrossShows(rise: rise))
                    .frame(width: Self.height, height: Self.height)
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale: 0.85))
            .accessibilityLabel(Words.devicesJamCodeClose)
            SearchFace {
                HStack(spacing: 0) {
                    TextField(Words.commonSearch, text: $query, prompt: Text(" "))
                        .type(.body)
                        .foregroundStyle(Theme.title)
                        .focused($typing)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit(submit)
                        .accessibilityLabel(Words.commonSearch)
                        .overlay(alignment: .leading) {
                            if query.isEmpty { SearchPrompt().allowsHitTesting(false).accessibilityHidden(true) }
                        }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            typing = true
                        } label: {
                            Icon("x", size: 11, weight: 3)
                                .foregroundStyle(Theme.title)
                                .frame(width: 20, height: 20)
                                .background(Theme.ink.opacity(0.16), in: Circle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale: 0.85))
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                        .accessibilityLabel(Words.commonClear)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: query.isEmpty)
            }
            .contentShape(Capsule())
            .onTapGesture { typing = true }
            .modifier(DrawsBack(rise: rise))
        }
        .padding(.horizontal, Theme.gutter)
        .onChange(of: rise.calls) { typing = true }
    }
}

/// The cross in the button that stays behind.
private struct CrossShows: ViewModifier {
    let rise: SearchRise

    func body(content: Content) -> some View {
        content.scaleEffect(mix(0.6, 1, rise.share)).opacity(rise.share)
    }
}

/// Leaves room for the button at the right end.
private struct DrawsBack: ViewModifier {
    let rise: SearchRise

    func body(content: Content) -> some View {
        content.padding(.trailing, max(0, rise.share) * (SearchField.height + SearchField.gap))
    }
}

/// Takes the page's surface off the glass.
private struct SurfaceGoes: ViewModifier {
    let rise: SearchRise

    func body(content: Content) -> some View { content.opacity(1 - rise.share) }
}

/// What the field and the button stand on. The glass is there all along under the page's surface, which
/// fades off it, since glass itself comes and goes in one step. Both are pieces of their own behind the
/// text, as glass would draw its bright edge over a surface that is part of it.
private struct SearchGround: View {
    let rise: SearchRise

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: SearchField.gap) {
                // Tinted with the surface it grows out of, so a bright cover under it leaves the words readable.
                pieces { Color.clear.glassEffect(.regular.tint(Theme.surface.opacity(0.6)), in: $0) }
            }
            pieces { $0.fill(Theme.surface) }.compositingGroup().modifier(SurfaceGoes(rise: rise))
        } else {
            pieces { $0.fill(Theme.surface) }
        }
    }

    private func pieces(@ViewBuilder _ piece: @escaping (Capsule) -> some View) -> some View {
        ZStack(alignment: .trailing) {
            piece(Capsule()).frame(width: SearchField.height)
            piece(Capsule()).modifier(DrawsBack(rise: rise))
        }
        .frame(height: SearchField.height)
    }
}

/// The shade behind the clock and the open field once something lies under them. It leaves enough of that
/// for the glass to show.
private struct SearchShade: View {
    let offset: PageOffset

    var body: some View {
        LinearGradient(
            stops: [.init(color: Theme.background, location: 0.35), .init(color: Theme.background.opacity(0), location: 1)],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: SearchField.height + 14)
        .ignoresSafeArea()
        .opacity(segment(offset.y, 2, 30))
        .allowsHitTesting(false)
    }
}

extension SearchResults {
    /// Whether nothing was found. An account a link points at stands among no kind, only as what fits best.
    var isEmpty: Bool {
        best == nil && tracks.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty
    }

    /// The results without the one that fits best, which stands above them.
    var rest: SearchResults {
        var rest = self
        switch best {
        case .track(let track): rest.tracks.removeAll { $0.id == track.id }
        case .album(let album): rest.albums.removeAll { $0.id == album.id }
        case .artist(let artist): rest.artists.removeAll { $0.id == artist.id }
        case .playlist(let playlist): rest.playlists.removeAll { $0.id == playlist.id }
        case .genre, .station, .account, nil: break
        }
        return rest
    }
}

/// What fits the search best, larger than the rows under it. A song goes on with songs like it.
private struct BestMatch: View {
    let item: Item

    @Environment(Player.self) private var player

    var body: some View {
        switch item {
        case .track(let track):
            Button {
                if player.plays(track) {
                    player.toggle()
                } else {
                    player.radio(from: track)
                }
            } label: {
                card(track.name, Words.kindSong, track.artists, track.cover, current: player.plays(track))
            }
            .buttonStyle(PressStyle(scale: 0.98, dim: 0.85))
            .disabled(!track.playable)
            .modifier(LiftedMenu {
                TrackActions(track: track)
            } face: {
                card(track.name, Words.kindSong, track.artists, track.cover, current: player.plays(track))
            })
        case .album(let album):
            PageLink(route: album.route) { card(album.name, album.kindName, album.artists, album.cover) }
        case .playlist(let playlist):
            PageLink(route: playlist.route) { card(playlist.name, Words.kindPlaylist, playlist.maker, playlist.cover) }
        case .artist(let artist):
            PageLink(route: artist.route) { card(artist.name, Words.kindArtist, "", artist.cover, round: true) }
        case .account(let account):
            PageLink(route: account.route) { card(account.name, Words.userEyebrow, "", account.cover, round: true) }
        case .genre(let genre):
            GenreTile(genre: genre).padding(.horizontal, Theme.gutter)
        // No search finds a station.
        case .station: EmptyView()
        }
    }

    private func card(
        _ title: String, _ kind: String, _ who: String, _ cover: String?, round: Bool = false, current: Bool = false
    ) -> some View {
        HStack(spacing: 14) {
            Cover(address: cover, icon: round ? "user-round" : "music", round: round)
                .frame(width: 76, height: 76)
                .zoomSource(radius: Radius.thumb, round: round)
                .playingVeil(current, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.headline).lineLimit(2).multilineTextAlignment(.leading).modifier(MarkedInk(current: current))
                Text(who.isEmpty ? kind : "\(kind) · \(who)").type(.footnote).foregroundStyle(Theme.muted).fadesOut(who.isEmpty ? kind : "\(kind) · \(who)")
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background { Panel() }
        .contentShape(Rectangle())
        .padding(.horizontal, Theme.gutter)
    }

    /// What the card stands on in the page. Lifted, it stands on the backing of its menu instead.
    private struct Panel: View {
        @Environment(\.isLifted) private var lifted

        var body: some View {
            if !lifted { RoundedRectangle.smooth(Radius.thumb + 10).fill(Theme.surface) }
        }
    }
}
