import SwiftUI

/// A song's own page: its cover and what it is, its waveform, what its uploader wrote and listeners say, where
/// it stands on its album, who made it, what goes with it and what the listener has to do with it. A part the
/// service has nothing for is left out, and the page only ever grows at its end.
struct SongPage: View {
    let name: String
    let cover: String?

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var song: SongModel
    @State private var attempt = 0

    init(provider: String, id: String, name: String, cover: String?, core: Sonora?) {
        (self.name, self.cover) = (name, cover)
        _song = State(initialValue: SongModel(provider: provider, id: id, core: core))
    }

    var body: some View {
        let track = song.track
        DetailPage(
            title: name.isEmpty ? track?.name ?? "" : name, cover: song.detail?.cover ?? cover, opened: cover ?? track?.cover,
            waits: !song.settled.contains(.detail), who: track?.artists ?? "",
            makers: track?.artistRefs.routes(on: song.provider) ?? [],
            facts: song.facts, tracks: track.map { [$0] } ?? [], provider: song.provider, song: song, brief: song.brief
        ) {
            Group {
                if let failure = song.failure {
                    Notice(
                        icon: failure.reason == CoreError.unreachable ? "wifi-off" : "circle-alert",
                        title: failure.reason ?? Words.troubleNotLoaded, action: (Words.troubleRetry, { attempt += 1 })
                    )
                    .padding(.top, 40)
                } else {
                    SongSections(song: song)
                }
            }
            .onChange(of: song.settled.contains(.detail) && song.failure == nil, initial: true) { _, fine in card?.keeps = fine }
        }
        .onAppear { card?.returns = { attempt += 1 } }
        .task(id: attempt) { await song.read { await card?.rests() } }
        .modifier(OnReturn(waits: song.failure?.reason == CoreError.unreachable) { attempt += 1 })
    }
}

/// The heart, Play and the repost of a song. A service that counts likes and reposts has room for both numbers
/// from the start.
struct SongButtons: View {
    let song: SongModel
    let palette: Palette

    @Environment(AppModel.self) private var app

    private static let height: CGFloat = 44
    private static let counted: CGFloat = 84

    var body: some View {
        let track = song.track
        // The services with reposts are the ones that count both.
        let counts = song.features.reposts
        let width = counts ? Self.counted : Self.height
        if let track, app.canLike(track) {
            let liked = app.isLiked(track)
            HeartButton(on: liked, count: counts ? song.notes?.counts.likes.map { $0 + (liked ? 1 : 0) } : nil) {
                app.toggleLike(track)
            }
            .frame(width: width, height: Self.height)
            .ground(in: Capsule())
        }
        PlayCapsule(tracks: track.map { [$0] } ?? [], song: track, palette: palette)
            .disabled(track?.playable != true)
            .opacity(track?.playable == false ? 0.4 : 1)
        if counts {
            let on = song.reposted == true
            Button {
                Haptic.tap()
                song.toggleRepost { app.toast = $0 }
            } label: {
                Counted(count: song.notes?.counts.reposts.map { $0 + (on ? 1 : 0) }) {
                    Icon("repost", size: 19, weight: 1.9)
                }
                .foregroundStyle(on ? palette.accent : Theme.title)
                .frame(width: width, height: Self.height)
                .ground(in: Capsule())
                .animation(.easeOut(duration: 0.2), value: on)
            }
            .buttonStyle(GroundPress())
            .disabled(song.reposted == nil)
            .accessibilityLabel(on ? Words.menuUnrepost : Words.menuRepost)
        }
    }
}

/// The icon of a button and how many pressed it. The two stand in the middle together, and the icon alone while
/// the number is not known or nobody has.
struct Counted<Mark: View>: View {
    /// Nil on a button that never counts.
    let count: UInt64?
    @ViewBuilder let icon: Mark

    var body: some View {
        let words = count.flatMap { $0 > 0 ? short($0) : nil }
        HStack(spacing: 6) {
            icon
            if let words {
                Text(words)
                    .type(.footnoteMedium)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: words)
    }
}

extension SongModel {
    /// The line under who made it. It is empty while it is not all known, since a part that came later would
    /// push the others aside.
    var facts: [String] {
        guard settled.contains(.detail) else { return [] }
        let album = detail?.album?.name ?? track?.album ?? ""
        return (album.isEmpty ? [] : [album]) + brief
    }

    /// The same without the album, which has a place of its own further down.
    var brief: [String] {
        guard settled.contains(.detail) else { return [] }
        var facts: [String] = []
        if let released = detail?.released { facts.append(String(released.year)) }
        if let track, track.durationMs > 0 { facts.append(clock(TimeInterval(track.durationMs) / 1000)) }
        if let plays = detail?.plays { facts.append(Words.songStreamsCount(plays, shown: short(plays))) }
        return facts
    }
}
