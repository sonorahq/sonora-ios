import Foundation
import Observation
import SwiftUI

/// The settings as the core keeps them for the account on show, for as long as their sheet is open.
/// Every change goes to the core and is read back from there.
@MainActor
@Observable
final class SettingsModel {
    private(set) var preferences: Preferences
    private(set) var scrobblers: [Scrobbler]
    @ObservationIgnored let core: Sonora

    init(core: Sonora) {
        self.core = core
        preferences = core.preferences()
        scrobblers = core.scrobblers()
    }

    /// Runs a change and shows what came of it.
    func change(_ change: (Sonora) -> Void) {
        change(core)
        reload()
    }

    /// Reads the settings again, which are others for another account.
    func reload() { preferences = core.preferences() }

    func changeScrobblers(_ change: (Sonora) -> Void) {
        change(core)
        scrobblers = core.scrobblers()
    }
}

/// Keeps the settings of a sheet to the account on show, and hands the player what is set about the
/// lyrics. A page that account has no use for closes.
struct SettingsFollower: ViewModifier {
    let model: SettingsModel?
    @Binding var path: [SheetRoute]

    @Environment(AppModel.self) private var app

    /// What the settings hang on: the account and whether its session is there.
    private struct Shown: Equatable {
        let account: Account?
        let session: String
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Shown(account: app.active, session: app.session)) { model?.reload() }
            .onChange(of: model?.preferences) { _, preferences in
                guard let preferences else { return }
                app.player.take(preferences.lyrics)
                if !preferences.lyrics.on, app.shell.mode == .lyrics { app.shell.show(.lyrics) }
                if let gone = path.firstIndex(where: { !preferences.offers($0) }) { path.removeSubrange(gone...) }
            }
    }
}

extension Preferences {
    /// Whether anything about the playback can be set.
    var shapesPlayback: Bool {
        normalisation != nil || gapless != nil || sponsorblock != nil || blockAi != nil || stream != nil
            || spotifyConnect != nil
    }

    /// Whether the page has anything to set.
    func offers(_ route: SheetRoute) -> Bool {
        switch route {
        case .playback: shapesPlayback
        case .stream(let kind, _): stream?.kind == kind && stream?.converts == true
        case .equalizer: equalizer != nil
        case .lyricsSources: lyrics.on
        default: true
        }
    }
}

/// Hands the page a link is approved on, which the core names on its own thread, to the sheet.
final class LinkRelay: LinkPage, @unchecked Sendable {
    private let deliver: @MainActor (String) -> Void

    init(_ deliver: @escaping @MainActor (String) -> Void) {
        self.deliver = deliver
    }

    func approve(url: String) {
        Task { @MainActor in deliver(url) }
    }
}
