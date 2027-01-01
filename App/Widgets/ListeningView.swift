import AppIntents
import SwiftUI
import WidgetKit

/// The widget of the playing song in each of its sizes.
struct ListeningView: View {
    let board: WidgetBoard
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryCircular: ListeningCircle(song: board.song)
        case .accessoryRectangular: ListeningStrip(song: board.song)
        case .systemSmall: ListeningSmall(song: board.song)
        case .systemMedium: ListeningMedium(song: board.song)
        case .systemLarge: ListeningPage(board: board, rows: 3)
        default: ListeningPage(board: board, rows: 6)
        }
    }
}

/// The song under its cover.
private struct ListeningSmall: View {
    let song: WidgetBoard.Song?

    var body: some View {
        WidgetPage(tint: song?.tint) { size in
            if let song { ListeningPoster(song: song, size: size) } else { ListeningNone(size: size) }
        }
    }
}

/// The song beside its cover, which is the head of the larger sizes too.
private struct ListeningMedium: View {
    let song: WidgetBoard.Song?

    var body: some View {
        WidgetPage(tint: song?.tint) { size in
            if let song { ListeningHead(song: song, side: size.height) } else { ListeningNone(size: size) }
        }
    }
}

/// The head of the medium size over a list of the songs before it. While there are none, the song has the widget to itself.
private struct ListeningPage: View {
    let board: WidgetBoard
    let rows: Int

    /// The height of the heading with the room around it.
    private static let heading: CGFloat = 40

    var body: some View {
        WidgetPage(tint: board.song?.tint) { size in
            if let song = board.song, board.recents.isEmpty {
                ListeningPoster(song: song, size: size)
            } else if board.recents.isEmpty {
                ListeningNone(size: size)
            } else {
                // The medium size is as wide and so has the same cover.
                let side = (size.width * 0.4166).rounded()
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if let song = board.song {
                            ListeningHead(song: song, side: side)
                        } else {
                            ListeningNone(size: size)
                        }
                    }
                    .frame(height: side)
                    ListeningBefore(
                        tiles: board.recents, count: rows, heading: Self.heading,
                        height: size.height - side - WidgetGrid.margin - Self.heading)
                }
            }
        }
    }
}

/// The songs before this one, on a band of their own that reaches the edges of the widget.
private struct ListeningBefore: View {
    let tiles: [WidgetBoard.Tile]
    let count: Int
    let heading: CGFloat
    let height: CGFloat
    @Environment(\.widgetInk) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Words.homeRecentlyPlayed).type(.footnoteSemi).foregroundStyle(ink.muted).frame(height: heading)
            WidgetRows(tiles, count: count, height: height)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ink.band.padding([.horizontal, .bottom], -WidgetGrid.margin) }
        .padding(.top, WidgetGrid.margin)
    }
}

/// The cover with the name level with its top and the controls level with its foot.
private struct ListeningHead: View {
    let song: WidgetBoard.Song
    let side: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: WidgetGrid.margin) {
            WidgetCover(file: song.cover, side: side)
            VStack(alignment: .leading, spacing: 0) {
                WidgetSong(song: song, name: .title2, long: .headline, second: .subhead)
                Spacer(minLength: 4)
                HStack(spacing: WidgetGrid.gap) {
                    WidgetToggle(playing: song.playing)
                    if song.duration > 0 { WidgetTimes(song: song) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The line of the name is taller than its letters, which are what has to meet the edge of the cover.
            .padding(.top, -6.5)
            .frame(height: side)
        }
    }
}

/// The song under its cover, for a widget with nothing else on it.
private struct ListeningPoster: View {
    let song: WidgetBoard.Song
    let size: CGSize

    var body: some View {
        let small = size.width < 200
        let disc: CGFloat = small ? 40 : 44
        // What a name of one line and one of two leave of the height.
        let feet: (CGFloat, CGFloat) = small ? (54, 70) : (108, 134)
        ViewThatFits(in: .vertical) {
            sheet(side: min(size.width - disc - WidgetGrid.gap, size.height - feet.0), disc: disc, small: small)
            sheet(side: min(size.width - disc - WidgetGrid.gap, size.height - feet.1), disc: disc, small: small)
        }
    }

    private func sheet(side: CGFloat, disc: CGFloat, small: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                WidgetCover(file: song.cover, side: side)
                Spacer(minLength: 0)
                WidgetToggle(playing: song.playing, side: disc)
            }
            Spacer(minLength: 6)
            WidgetSong(
                song: song, name: small ? .headline : .title1, long: small ? .subheadSemi : .title2, second: small ? .footnote : .callout)
            if !small, song.duration > 0 { WidgetTimes(song: song).padding(.top, WidgetGrid.gap) }
        }
        .padding(.bottom, small ? -3 : 0)
    }
}

/// What every size says while no song is there.
private struct ListeningNone: View {
    let size: CGSize

    var body: some View { WidgetNone(title: Words.playerNothingPlaying, size: size) }
}

/// How far the song is, around the button that pauses it.
private struct ListeningCircle: View {
    let song: WidgetBoard.Song?

    var body: some View {
        Group {
            if let song {
                Button(intent: TogglePlaybackIntent()) {
                    ZStack {
                        WidgetProgress(song: song, tint: .primary).progressViewStyle(.circular)
                        Icon(song.playing ? "pause-filled" : "play-filled", size: 28)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(song.playing ? Words.playPause : Words.commonPlay), \(song.title)")
            } else {
                WidgetMark(height: 30)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) { AccessoryWidgetBackground().clipShape(.circle) }
    }
}

/// The song in three lines: its name, who plays it and how far it is. A stream has a second line for its name
/// instead, since it has no end.
private struct ListeningStrip: View {
    let song: WidgetBoard.Song?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(song?.title ?? Words.playerNothingPlaying).type(.headline).lineLimit(song?.duration == 0 ? 2 : 1).widgetAccentable()
            Text(song?.detail ?? Words.commonOpenNamed(name: "Sonora")).type(.subhead).lineLimit(1).opacity(0.74)
            if let song, song.duration > 0 { WidgetProgress(song: song, tint: .primary, track: .primary.opacity(0.25)).progressViewStyle(.linear).padding(.top, 7) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }
}
