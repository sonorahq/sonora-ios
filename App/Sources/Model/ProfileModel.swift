import Observation
import SwiftUI

/// Receives the page of an account while the covers on it are on their way.
private final class ProfileRelay: ProfileSink, @unchecked Sendable {
    private let deliver: @MainActor (ProfileDetail) -> Void

    init(_ deliver: @escaping @MainActor (ProfileDetail) -> Void) { self.deliver = deliver }

    func profile(profile: ProfileDetail) {
        Task { @MainActor in deliver(profile) }
    }
}

/// The page of one account and whether the listener follows it. The core holds what was read, so two
/// pages of one account agree, and so do the page of an artist and that of their account.
@MainActor
@Observable
final class ProfileModel {
    let provider: String
    let id: String
    private(set) var load: Load<ProfileDetail> = .loading
    /// What the listener asked for last while the service has yet to agree. It takes no other press
    /// until then.
    private var wish: Bool?

    @ObservationIgnored private let core: Sonora?
    @ObservationIgnored private let say: (String) -> Void
    /// The top of the page as it was last shown, which stands there until it is read again.
    @ObservationIgnored private let last: ProfileDetail?
    /// Whether it is the listener's own page.
    @ObservationIgnored private let own: Bool
    @ObservationIgnored private let keep: (ProfileDetail) -> Void

    init(provider: String, id: String, app: AppModel) {
        (self.provider, self.id, core) = (provider, id, app.core)
        let (key, session) = ("profile/\(provider)/\(id)", app.session)
        own = app.accounts.contains { $0.slug == provider && $0.page?.id == id }
        last = app.lastShown.value(of: key, in: session)
        keep = { [lastShown = app.lastShown] in lastShown.keep($0, of: key, in: session) }
        say = { [weak app] in app?.toast = $0 }
    }

    /// The page as far as anyone knows it. Its shelves are only in `load`.
    var detail: ProfileDetail? { load.value ?? last }

    /// Whether the listener follows the account, or nil where they cannot change that.
    var followed: Bool? { detail?.followed.map { wish ?? $0 } }

    /// Whether the button to follow is still to come, which keeps its place meanwhile. Nobody follows
    /// themselves.
    var mayFollow: Bool { detail == nil && load.waits && !own && core?.abilities(provider: provider).follows == true }

    /// Shows what the core has from before and reads the page anew behind it.
    func read(on card: PageCard?) async {
        guard let core else { return }
        if load.value == nil {
            load = .loading
            if let kept = await Self.kept(core, provider, id) {
                guard await canShowDetail(on: card) else { return }
                take(kept)
            }
        }
        var whole = false
        let early = ProfileRelay { [weak self] detail in
            Task {
                if await canShowDetail(on: card), !whole { self?.take(detail) }
            }
        }
        do {
            let detail = try await core.profile(provider: provider, id: id, sink: early)
            guard await canShowDetail(on: card) else { return }
            whole = true
            take(detail)
        } catch {
            guard load.value == nil, !Task.isCancelled else { return }
            await card?.rests()
            if !Task.isCancelled { load = .failed(error.reason) }
        }
    }

    /// Takes over what the core holds by now, after the listener followed the artist of this account.
    func follow() async {
        guard let core, load.value?.artistId != nil, let kept = await Self.kept(core, provider, id) else { return }
        take(kept)
    }

    /// Follows the account or stops following it. The button shows it at once and goes back when the
    /// service refuses.
    func toggleFollow() {
        guard let core, wish == nil, let was = followed else { return }
        Haptic.tap()
        wish = !was
        Task {
            defer { wish = nil }
            do {
                try await core.setProfileFollowed(provider: provider, id: id, followed: !was)
                guard var next = await Self.kept(core, provider, id) ?? load.value else { return }
                next.followed = !was
                take(next)
            } catch {
                say(error.reason ?? Words.toastFollowFailed)
            }
        }
    }

    private func take(_ detail: ProfileDetail) {
        guard detail != load.value else { return }
        withAnimation(load.value == nil ? nil : .smooth(duration: 0.3)) { load = .loaded(detail) }
        var top = detail
        top.shelves = []
        keep(top)
    }

    /// Copies every song of the page across the bridge, which the main thread is kept out of.
    @concurrent private static func kept(_ core: Sonora, _ provider: String, _ id: String) async -> ProfileDetail? {
        core.keptProfile(provider: provider, id: id)
    }
}
