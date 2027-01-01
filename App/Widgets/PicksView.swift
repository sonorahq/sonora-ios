import SwiftUI
import WidgetKit

/// The widget of the quick picks in each of its sizes: a shelf of four, or a list that fills the larger ones.
struct PicksView: View {
    let board: WidgetBoard
    let family: WidgetFamily

    /// The height of the heading with the room under it. The shelf needs the rest for names of two lines.
    private var heading: CGFloat { family == .systemMedium ? 29 : 31 }

    var body: some View {
        WidgetPage(tint: nil) { size in
            if board.picks.isEmpty {
                WidgetNone(title: Words.noPicks, size: size)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(Words.homeQuickPicks).type(family == .systemMedium ? .headline : .title3).lineLimit(1)
                        Spacer(minLength: WidgetGrid.gap)
                        WidgetMark()
                    }
                    // The line of the heading is taller than its letters, which are what has to keep the margin.
                    .padding(.top, family == .systemMedium ? -4 : -5)
                    .frame(height: heading, alignment: .top)
                    let height = size.height - heading
                    switch family {
                    case .systemMedium where board.picks.count >= 4: PicksShelf(tiles: board.picks.prefix(4), size: CGSize(width: size.width, height: height))
                    case .systemMedium: WidgetRows(board.picks, count: 2, height: height)
                    case .systemLarge: WidgetRows(board.picks, count: 4, height: height)
                    default: WidgetRows(board.picks, count: 6, height: height)
                    }
                }
            }
        }
    }
}

/// Covers next to each other with their names centred under them. On a small phone the covers get smaller, so that a
/// name always has room for two lines. The names do not grow with the text size, since they would not fit under a cover.
private struct PicksShelf: View {
    let tiles: ArraySlice<WidgetBoard.Tile>
    let size: CGSize

    /// The height of two lines of a name.
    private let names: CGFloat = 27
    private let gap: CGFloat = 5

    var body: some View {
        let count = CGFloat(tiles.count)
        let wide = (size.width - WidgetGrid.gap * (count - 1)) / count
        let side = min(wide, size.height - gap - names).rounded(.down)
        HStack(alignment: .top, spacing: (size.width - side * count) / (count - 1)) {
            ForEach(tiles) { tile in
                WidgetPlay(tile) {
                    VStack(spacing: gap) {
                        WidgetCover(file: tile.cover, side: side, round: tile.round)
                        ViewThatFits(in: .horizontal) {
                            Text(tile.title).type(.caption2).lineLimit(2)
                                .modifier(FirstWordWhole(title: tile.title, style: .caption2))
                            Text(tile.title).type(.caption2).lineLimit(1)
                        }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .multilineTextAlignment(.center)
                    .frame(width: side)
                }
            }
        }
    }
}

/// Makes a text ask for the width of its first word, so that `ViewThatFits` passes over it where that would break. A long
/// word after it goes to the second line, which ends in dots.
private struct FirstWordWhole: ViewModifier {
    let title: String
    let style: TypeStyle

    func body(content: Content) -> some View {
        ZStack(alignment: .top) {
            Text(title.prefix { $0 != " " }).type(style).fixedSize().frame(height: 0).hidden()
            content.frame(idealWidth: 0, maxWidth: .infinity)
        }
    }
}
