import SwiftUI

/// What stands in for a list or a shelf until it is here. The parts take the measures of what they
/// stand for, so nothing moves when it comes. They are there from the first frame and breathe slowly
/// once their page is at rest.
struct Ghosts<Content: View>: View {
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.unseen) private var unseen
    @Environment(\.card) private var card
    @State private var dims = false

    var body: some View {
        content
            // Each animation holds its opacity alone. One over the whole of them would also catch where they
            // are laid out, and have them drift back and forth as they breathe.
            .animation(still || unseen ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                $0.opacity(dims ? 0.68 : 1)
            }
            .task(id: still || unseen) {
                guard !still, !unseen else {
                    dims = false
                    return
                }
                // An animation that runs while the page opens would cost the motion frames.
                await card?.rests()
                if !Task.isCancelled { dims = true }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Words.settingsTypefaceLoading)
    }
}

extension Theme {
    /// The colour of everything that is not here yet.
    @MainActor static var mist: Color { ink.opacity(0.11) }
}

/// How much of its room the line at a place takes, so a list of them reads as text.
private nonisolated func share(_ index: Int) -> CGFloat {
    [0.62, 0.44, 0.71, 0.53, 0.38, 0.66, 0.49, 0.58][index % 8]
}

/// A line of text that is not here yet, as high as one in `style`.
struct GhostLine: View {
    let style: TypeStyle
    /// Nil fills the room there is.
    var width: CGFloat?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Capsule()
            .fill(Theme.mist)
            .padding(.vertical, GhostList.inset)
            .frame(width: width, height: style.line(at: typeSize).height)
            .frame(maxWidth: width == nil ? .infinity : nil)
    }
}

extension View {
    /// Draws a line of text that is not here yet in the middle of this one's place, which the text
    /// keeps with a blank. The place is as wide as it can be, since the ghost would jump aside with the
    /// edge of a text that is wider than the blank. The text fades in where it belongs as the ghost goes,
    /// so nothing but its opacity is animated. It says nothing to VoiceOver, since the list under it does.
    func ghosted(_ waits: Bool, as style: TypeStyle, width: CGFloat) -> some View {
        frame(maxWidth: .infinity)
            .animation(.easeOut(duration: 0.25)) { $0.opacity(waits ? 0 : 1) }
            .overlay {
                ZStack {
                    if waits {
                        Ghosts { GhostLine(style: style, width: width).frame(maxWidth: .infinity) }
                            .frame(width: width)
                            .fixedSize()
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: waits)
            }
    }
}

/// Everything the ghosts of a list draw, as one shape. A page builds it while it opens, where a view for
/// every line would take it a third longer.
private struct GhostList: Shape {
    let count: Int
    let pitch: CGFloat
    /// The parts of the row at a place, in a row as wide as the list and `pitch` high.
    let row: @Sendable (Int, CGFloat) -> Path

    /// How far a drawn line stays inside the height of its text.
    static let inset: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 0..<count {
            path.addPath(row(index, rect.width), transform: CGAffineTransform(translationX: 0, y: CGFloat(index) * pitch))
        }
        return path
    }

    /// The place of a line of text `height` high.
    static func line(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y + inset, width: width, height: height - 2 * inset), cornerRadius: height / 2 - inset)
    }
}

/// Rows with a cover, as `RowBody` lays them out.
struct GhostRows: View {
    var count = 9
    var round = false
    /// Whether the rows have a second line.
    var detailed = true
    var gutter: CGFloat = Theme.gutter
    var timed = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @RowPitch private var pitch

    var body: some View {
        let (title, small) = (TypeStyle.calloutMedium.line(at: typeSize).height, TypeStyle.footnote.line(at: typeSize).height)
        let (art, gap) = (Theme.art, CGFloat(14))
        GhostList(count: count, pitch: pitch) { [round, detailed, gutter, timed, pitch] index, width in
            let cover = CGRect(x: gutter, y: (pitch - art) / 2, width: art, height: art)
            var path = round ? Path(ellipseIn: cover) : Path(roundedRect: cover, cornerRadius: Radius.thumb, style: .continuous)
            let (x, top) = (cover.maxX + gap, (pitch - title - (detailed ? small : 0)) / 2)
            path.addPath(GhostList.line(x: x, y: top, width: 260 * share(index), height: title))
            if detailed { path.addPath(GhostList.line(x: x, y: top + title, width: 170 * share(index + 3), height: small)) }
            if timed { path.addPath(GhostList.line(x: width - gutter - 30, y: (pitch - small) / 2, width: 30, height: small)) }
            return path
        }
        .fill(Theme.mist)
        .frame(height: CGFloat(count) * pitch)
    }
}

