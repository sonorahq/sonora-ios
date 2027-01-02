import Foundation
import Observation

/// Hands what the core hears of the Jam, on its own thread, to the app.
private final class JamRelay: JamWatcher, @unchecked Sendable {
    /// Set once on the main actor before the core knows the relay.
    weak var jams: Jams?

    func changed(state: JamState) {
        Task { @MainActor [jams] in jams?.take(state) }
    }

    func notice(notice: JamNotice) {
        Task { @MainActor [jams] in jams?.tell(notice) }
    }
}

/// The Jam of the Spotify account, which Spotify keeps and the phone takes part in as one of its devices.
@MainActor
@Observable
final class Jams {
    private let core: Sonora?
    private(set) var state: JamState
    /// Whether Spotify was asked for a Jam and has yet to answer.
    private(set) var busy = false
    /// Shows the listener a few words.
    @ObservationIgnored var say: (String) -> Void = { _ in }

    init(core: Sonora?) {
        self.core = core
        state = core?.jamState() ?? JamState(available: false, jam: nil, invite: nil)
        let relay = JamRelay()
        relay.jams = self
        core?.watchJam(watcher: relay)
    }

    fileprivate func take(_ state: JamState) {
        self.state = state
        busy = false
    }

    fileprivate func tell(_ notice: JamNotice) {
        busy = false
        say(notice.words)
    }

    private func ask(_ ask: (Sonora) -> Void) {
        guard let core, !busy else { return }
        busy = true
        ask(core)
    }

    func start() { ask { $0.startJam() } }

    /// Looks up the Jam behind `link`, which then is the invite of `state`.
    func peek(_ link: String) { ask { $0.peekJam(link: link.trimmed) } }

    func join() { ask { $0.joinJam() } }

    func dismiss() { core?.dismissJamInvite() }

    /// Leaves the Jam, which ends it for everybody when the listener started it.
    func leave() { core?.leaveJam() }

    func remove(_ member: JamMember) { core?.removeFromJam(id: member.id) }
}

extension JamNotice {
    fileprivate var words: String {
        switch self {
        case .failed: Words.toastJamFailed
        case .unreadable: Words.toastJamUnreadable
        case .leaveFailed: Words.toastJamLeaveFailed
        case .needsConnect: Words.toastJamNeedsConnect
        case .ended: Words.toastJamEnded
        case .left: Words.toastJamLeft
        }
    }
}
