import Foundation
import Observation
import UIKit

/// Hands what the core hears of the Sonora account, on its own thread, to the app.
private final class OwnRelay: SonoraAccountWatcher, @unchecked Sendable {
    /// Set once on the main actor before the core knows the relay.
    weak var own: OwnAccount?

    func changed() {
        Task { @MainActor [own] in own?.read() }
    }

    func historyChanged() {
        Task { @MainActor [own] in own?.heardOfPlays() }
    }

    func dismissed() {
        Task { @MainActor [own] in own?.say(Words.toastAccountSignedOut) }
    }

    func elsewhere() {
        Task { @MainActor [own] in own?.look() }
    }

    func volume(percent: UInt8) {
        Task { @MainActor [own] in own?.sound(at: percent) }
    }
}

/// The listener's Sonora account, which keeps one history and one playback for all their devices and stands apart
/// from the services they play from. A sign-in lives here and not in its page, since the listener leaves it to look
/// for the mailed code.
@MainActor
@Observable
final class OwnAccount {
    /// Where a code was sent, for the sign-in to go on with.
    struct Sent: Equatable {
        let server: String
        let email: String
    }

    private let core: Sonora?
    private(set) var account: SonoraAccount?
    /// Whether the phone takes part in Sonora Remote, the playback the devices of the account share.
    var remote: Bool { account?.remote == true }
    private(set) var sent: Sent?
    /// Whether the server is being asked for a code or a sign-in.
    private(set) var busy = false
    /// Why the last step did not go through.
    private(set) var failure: String?
    /// Goes up when the history holds other plays than before, as those of another device.
    private(set) var plays = 0
    /// Where the music can play, this phone first: the listener's other Sonora apps and the devices of their services,
    /// such as those of Spotify Connect, which need no Sonora account. Empty while there is no other.
    private(set) var devices: [DeviceRow] = []
    /// Told that the history holds other plays than before, and whether somebody is still signed in.
    @ObservationIgnored var onPlays: (_ signedIn: Bool) -> Void = { _ in }
    /// Shows the listener a few words.
    @ObservationIgnored var say: (String) -> Void = { _ in }
    @ObservationIgnored private let loudness: Loudness
    @ObservationIgnored private var step: Task<Void, Never>?
    @ObservationIgnored private var front = false
    @ObservationIgnored private var lingering = UIBackgroundTaskIdentifier.invalid

    /// How long the core takes to send its last word and close its connection once the app is out of sight.
    private static let farewell = Duration.seconds(4)

    init(core: Sonora?) {
        self.core = core
        loudness = Loudness { core?.tellVolume(percent: $0) }
        let relay = OwnRelay()
        relay.own = self
        core?.watchSonoraAccount(watcher: relay)
        core?.tellPhoneName(name: UIDevice.current.name)
        read()
        look()
    }

    fileprivate func read() { account = core?.sonoraAccount() }

    fileprivate func heardOfPlays() {
        plays += 1
        onPlays(core?.sonoraAccount() != nil)
    }

    fileprivate func sound(at percent: UInt8) { loudness.set(percent) }

    /// Reads which devices are connected and which one has the music.
    func look() {
        let now = core?.deviceRows() ?? []
        if devices != now { devices = now }
    }

    /// Has a code mailed to `email`. An empty `server` means the official one.
    func ask(server: String, email: String) {
        take { try await $0.askSonoraCode(server: server, email: email) } then: { [self] in
            sent = Sent(server: server, email: email)
        }
    }

    /// Signs the phone in with the mailed code.
    func enter(_ code: String) {
        guard let sent else { return }
        let phone = UIDevice.current.name
        take {
            try await $0.enterSonoraAccount(server: sent.server, email: sent.email, code: code, device: phone)
        } then: { [self] in
            self.sent = nil
            read()
        }
    }

    private func take(_ ask: @escaping (Sonora) async throws -> SonoraEntry, then: @escaping @MainActor () -> Void) {
        guard let core, !busy else { return }
        busy = true
        failure = nil
        step = Task {
            let answer = (try? await ask(core)) ?? .unreachable
            guard !Task.isCancelled else { return }
            busy = false
            if answer == .done { then() } else { failure = answer.words }
        }
    }

    /// Goes back to the address, for another one.
    func restart() {
        step?.cancel()
        busy = false
        sent = nil
        failure = nil
    }

    func leave() {
        guard let core else { return }
        Task { try? await core.leaveSonoraAccount() }
    }

    /// Switches Sonora Remote. Without it the phone plays by itself and the other devices do not see it.
    func setRemote(_ on: Bool) {
        core?.setSonoraRemote(on: on)
        read()
        look()
    }

    /// Takes in whether the app is in front. The account and the services tell at once what other devices do while it is and while
    /// music plays.
    func stands(inFront now: Bool) {
        guard now != front else { return }
        front = now
        core?.followSonoraAccount(front: now)
        if now { loudness.look() } else { linger() }
    }

    /// Has the system leave an app that is out of sight the time to tell the other devices its last word.
    func linger() {
        guard account != nil || !devices.isEmpty, lingering == .invalid else { return }
        lingering = UIApplication.shared.beginBackgroundTask(withName: "account") { [weak self] in
            MainActor.assumeIsolated { self?.settled() }
        }
        Task {
            try? await Task.sleep(for: Self.farewell)
            settled()
        }
    }

    private func settled() {
        guard lingering != .invalid else { return }
        UIApplication.shared.endBackgroundTask(lingering)
        lingering = .invalid
    }
}

extension SonoraEntry {
    /// Why a step of the sign-in did not go through.
    fileprivate var words: String {
        switch self {
        case .badEmail: Words.accountBadEmail
        case .badServer: Words.settingsAccountBadAddress
        case .closed: Words.accountClosed
        case .wrongCode: Words.accountWrongCode
        case .busy: Words.settingsAccountBusy
        case .done, .unreachable: Words.settingsAccountUnreachable
        }
    }
}
