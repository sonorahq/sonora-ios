import SwiftUI
import WidgetKit

@main
struct SonoraWidgets: WidgetBundle {
    var body: some Widget {
        ListeningWidget()
        PicksWidget()
    }
}

/// The song that plays with the ones before it.
struct ListeningWidget: Widget {
    private static var families: [WidgetFamily] {
        [.systemSmall, .systemMedium, .systemLarge] + WidgetFamily.tall + [.accessoryCircular, .accessoryRectangular]
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "listening", provider: BoardProvider()) { entry in
            Sized { ListeningView(board: entry.board, family: $0) }
        }
        .configurationDisplayName(Words.queueNowPlaying)
        .description(Words.widgetPlaying)
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }
}

/// What the service picks for the listener.
struct PicksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "picks", provider: BoardProvider()) { entry in
            Sized { PicksView(board: entry.board, family: $0) }
        }
        .configurationDisplayName(Words.homeQuickPicks)
        .description(Words.widgetPicks)
        .supportedFamilies([.systemMedium, .systemLarge] + WidgetFamily.tall)
        .contentMarginsDisabled()
    }
}

/// Reads the size a widget was placed in.
private struct Sized<Content: View>: View {
    @ViewBuilder let content: (WidgetFamily) -> Content
    @Environment(\.widgetFamily) private var family

    var body: some View { content(family).environment(\.layoutDirection, .leftToRight) }
}
