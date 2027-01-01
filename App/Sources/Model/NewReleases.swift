import Observation

/// Hands the core's word that the feed of releases changed to the main actor.
private final class ReleaseRelay: ReleaseListener, @unchecked Sendable {
    private let heard: @MainActor () -> Void

    init(_ heard: @escaping @MainActor () -> Void) { self.heard = heard }

    func changed() {
        Task { @MainActor in heard() }
    }
}

/// What the artists an account follows brought out lately, as far as the core has read it.
@MainActor
@Observable
final class NewReleases {
    let provider: String
    private(set) var feed: ReleaseFeed?
    private(set) var failed: String??
    /// Whether a step is still under way.
    var reads: Bool { steps > 0 || feed?.loading == true }
    var kinds: [ReleaseFilter] = [.albums, .singles, .compilations] { didSet { look() } }

    private let core: Sonora?
    private var steps = 0
    /// Waited for before anything changes, so that a page does not fill while it flies in.
    @ObservationIgnored var settles: () async -> Void = {}

    init(provider: String, core: Sonora?) {
        (self.provider, self.core) = (provider, core)
    }

    /// Takes what the core read of the feed before, if that is anything to show.
    func recall() {
        if let known = core?.releaseFeed(provider: provider, kinds: kinds), !known.groups.isEmpty { feed = known }
    }

    /// Reads the feed unless that was done before.
    func open() async { if feed == nil { await step(.open) } }

    func step(_ step: ReleaseStep) async {
        guard let core else { return }
        steps += 1
        failed = nil
        do {
            try await core.readReleases(
                provider: provider, step: step,
                listener: ReleaseRelay { [weak self] in
                    Task {
                        await self?.settles()
                        self?.look()
                    }
                })
        } catch {
            if !Task.isCancelled { failed = .some(error.reason) }
        }
        await settles()
        steps -= 1
        look()
    }

    private func look() { feed = core?.releaseFeed(provider: provider, kinds: kinds) }
}
