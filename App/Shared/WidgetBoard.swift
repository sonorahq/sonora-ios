import Foundation
import SwiftUI

/// What the widgets show. The app writes it down whenever that changes, and the widgets only read it, since
/// they run without the core.
struct WidgetBoard: Codable, Equatable, Sendable {
    /// Something that starts with a tap.
    struct Tile: Codable, Equatable, Identifiable, Sendable {
        /// What `PlayTileIntent` hands back to the app.
        let id: String
        let title: String
        /// The second line, such as the artists or the kind of a collection.
        let detail: String
        var explicit = false
        /// The file of its cover, which `cover(_:)` reads.
        var cover: String?
        /// Whether the cover is the round picture of an artist.
        var round = false
    }

    /// The song that plays or played last.
    struct Song: Codable, Equatable, Sendable {
        /// The tile that plays it again, for an app that no longer has it in its queue.
        var id = ""
        let title: String
        let artists: String
        /// The other device of the listener it is on, if it is not on this phone.
        var device: String?
        let explicit: Bool
        var cover: String?
        var tint: Hue?
        var playing: Bool
        /// When the song would have begun, had it played through without a pause. Only of use while it plays.
        var began: Date
        /// How far it is in seconds, for a song that is paused.
        var position: TimeInterval
        /// Zero for a stream without an end.
        let duration: TimeInterval

        /// When it is over, or nil for one that is paused or has no end.
        var ends: Date? { playing && duration > 0 ? began.addingTimeInterval(duration) : nil }
    }

    /// The hue that leads in a cover, with its saturation there. Both go from 0 to 1.
    struct Hue: Codable, Equatable, Sendable {
        let hue: Double
        let saturation: Double
    }

    var song: Song?
    /// The songs played last, newest first, one of each record and none of the one `song` is on.
    var recents: [Tile] = []
    /// What the service of the account picks for the listener.
    var picks: [Tile] = []

    static let empty = WidgetBoard()
}

/// The folder the app and its widgets share.
enum WidgetShelf {
    /// Nil where the app was signed without the group. The widgets then ask for the app to be opened.
    static let folder: URL? = groups.lazy.compactMap {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
    }.first?.appendingPathComponent("widgets", isDirectory: true)

    /// The names the group may have. Whoever signs the app with an account of their own cannot use ours, and
    /// their tool either lists the new name in `ALTAppGroups` or ends it like the app's own identifier.
    private static var groups: [String] {
        let listed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        // An extension lies in the folder `PlugIns` of its app.
        let own = Bundle.main.bundleURL
        let app = own.pathExtension == "appex" ? Bundle(url: own.deletingLastPathComponent().deletingLastPathComponent()) : .main
        return listed + ["group.\(app?.bundleIdentifier ?? "")", "group.org.sonorahq.sonora"]
    }

    private static var file: URL? { folder?.appendingPathComponent("board.json") }

    static func read() -> WidgetBoard {
        guard let file, let data = try? Data(contentsOf: file) else { return .empty }
        return (try? JSONDecoder().decode(WidgetBoard.self, from: data)) ?? .empty
    }

    /// The widgets read it while the phone is locked as well.
    static func write(_ board: WidgetBoard) throws {
        guard let folder, let file else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(board).write(
            to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func cover(_ name: String?) -> UIImage? {
        guard let name, let folder else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(name).path)
    }
}
