import AppIntents
import SwiftUI
import WidgetKit

extension WidgetFamily {
    /// The size of two large widgets on top of each other but for a row, where the system has it.
    static var tall: [WidgetFamily] { if #available(iOS 27, *) { [.systemExtraLargePortrait] } else { [] } }
}

/// The measures all widgets share, so that their covers and rows line up on the home screen.
enum WidgetGrid {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    /// The corner of a cover that lies in the corner of the widget, which has about 28 points itself.
    static let corner: CGFloat = 12
}

/// The colours of one widget. A clear or tinted home screen takes the ground away, puts its glass there and keeps only
/// how opaque a colour is, so everything is one ink on that glass.
struct WidgetInk {
    let title: Color
    let muted: Color
    /// What lies on the ground without being read, such as the disc of a small button.
    let wash: Color
    /// What the list in a widget lies on.
    let band: Color
    /// The large button.
    let disc: Color
    /// The sign on the large button.
    let sign: Color
    /// How far the song is.
    let line: Color
    /// What the rest of that line lies on. The system's own is too faint on a ground and enough on glass.
    let track: Color
    let ground: Color

    init(_ tint: Tint? = nil, bare: Bool = false) {
        let (tones, palette) = (Tones(tint: tint, amoled: false), Palette(tint))
        title = bare ? .primary : tones.title
        muted = bare ? .primary.opacity(0.76) : tones.muted
        wash = bare ? .primary.opacity(0.16) : tones.ink.opacity(0.1)
        band = bare ? .primary.opacity(0.07) : tones.ink.opacity(0.045)
        disc = bare ? .primary.opacity(0.2) : palette.accent
        sign = bare ? .primary : palette.ink
        line = bare ? .primary : palette.accent
        track = bare ? .clear : wash
        ground = tones.row
    }
}

private struct WidgetInkKey: EnvironmentKey {
    static let defaultValue = WidgetInk()
}

extension EnvironmentValues {
    var widgetInk: WidgetInk {
        get { self[WidgetInkKey.self] }
        set { self[WidgetInkKey.self] = newValue }
    }
}

/// Lays out a widget of the home screen in the colours of `tint` and tells its content the room there is inside the
/// margins. Very large text would push the rows out, so it grows only so far.
struct WidgetPage<Content: View>: View {
    let tint: WidgetBoard.Hue?
    @ViewBuilder let content: (CGSize) -> Content
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let ink = WidgetInk(
            tint.map { Tint(hue: $0.hue, saturation: $0.saturation) }, bare: mode != .fullColor)
        GeometryReader { room in
            content(room.size).frame(width: room.size.width, height: room.size.height, alignment: .topLeading)
        }
        .padding(WidgetGrid.margin)
        .foregroundStyle(ink.title)
        .environment(\.widgetInk, ink)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .containerBackground(for: .widget) { ink.ground }
    }
}

/// The five bars of the app, as `Waveform` draws them there.
struct WidgetMark: View {
    var height: CGFloat = 18

