import Foundation
import Observation

/// The Sonora Session the listener is in, as the core tells it. The core keeps playback in step. This
/// passes on what the listener asks for and puts what it says into words.
@MainActor
@Observable
final class Sessions {
    private let core: Sonora?

    private(set) var together = Together.apart
    /// Why the last start or join did not go through, for the sheet it was asked for in.
    private(set) var failure: String?
    /// Whether that sheet is open.
    @ObservationIgnored var watched = false
    /// Shows the listener a few words.
    @ObservationIgnored var say: ((String) -> Void)?
    /// Shows the account the session plays from.
    @ObservationIgnored var follow: ((String) -> Void)?

    init(core: Sonora?) { self.core = core }

    var current: SharedSession? {
        if case .here(let session) = together { session } else { nil }
    }

    var joining: Bool { together == .joining }

    /// Whether play and pause wait for the session to go on from a song that cannot play here.
    var holds: Bool { current?.wait != nil }

    /// Whether going to another song waits too, which it does for everybody but the host.
    var holdsSteps: Bool { current.map { $0.wait != nil && !$0.hosting } ?? false }

    /// What the player waits for.
    var waiting: String? {
        current?.wait.map {
            $0.looking ? Words.playerSessionLooking(name: $0.song) : Words.playerSessionHeld(name: $0.song)
        }
    }

    func apply(_ together: Together) { self.together = together }

    func start() {
        failure = nil
        core?.startSession()
    }

    func join(_ code: String) {
        failure = nil
        core?.joinSession(code: code)
    }

    func leave() { core?.leaveSession() }

    func remove(_ member: SessionMember) { core?.removeFromSession(member: member.id) }

    func forgetFailure() { failure = nil }

    func tell(_ notice: SessionNotice) {
        if watched, notice.failsEntry { failure = notice.words } else { say?(notice.words) }
    }
}

extension SessionNotice {
    /// Whether it is about a start or a join.
    fileprivate var failsEntry: Bool {
        switch self {
        case .startNeedsAccount, .joinNeedsAccount, .notFound, .needsService, .unsupported, .full, .tooManyTries,
            .tooManySessions, .unreachable, .failed:
            true
        case .lost, .ended, .left, .removed, .songMissing, .songNotLooked, .songClean, .songFailed: false
        }
    }

    fileprivate var words: String {
        switch self {
        case .startNeedsAccount: Words.toastSessionNeedsProvider
        case .joinNeedsAccount: Words.toastSessionJoinNeedsProvider
        case .notFound: Words.toastSessionNotFound
        case .needsService(let service): Words.toastSessionProvider(name: service)
        case .unsupported: Words.toastSessionUnsupported
        case .full: Words.toastSessionFull
        case .tooManyTries: Words.toastSessionRateLimited
        case .tooManySessions: Words.toastSessionTooMany
        case .unreachable: Words.toastSessionUnreachable
        case .failed: Words.toastSessionFailed
        case .lost: Words.toastSessionLost
        case .ended: Words.toastSessionEnded
        case .left: Words.toastSessionLeft
        case .removed: Words.toastSessionKicked
        case .songMissing(let song):
            Words.toastSessionNotHere(name: song)
        case .songNotLooked(let song):
            Words.toastSessionLookupFailed(name: song)
        case .songClean(let song):
            Words.toastSessionCleanOnly(name: song)
        case .songFailed(let song):
            Words.toastSessionTrackFailed(name: song)
        }
    }
}

extension SessionServerAnswer {
    /// Why an address was not saved, or nil when it was.
    var failure: String? {
        switch self {
        case .saved: nil
        case .empty: Words.toastSessionsServerEmpty
        case .malformed: Words.toastSessionsServerMalformed
        case .silent: Words.toastSessionsServerSilent
        }
    }
}
