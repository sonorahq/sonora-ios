import AppIntents

/// What the buttons of the widgets do. The system runs them in the app, which it starts out of sight for
/// that, and the app says here how. `intents.json` describes both to the system and has to follow every change.
@MainActor
enum WidgetActions {
    /// Plays the tile of that id and returns once it sounds.
    static var play: (String) async -> Void = { _ in }
    /// Plays or pauses, and returns once the widgets can show it.
    static var toggle: () async -> Void = {}
}

/// Plays a tile without opening the app.
struct PlayTileIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play"
    static let isDiscoverable = false

    @Parameter(title: "Tile") var tile: String

    init() {}
    init(_ tile: String) { self.tile = tile }

    func perform() async throws -> some IntentResult {
        await WidgetActions.play(tile)
        return .result()
    }
}

/// Pauses the song or goes on with it without opening the app.
struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await WidgetActions.toggle()
        return .result()
    }
}