/// The numbered songs of an album.
struct GhostNumbers: View {
    var count = 9

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var line: CGFloat = 54

    var body: some View {
        let (pitch, gutter) = (max(54, line), Theme.gutter)
        let (number, title, time) = (
            TypeStyle.subhead.line(at: typeSize).height, TypeStyle.calloutMedium.line(at: typeSize).height,
            TypeStyle.footnote.line(at: typeSize).height
        )
        GhostList(count: count, pitch: pitch) { index, width in
            var path = GhostList.line(x: gutter, y: (pitch - number) / 2, width: 12, height: number)
            path.addPath(GhostList.line(x: gutter + 32, y: (pitch - title) / 2, width: 280 * share(index), height: title))
            path.addPath(GhostList.line(x: width - gutter - 30, y: (pitch - time) / 2, width: 30, height: time))
            return path
        }
        .fill(Theme.mist)
        .frame(height: CGFloat(count) * pitch)
    }
}

/// The heading of a part of a page.
struct GhostHead: View {
    var width: CGFloat = 130

    var body: some View {
        GhostLine(style: .title3, width: width).padding(.horizontal, Theme.gutter)
    }
}

/// A cover with two lines under it, as `Card` lays them out.
struct GhostCard: View {
    let index: Int
    var round = false
    var detailed = true

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 8) {
            (round ? AnyShape(Circle()) : AnyShape(.smooth(Radius.card))).fill(Theme.mist).aspectRatio(1, contentMode: .fit)
            VStack(alignment: round ? .center : .leading, spacing: 0) {
                GhostLine(style: round ? .footnote : .subhead, width: (round ? 90 : 150) * share(index))
                if detailed, !round { GhostLine(style: .footnote, width: 110 * share(index + 2)) }
            }
        }
    }
}

/// A shelf with its heading. It ends at the edge of the page and does not scroll.
struct GhostShelf: View {
    var faces = false
    var head: CGFloat = 130
    var detailed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GhostHead(width: head)
            HStack(alignment: .top, spacing: faces ? 20 : 14) {
                ForEach(0..<(faces ? 4 : 3), id: \.self) { index in
                    GhostCard(index: index, round: faces, detailed: detailed).frame(width: faces ? Theme.face : Theme.cardWidth)
                }
            }
            .padding(.leading, Theme.gutter)
            .frame(maxWidth: 0, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Cards two to a line, as `AlbumGrid` has them.
struct GhostGrid: View {
    var body: some View {
        VStack(spacing: 18) {
            ForEach(0..<3, id: \.self) { line in
                HStack(alignment: .top, spacing: 14) {
                    ForEach(0..<2, id: \.self) { GhostCard(index: line * 2 + $0).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
    }
}

/// Genres two to a line, as `GenreGrid` has them.
struct GhostTiles: View {
    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle.smooth(Radius.card).fill(Theme.mist).frame(height: GenreTile.height)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
    }
}

/// Five rows under a heading, as a `Deck` stands on a page.
struct GhostDeck: View {
    var detailed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GhostHead()
            GhostRows(count: 5, detailed: detailed, timed: !detailed)
        }
    }
}

/// A button as wide as the page, as `WideButton` draws it.
struct GhostButton: View {
    var body: some View {
        Capsule().fill(Theme.mist).frame(height: WideButton.height).padding(.horizontal, Theme.gutter)
    }
}

/// Songs under the buttons that play them all, as `SongRows` lays them out.
struct GhostSongs: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Capsule().fill(Theme.mist).frame(width: PlayCapsule.size.width, height: PlayCapsule.size.height)
                Circle().fill(Theme.mist).frame(width: RoundButton.size, height: RoundButton.size)
            }
            .padding(.horizontal, Theme.gutter)
            GhostRows(timed: true)
        }
    }
}

/// Lines of running text that end somewhere in the last one.
struct GhostText: View {
    var lines = 3
    var style = TypeStyle.subhead

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<lines, id: \.self) { index in
                GhostLine(style: style, width: index == lines - 1 ? 190 : nil)
            }
        }
    }
}

/// Comments, as `CommentRow` lays them out.
struct GhostComments: View {
    var count = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                HStack(alignment: .top, spacing: CommentRow.gap) {
                    Circle().fill(Theme.mist).frame(width: CommentRow.face, height: CommentRow.face)
                    VStack(alignment: .leading, spacing: 0) {
                        GhostLine(style: .footnoteMedium, width: 130 * share(index + 2))
                        GhostLine(style: .subhead, width: 290 * share(index))
                        GhostLine(style: .footnote, width: 90)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, CommentRow.spacing / 2)
            }
        }
        .padding(.horizontal, Theme.gutter)
    }
}