    var body: some View {
        let unit = height / 41.33
        HStack(spacing: unit * 5.33) {
            ForEach(Array([13.33, 27.33, 41.33, 27.33, 13.33].enumerated()), id: \.offset) { _, bar in
                Capsule().frame(width: unit * 4, height: unit * bar)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A cover, which keeps its colours on every home screen, or the mark of the app where there is none.
struct WidgetCover: View {
    let file: String?
    let side: CGFloat
    var round = false
    @Environment(\.widgetInk) private var ink

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: round ? side / 2 : min(WidgetGrid.corner, (side * 0.18).rounded()), style: round ? .circular : .continuous)
        Color.clear
            .overlay {
                if let picture = WidgetShelf.cover(file) {
                    Image(uiImage: picture).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                } else {
                    ink.wash.overlay { WidgetMark(height: side * 0.36).foregroundStyle(ink.muted) }
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.strokeBorder(ink.title.opacity(0.08), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

/// The line under a name. The mark of an explicit song leads it, so that a long name never pushes it out.
struct WidgetDetail: View {
    let text: String
    let explicit: Bool
    var style = TypeStyle.footnote
    @Environment(\.widgetInk) private var ink

    var body: some View {
        if !text.isEmpty || explicit {
            HStack(spacing: 5) {
                if explicit {
                    Icon("explicit", size: 9)
                        .frame(width: 13, height: 13)
                        .background(ink.wash, in: .smooth(4))
                        .accessibilityElement()
                        .accessibilityLabel(Words.songExplicit)
                }
                Text(text).type(style).lineLimit(1)
            }
            .foregroundStyle(ink.muted)
        }
    }
}

extension WidgetBoard.Song {
    /// The line under the name: the artists, or the device of a song that is not on this phone.
    var detail: String {
        guard let device else { return artists }
        return playing ? Words.playingOn(name: device) : device
    }
}

/// The name of the song over its artists. One that is too long for a line gets two smaller ones.
struct WidgetSong: View {
    let song: WidgetBoard.Song
    let name: TypeStyle
    let long: TypeStyle
    let second: TypeStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                Text(song.title).type(name).lineLimit(1)
                Text(song.title).type(long).lineLimit(2)
            }
            WidgetDetail(text: song.detail, explicit: song.explicit, style: second)
        }
        .multilineTextAlignment(.leading)
    }
}

/// Plays and pauses the song.
struct WidgetToggle: View {
    let playing: Bool
    var side: CGFloat = 44
    @Environment(\.widgetInk) private var ink

    var body: some View {
        Button(intent: TogglePlaybackIntent()) {
            Icon(playing ? "pause-filled" : "play-filled", size: side * 0.5)
                .foregroundStyle(ink.sign)
                .frame(width: side, height: side)
                .background(ink.disc, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? Words.playPause : Words.commonPlay)
    }
}

/// How far the song is, as a line or a ring. The system moves it by itself while the song plays.
struct WidgetProgress: View {
    let song: WidgetBoard.Song
    let tint: Color
    /// What the rest of a line lies on. A ring has its own.
    var track: Color?

    var body: some View {
        Group {
            if let ends = song.ends, ends > song.began {
                ProgressView(timerInterval: song.began...ends, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            } else {
                ProgressView(value: min(song.position, song.duration), total: max(song.duration, 1))
            }
        }
        .tint(tint)
        .background { if let track { Capsule().fill(track).frame(height: 4) } }
        .widgetAccentable()
    }
}

/// The line of the song over its two times.
struct WidgetTimes: View {
    let song: WidgetBoard.Song
    @Environment(\.widgetInk) private var ink

    var body: some View {
        VStack(spacing: 5) {
            WidgetProgress(song: song, tint: ink.line, track: ink.track).progressViewStyle(.linear)
            HStack(spacing: 0) {
                Group {
                    if let ends = song.ends, ends > song.began {
                        Text(timerInterval: song.began...ends, countsDown: false)
                    } else {
                        Text(clock(song.position))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(clock(song.duration)).fixedSize()
            }
            .type(.caption2).monospacedDigit().foregroundStyle(ink.muted)
        }
    }
}

/// Makes a button of what it holds that starts the tile.
struct WidgetPlay<Content: View>: View {
    let tile: WidgetBoard.Tile
    let content: Content

    init(_ tile: WidgetBoard.Tile, @ViewBuilder _ content: () -> Content) {
        (self.tile, self.content) = (tile, content())
    }

    var body: some View {
        Button(intent: PlayTileIntent(tile.id)) { content.contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityLabel([Words.commonPlay, tile.title, tile.detail].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// Tiles under each other, each with a button at its end. As many as `count` fill `height`, and fewer keep that size.
/// A small phone shows only those it has room for.
struct WidgetRows: View {
    let tiles: ArraySlice<WidgetBoard.Tile>
    let count: Int
    let height: CGFloat
    @Environment(\.widgetInk) private var ink

    /// Two lines of text, and the gap where there is little room.
    private static let least: (row: CGFloat, gap: CGFloat) = (38, 8)

    init(_ tiles: [WidgetBoard.Tile], count: Int, height: CGFloat) {
        let count = min(count, max(1, Int((height + Self.least.gap) / (Self.least.row + Self.least.gap))))
        (self.tiles, self.count, self.height) = (tiles.prefix(count), count, height)
    }

    var body: some View {
        let gap = (height + WidgetGrid.gap) / CGFloat(count) < 54 ? Self.least.gap : WidgetGrid.gap
        let side = ((height - gap * CGFloat(count - 1)) / CGFloat(count)).rounded(.down)
        // What the rounding leaves goes between the rows, so that the last one ends at the margin.
        VStack(spacing: count > 1 ? (height - side * CGFloat(count)) / CGFloat(count - 1) : 0) {
            ForEach(tiles) { tile in
                WidgetPlay(tile) {
                    HStack(spacing: WidgetGrid.gap) {
                        WidgetCover(file: tile.cover, side: side, round: tile.round)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(tile.title).type(side >= 60 ? .calloutMedium : .subheadMedium).lineLimit(side >= 60 ? 2 : 1)
                            WidgetDetail(text: tile.detail, explicit: tile.explicit)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Icon("play-filled", size: 14)
                            .frame(width: 30, height: 30)
                            .background(ink.wash, in: .circle)
                    }
                    .frame(height: side)
                }
            }
        }
    }
}

/// What a widget says before it has anything to show.
struct WidgetNone: View {
    let title: String
    let size: CGSize
    @Environment(\.widgetInk) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetMark(height: 32)
            Spacer(minLength: 0)
            Text(title).type(size.width < 200 ? .headline : .title2).lineLimit(2)
            Text(Words.commonOpenNamed(name: "Sonora")).type(.subhead).foregroundStyle(ink.muted)
        }
    }
}
