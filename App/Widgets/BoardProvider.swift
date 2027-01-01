import WidgetKit

/// What a widget shows from `date` on.
struct BoardEntry: TimelineEntry {
    let date: Date
    var board: WidgetBoard
}

/// Hands on what the app wrote down. The app asks for a new timeline whenever that changes.
struct BoardProvider: TimelineProvider {
    /// How long after its end a song still counts as playing. The next one takes a moment to be told.
    private static let grace: TimeInterval = 15

    func placeholder(in context: Context) -> BoardEntry { BoardEntry(date: .now, board: WidgetShelf.read()) }

    func getSnapshot(in context: Context, completion: @escaping (BoardEntry) -> Void) {
        completion(BoardEntry(date: .now, board: WidgetShelf.read()))
    }

    /// A song that plays gets a second entry without the playing marks, for an app that was ended meanwhile
    /// and can no longer say so.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BoardEntry>) -> Void) {
        let now = Date.now
        var entries = [BoardEntry(date: now, board: WidgetShelf.read())]
        if let ends = entries[0].board.song?.ends {
            let end = ends.addingTimeInterval(Self.grace)
            var over = BoardEntry(date: max(now, end), board: entries[0].board)
            over.board.song?.playing = false
            over.board.song?.position = 0
            entries = end <= now ? [over] : entries + [over]
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}
