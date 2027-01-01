import SwiftUI

/// The parts of a song under its buttons, one after another. Each one is a view of its own that keeps no space
/// when it has nothing, and none shows before all above it have answered, so what is read never moves.
struct SongSections: View {
    let song: SongModel

    /// The space between two parts.
    static let spacing: CGFloat = 32

    @Environment(AppModel.self) private var app
    @Environment(\.holdsContent) private var holds

    var body: some View {
        let talk = song.track.flatMap { app.discussions.of($0, core: app.core) }
        // A song that was read before has its parts at hand while its page still opens.
        let begins = !holds && song.stands(.notes)
        VStack(alignment: .leading, spacing: Self.spacing) {
            if song.features.waveform, let track = song.track { SongWaveSection(track: track, talk: talk) }
            if begins {
                if let words = song.notes?.description, !words.isEmpty, let track = song.track {
                    SongDescription(parts: words, track: track).transition(.opacity)
                }
            } else if song.features.comments {
                // The services with comments are the ones whose uploaders write something.
                Ghosts {
                    VStack(alignment: .leading, spacing: Self.spacing) {
                        GhostText().padding(.horizontal, Theme.gutter)
                        VStack(alignment: .leading, spacing: 4) {
                            GhostHead()
                            GhostComments()
                        }
                    }
                }
                .transition(.opacity)
            } else {
                albumGhost
            }
            // Its heading would move with the length of what stands over it.
            if begins, let talk {
                SongCommentsSection(talk: talk).transition(.opacity)
            }
            if begins, talk == nil || talk?.ready == true || talk?.failure != nil {
                rest
            }
        }
        .animation(.easeOut(duration: 0.25), value: song.settled)
        .animation(.easeOut(duration: 0.25), value: holds)
        .animation(.easeOut(duration: 0.25), value: talk?.ready)
        .task(id: talk?.track.key) { await talk?.need() }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 24)
    }

    @ViewBuilder private var albumGhost: some View {
        if song.track?.albumId != nil {
            Ghosts {
                VStack(alignment: .leading, spacing: 7) {
                    GhostHead(width: 180)
                    GhostNumbers(count: 5)
                }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder private var rest: some View {
        if song.stands(.detail) {
            if let detail = song.detail { SongPlaceSection(detail: detail).transition(.opacity) }
        } else {
            albumGhost
        }
        if song.stands(.people), let credits = song.people?.credits, !credits.isEmpty {
            SongCreditsSection(groups: credits, provider: song.provider).transition(.opacity)
        }
        if song.stands(.similar) {
            if let songs = song.similar, !songs.isEmpty, let track = song.track {
                SongSimilar(songs: songs, track: track).transition(.opacity)
            }
        } else if song.stands(.detail), song.features.similar {
            Ghosts { GhostDeck() }.transition(.opacity)
        }
        if song.stands(.listening) {
            if let track = song.track { SongYours(track: track, listening: song.listening).transition(.opacity) }
            if let detail = song.detail { SongPrint(detail: detail, label: song.notes?.label).transition(.opacity) }
        }
    }
}

/// The waveform with the comments along it, from margin to margin.
private struct SongWaveSection: View {
    let track: Track
    let talk: Discussion?

    @Environment(AppModel.self) private var app
    @Environment(\.pageAccent) private var accent

    var body: some View {
        SongWave(
            track: track, width: UIScreen.main.bounds.width - Theme.gutter * 2, talk: talk,
            accent: accent ?? Palette.neutral.accent, core: app.core
        ) { comment in
            talk?.sought = comment.parent ?? comment.id
            app.showComments(on: track)
        }
        .padding(.horizontal, Theme.gutter)
    }
}

/// What the uploader wrote about a song. A time in it plays the song from there and an address opens.
struct SongDescription: View {
    let parts: [DescriptionPart]
    let track: Track

    @Environment(Player.self) private var player

    private static let scheme = "sonora-moment"

    var body: some View {
        FoldedText(Text(words), lines: 6, style: .subhead)
            .foregroundStyle(Theme.body)
            .tint(Theme.title)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == Self.scheme else { return .systemAction }
                if let at = Double(url.absoluteString.dropFirst(Self.scheme.count + 1)) {
                    Haptic.tap()
                    player.play(track, from: at / 1000)
                }
                return .handled
            })
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
    }

    private var words: AttributedString {
        func linked(_ text: String, _ address: String) -> AttributedString {
            var link = AttributedString(text)
            link.link = URL(string: address)
            link.font = .custom("Inter-Medium", size: 15, relativeTo: .subheadline)
            return link
        }
        return parts.reduce(into: AttributedString()) { whole, part in
            switch part {
            case .text(let text): whole += AttributedString(text)
            case .link(let text, let url): whole += linked(text, url)
            case .moment(let text, let at): whole += linked(text, "\(Self.scheme):\(at)")
            }
        }
    }
}

/// The first comments on a song with the way to all of them, and nothing for a song nobody commented on.
struct SongCommentsSection: View {
    let talk: Discussion

    @Environment(AppModel.self) private var app
    @State private var deleting: SongComment?

    private static let shown = 3

    var body: some View {
        let threads = talk.sheet.threads.prefix(Self.shown)
        Group {
            if talk.failure == nil, !talk.ready || !threads.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SectionHead(title: Words.commentsTitle) {
                        if let count = talk.sheet.count {
                            Text(short(count)).type(.footnoteMedium).monospacedDigit().foregroundStyle(Theme.muted)
                                .accessibilityLabel(Words.commentsCount(count))
                        }
                    }
                    if talk.ready {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(threads, id: \.comment.id) { thread in
                                CommentRow(
                                    comment: thread.comment, talk: talk, lines: 3, reply: talk.writable ? { answer(thread.comment) } : nil,
                                    delete: { deleting = thread.comment }
                                )
                                .padding(.vertical, CommentRow.spacing / 2)
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                        .transition(.opacity)
                    } else {
                        Ghosts { GhostComments(count: Self.shown) }.transition(.opacity)
                    }
                    WideButton(title: Words.commonShowAll) { app.showComments(on: talk.track) }
                        .opacity(talk.ready ? 1 : 0)
                        .padding(.top, 6)
                }
                .modifier(DeleteComment(comment: $deleting, talk: talk))
                .modifier(TellsTrouble(talk: talk))
            }
        }
        .task(id: talk.track.key) { await talk.need() }
    }

    private func answer(_ comment: SongComment) {
        talk.answer(comment)
        app.showComments(on: talk.track)
    }
}

/// The songs around this one on its album, or the album alone where it stands on that by itself.
struct SongPlaceSection: View {
    let detail: SongDetail

    var body: some View {
        if let album = detail.album {
            if let place = detail.place {
                VStack(alignment: .leading, spacing: 7) {
                    ShelfHead(title: Words.songOnAlbum(album: album.name), more: album.route)
                    VStack(spacing: 0) {
                        ForEach(Int(place.shownFrom)..<Int(place.shownTo), id: \.self) { index in
                            row(place, index, on: album)
                        }
                    }
                }
            } else {
                ItemRow(item: .album(album: album))
            }
        }
    }

    private func row(_ place: SongPlace, _ index: Int, on album: Album) -> some View {
        let track = place.tracks[index]
        let here = index == Int(place.at)
        return TrackRow(
            track: track, queue: place.tracks, index: index,
            look: .number(track.trackNumber > 0 ? Int(track.trackNumber) : index + 1),
            origin: Origin(kind: .album, id: album.id, name: album.name),
            showsArtist: !track.artists.isEmpty && track.artists != album.artists,
            // No line runs into the ground of the open song.
            ruled: index > Int(place.shownFrom) && !here && index != Int(place.at) + 1
        )
        .background { if here { RowGround().fill(Theme.ink.opacity(0.07)) } }
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

/// Who made a song, under what they did. A tap opens the page of whoever has one.
struct SongCreditsSection: View {
    let groups: [CreditGroup]
    let provider: String

    @State private var whole = false

    private static let shown = 5
    private static let face: CGFloat = 40

    /// The groups with as many people as show, and no group without any.
    private var visible: [CreditGroup] {
        guard !whole else { return groups }
        var left = Self.shown
        return groups.compactMap { group in
            let people = Array(group.people.prefix(left))
            left -= people.count
            return people.isEmpty ? nil : CreditGroup(roles: group.roles, people: people)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead(Words.songCredits)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(visible.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: 2) {
                        if !group.roles.isEmpty {
                            Text(group.roles.map(Words.translated).joined(separator: ", "))
                                .type(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, Theme.gutter)
                        }
                        ForEach(Array(group.people.enumerated()), id: \.offset) { _, person in link(person) }
                    }
                }
            }
            if groups.reduce(0, { $0 + $1.people.count }) > Self.shown, !whole {
                WideButton(title: Words.commonShowAll) { withAnimation(.smooth(duration: 0.35)) { whole = true } }
            }
        }
    }

    @ViewBuilder private func link(_ person: CreditedPerson) -> some View {
        if let id = person.artistId, !id.isEmpty {
            PageLink(route: .artist(provider: provider, id: id, name: person.name, cover: person.cover), style: RowPressStyle()) {
                row(person)
            }
        } else {
            row(person)
        }
    }

    private func row(_ person: CreditedPerson) -> some View {
        HStack(spacing: 12) {
            Cover(address: person.cover, icon: "user-round", round: true)
                .frame(width: Self.face, height: Self.face)
                .zoomSource(radius: Self.face / 2, round: true)
            Text(person.name).type(.calloutMedium).foregroundStyle(Theme.title).fadesOut(person.name)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, Theme.gutter)
        .contentShape(Rectangle())
    }
}

/// The songs the radio of this one begins with, which play as that radio does.
struct SongSimilar: View {
    let songs: [Track]
    let track: Track

    var body: some View {
        let origin = Origin(kind: .radio, id: track.id, name: track.name)
        VStack(alignment: .leading, spacing: 7) {
            SectionHead(Words.songSimilar)
            Deck(items: songs) { index, song in
                TrackRow(track: song, queue: songs, index: index, look: .cover(time: true), origin: origin, swipes: false)
            }
        }
    }
}

/// What the listener has to do with a song. It is not there for one they neither played nor kept.
struct SongYours: View {
    let track: Track
    let listening: SongListening?

    @Environment(AppModel.self) private var app

    private struct Fact {
        let icon: String
        let words: String
        var detail: String?
    }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if let listening, listening.plays > 0 {
            facts.append(
                Fact(
                    icon: "play", words: Words.songYoursPlays(listening.plays),
                    detail: listening.lastPlayed.map { age(of: $0) }))
        }
        if app.isLiked(track), let liked = listening?.likedAt {
            let date = Date(timeIntervalSince1970: TimeInterval(liked)).formatted(date: .long, time: .omitted)
            facts.append(Fact(icon: "heart", words: Words.songYoursLiked(date: date)))
        }
        if app.downloads.state(of: track) == .done { facts.append(Fact(icon: "download", words: Words.filterDownloaded)) }
        return facts
    }

    var body: some View {
        let facts = facts
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHead(Words.songYours)
                ForEach(facts, id: \.icon) { fact in
                    HStack(alignment: .top, spacing: 14) {
                        Icon(fact.icon, size: 18).foregroundStyle(Theme.muted).padding(.top, 1.5)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(fact.words).type(.callout).foregroundStyle(Theme.body)
                            if let detail = fact.detail { Text(detail).type(.footnote).foregroundStyle(Theme.muted) }
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The facts few listeners look for, at the foot of the page.
struct SongPrint: View {
    let detail: SongDetail
    /// The label the song itself names, for one whose album has none.
    var label: String?

    private var facts: [(name: String, value: String)] {
        [
            (Words.columnGenre, detail.kinds.joined(separator: ", ")), (Words.songLabel, detail.label ?? label ?? ""),
            (Words.songAlbumArtist, detail.albumArtist ?? ""), (Words.songTempo, detail.tempo.map { Words.unitBpm(value: $0) } ?? ""),
            (Words.songLanguage, detail.languages.map(Words.language).joined(separator: ", ")), ("ISRC", detail.isrc ?? ""),
        ].filter { !$0.1.isEmpty }
    }

    var body: some View {
        let facts = facts
        if !facts.isEmpty || detail.copyright != nil {
            VStack(alignment: .leading, spacing: 10) {
                if !facts.isEmpty {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 5) {
                        ForEach(facts, id: \.name) { fact in
                            GridRow {
                                Text(fact.name).foregroundStyle(Theme.muted)
                                Text(fact.value).foregroundStyle(Theme.body).textSelection(.enabled)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if let copyright = detail.copyright { Text(copyright).foregroundStyle(Theme.muted) }
            }
            .type(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
        }
    }
}
