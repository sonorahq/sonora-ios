import Foundation
import Observation
import SwiftUI

/// How far a page is with its data.
enum Load<Value> {
    case loading
    case loaded(Value)
    /// With the reason in words, where there is one worth showing.
    case failed(String?)
}

/// Hands what the core found out about the accounts by itself, on its own thread, to the app.
private final class AccountRelay: AccountWatcher, @unchecked Sendable {
    private let back: @MainActor (String) -> Void
    private let gone: @MainActor (String, SignInProblem) -> Void

    init(back: @escaping @MainActor (String) -> Void, gone: @escaping @MainActor (String, SignInProblem) -> Void) {
        self.back = back
        self.gone = gone
    }

    func returned(slug: String) {
        Task { @MainActor in back(slug) }
    }

    func lapsed(slug: String, problem: SignInProblem) {
        Task { @MainActor in gone(slug, problem) }
    }
}

/// The app's state above any one page: the core, who is signed in and which account is shown.
@MainActor
@Observable
final class AppModel {
    /// Nil only when the core could not start.
    let core: Sonora?
    let player: Player
    let downloads: Downloads
    let listening: Sessions
    /// The Jam of the Spotify account.
    let jams: Jams
    let suggestions: Suggestions
    /// The listener's own account with Sonora, whichever services they play from.
    let own: OwnAccount
    let widgets: WidgetFeed

    private(set) var services: [Service] = []
    private(set) var accounts: [Account] = []
    /// Every sign-in on the phone, with those that did not come back.
    private(set) var kept: [KeptAccount] = []
    /// Why a kept sign-in did not come back, by its slug.
    private(set) var lapsed: [String: String] = [:]
    /// The hearts, the playlists and the library of the active account.
    let library: LibraryModel
    /// Goes up with every sign-in, so signing in again to a service replaces what its guest saw, and
    /// when the shown account comes back, so its pages read again.
    private var sessions = 0
    /// A short message shown over the page for a few seconds.
    var toast: String? {
        didSet {
            toastSerial += 1
            let before = toastAction
            toastAction = nil
            before?.gone()
        }
    }
    /// What the message offers to do, if anything.
    private(set) var toastAction: ToastAction?
    /// Goes up with every message, so the same words said again stay as long as new ones.
    private(set) var toastSerial = 0
    /// What pages that are opened again start with.
    let lastShown = LastShown()
    /// The comments on the songs opened last.
    let discussions = Discussions()
    /// Tells the pages when a library changed.
    let catalogue: LibraryStore
    /// The first sign-in, while the app shows that it went through.
    var arrival: Arrival?
    /// The sheet a menu opened.
    var sheet: AppSheet?
    /// The playlist whose deletion waits for a yes.
    var deleting: Playlist?
    /// The collections on their way into the queue, so that two taps add one only once.
    @ObservationIgnored var queueing: Set<PageRef> = []
    /// The bar, the player over it and what each tab has open.
    let shell = Shell()
    /// The account the open pages belong to.
    @ObservationIgnored private var settled: Account?
    @ObservationIgnored private var systemPlayer: SystemPlayerHost?

    /// Whether the way into the app was gone through once, after which a new first sign-in leads straight to Home.
    private var onboarded: Bool {
        get { UserDefaults.standard.bool(forKey: "onboarded") }
        set { UserDefaults.standard.set(newValue, forKey: "onboarded") }
    }

    /// The account chosen to be shown. The core stops the music when that is a switch.
    var activeSlug: String? {
        didSet {
            UserDefaults.standard.set(activeSlug, forKey: "active-account")
            guard activeSlug != oldValue else { return }
            core?.showAccount(slug: activeSlug)
            settle()
        }
    }

    /// The account the pages show. Falls back to the first one signed in.
    var active: Account? {
        accounts.first { $0.slug == activeSlug } ?? accounts.first
    }

    /// Names the session the pages show. What a page read belongs to one session, and a page
    /// reads again when this changes.
    var session: String { "\(active?.slug ?? "")#\(sessions)" }

    init() {
        let events = PlayerEvents()
        Storage.prepare()
        do {
            let core = try Sonora.start(
                logFile: Storage.caches.appendingPathComponent("core.log").path, dataDir: Storage.support.path,
                listener: events)
            self.core = core
        } catch {
            core = nil
            NSLog("the core did not start: %@", String(describing: error))
        }
        catalogue = LibraryStore(core: core)
        player = Player(core: core)
        downloads = Downloads(core: core)
        listening = Sessions(core: core)
        suggestions = Suggestions(core: core)
        own = OwnAccount(core: core)
        jams = Jams(core: core)
        widgets = WidgetFeed(core: core)
        var say: (String) -> Void = { _ in }
        library = LibraryModel(core: core) { say($0) }
        events.player = player
        events.sessions = listening
        listening.say = { [weak self] words in self?.toast = words }
        listening.follow = { [weak self] slug in self?.activeSlug = slug }
        say = { [weak self] in self?.toast = $0 }
        catalogue.onChange = { [weak self] slug, whole in self?.library.follow(slug, likes: whole) }
        player.onProblem = { [weak self] problem in self?.report(problem) }
        downloads.say = { [weak self] words in self?.toast = words }
        own.say = { [weak self] words in self?.toast = words }
        jams.say = { [weak self] words in self?.toast = words }
        own.onPlays = { [widgets] signedIn in
            if !signedIn { widgets.partFromDevices() }
            widgets.readRecents()
        }
        player.onMessage = { [weak self] words in self?.toast = words }
        player.onNotice = { [weak self] notice in self?.tell(notice) }
        library.heartsChanged = { [player] in player.heartsChanged() }
        library.onDelete = { [suggestions, shell] playlist in
            suggestions.forget(playlist)
            shell.forget { $0.leads(to: playlist.route) }
        }
        player.onReport = { [weak self] playback in
            guard let self else { return }
            // The core also turns to another device or back by itself, which only the player tells of.
            if playback.away != nil || !own.devices.isEmpty { own.look() }
            systemPlayer?.stands(aside: playback.away != nil)
            suggest(playback)
            widgets.follow(playback)
        }
        answerWidgets()
        player.heart = { [weak self] track in
            guard let self, canLike, track.provider == active?.slug else { return nil }
            return (isLiked(track), { self.toggleLike(track) })
        }
        activeSlug = UserDefaults.standard.string(forKey: "active-account")
        core?.showAccount(slug: activeSlug)
        if let core {
            let minter = TokenMinter(core: core)
            Task { await minter.run() }
            let checks = CheckHost(core: core)
            Task { await checks.run() }
            core.attachWebPlayer(player: WebPlayerHost(core: core))
            let host = SystemPlayerHost(core: core)
            systemPlayer = host
            core.attachSystemPlayer(player: host)
        }
        restore()
    }

    /// Tells the listener why the playing song does not play.
    private func report(_ problem: Problem) {
        let track = player.track
        let service = accounts.first { $0.slug == track?.provider }?.service
        let words = problem.message(song: track?.name ?? Words.thisSong, service: service ?? Words.theService)
        if case .unsubscribed(let upgrade) = problem, let page = URL(string: upgrade), page.scheme != nil {
            offer(words, ToastAction(label: Words.toastPlanUpgrade) { UIApplication.shared.open(page) })
        } else if problem == .denied {
            sheet = .devices(track?.provider ?? "")
        } else if case .deviceLost(let device) = problem {
            // Spotify has devices of its own, which an account that may not play here has listed elsewhere.
            let provider = track?.provider ?? ""
            let ours = own.devices.contains { $0.name == device } || own.remote && kind(of: provider) != "spotify"
            offer(words, ToastAction(label: Words.devices) { [weak self] in self?.sheet = ours ? .ownDevices : .devices(provider) })
        } else if problem == .gated {
            offerSignIn(words, slug: track?.provider ?? "")
        } else {
            toast = words
        }
    }

    /// Says what needs an account, with the way to sign in to it where there is one.
    func offerSignIn(_ words: String, slug: String) {
        guard signInSheet(slug) != nil else { return toast = words }
        offer(words, ToastAction(label: Words.settingsProviderSignIn) { [weak self] in self?.signIn(slug) })
    }

    /// Opens the sign-in for an account's place, for a guest or for a session that ended.
    func signIn(_ slug: String) {
        if let next = signInSheet(slug) { sheet = next }
    }

    private func signInSheet(_ slug: String) -> AppSheet? {
        let account = kept.first { $0.slug == slug }
        guard let service = services.first(where: { $0.slug == slug || $0.kind == account?.kind }) else { return nil }
        return .signIn(service, lapsed[slug] == nil ? nil : account)
    }

    /// Hands the message on show to a sheet, which would hide it, and reads it to VoiceOver.
    func takeToast() -> String? {
        guard let words = toast else { return nil }
        toast = nil
        AccessibilityNotification.Announcement(words).post()
        return words
    }

    /// Shows a message with a button.
    func offer(_ words: String, _ action: ToastAction) {
        toast = words
        toastAction = action
    }

    private func tell(_ notice: PlayerNotice) {
        func undo(_ words: String, _ number: UInt64) {
            offer(
                words,
                ToastAction(label: Words.commonUndo, gone: { [player] in player.settleQueue(number) }) { [player] in
                    player.undoQueue(number)
                })
        }
        switch notice {
        case .sleepEnded: toast = Words.toastSleepEnded
        case .queueRemoved(let number, let count, let name):
            undo(count == 1 ? Words.toastQueueRemovedTrack(name: name) : Words.toastQueueRemovedTracks(count), number)
        case .queueCleared(let number): undo(Words.toastQueueCleared, number)
        case .keyRefused(let service): toast = Words.toastScrobbleKeyRefused(name: service)
        }
    }

    /// Lists every sign-in kept on the phone, so the first screen shows its account, and brings
    /// their sessions back behind it. The core holds what the pages ask until then.
    private func restore() {
        guard let core else { return }
        refresh()
        // Whoever has an account already knows the app.
        if !kept.isEmpty { onboarded = true }
        core.watchAccounts(
            watcher: AccountRelay(
                back: { [weak self] slug in self?.returned(slug) },
                gone: { [weak self] slug, problem in self?.lapse(slug, problem) }))
        Task { await bringBack(kept, with: core) }
    }

    /// Tries the kept sign-ins that did not come back once more.
    func restoreLapsed() async {
        guard let core else { return }
        let away = Set(accounts.filter(\.away).map(\.slug))
        await bringBack(kept.filter { lapsed[$0.slug] != nil || away.contains($0.slug) }, with: core)
        for slug in away where accounts.contains(where: { $0.slug == slug && !$0.away }) { returned(slug) }
    }

    /// Asks for the accounts that are out of reach without waiting for the core's next try.
    func checkAccounts() { core?.checkAccounts() }

    private func returned(_ slug: String) {
        refresh()
        guard slug == active?.slug else { return }
        sessions += 1
        shell.forget()
        settle()
    }

    /// Takes in that a service refused an account the listener was signed in to.
    private func lapse(_ slug: String, _ problem: SignInProblem) {
        lapsed[slug] = CoreError.SignIn(problem: problem, message: "").friendly
        let name = accounts.first { $0.slug == slug }?.service ?? Words.theService
        refresh()
        offerSignIn(Words.toastSessionInvalidated(name: name), slug: slug)
    }

    /// Opens kept sign-ins all at once and takes each in as it lands. The hearts of the shown one
    /// are read then, since nobody knew before whether it has any.
    private func bringBack(_ kept: [KeptAccount], with core: Sonora) async {
        await withTaskGroup(of: (String, String?).self) { group in
            for account in kept {
                group.addTask {
                    do {
                        let back = try await core.restore(slug: account.slug)
                        return (account.slug, back == nil ? Words.signInCredentials : nil)
                    } catch {
                        NSLog("restore of %@ failed: %@", account.slug, String(describing: error))
                        return (account.slug, error.friendly)
                    }
                }
            }
            for await (slug, reason) in group {
                lapsed[slug] = reason
                refresh()
                if reason == nil, slug == active?.slug { settle() }
            }
        }
    }

    /// The sign-ins that are kept but did not come back.
    var fallen: [KeptAccount] {
        kept.filter { account in lapsed[account.slug] != nil && !accounts.contains { $0.slug == account.slug } }
    }

    /// The services left to sign in to. One with a guest session stays while it has another way in,
    /// and one that keeps several accounts always does.
    var addable: [Service] {
        services.filter { service in
            guard !service.several, let account = accounts.first(where: { $0.slug == service.slug }) else { return true }
            return !account.authenticated && service.methods.contains { $0 != .anonymous }
        }
    }

    /// Those of them the account sheet offers. A service whose only account did not come back has its
    /// row among the accounts there.
    var offered: [Service] {
        addable.filter { service in service.several || !fallen.contains { $0.kind == service.kind } }
    }

    func isGuest(of service: Service) -> Bool {
        accounts.contains { $0.slug == service.slug && !$0.authenticated }
    }

    /// What an account is called in a list, which for two servers of one name has a number.
    func name(of account: Account) -> String {
        guard account.authenticated else { return Words.guest }
        let several = services.contains { $0.kind == account.kind && $0.several }
        return (several ? kept.first { $0.slug == account.slug }?.label : nil) ?? account.name
    }

    /// The kind of service an account's slug belongs to.
    private func kind(of slug: String) -> String { String(slug.prefix { $0 != "-" }) }

    /// The service of a song that is not of the shown account. Nil for one that is and for a file of the listener's own.
    func elsewhere(_ track: Track) -> String? {
        guard track.provider != active?.slug else { return nil }
        return services.first { $0.kind == kind(of: track.provider) }?.name
    }

    /// Reads the services and accounts again after a sign-in or a sign-out. The chosen account stays
    /// chosen while its sign-in is kept, so a start without a connection does not forget it.
    func refresh() {
        guard let core else { return }
        services = core.services()
        accounts = core.accounts()
        kept = core.keptAccounts()
        if accounts.isEmpty { shell.restart() }
        if active?.slug != activeSlug, !kept.contains(where: { $0.slug == activeSlug }) {
            activeSlug = active?.slug
        }
        // Another account may be shown without being the chosen one, when that one is out.
        if library.slug != active?.slug ?? "" { settle() }
    }

    /// Takes in an account that signed in, or one that was changed and opened again.
    func signedIn(_ account: Account) {
        if accounts.isEmpty { arrival = Arrival(account, invites: !onboarded && own.account == nil) }
        lapsed[account.slug] = nil
        sessions += 1
        shell.forget()
        // What they offer may have been that of a guest.
        discussions.clear()
        refresh()
        if activeSlug == account.slug { settle() } else { activeSlug = account.slug }
    }

    /// Ends the way into the app.
    func arrived() {
        arrival = nil
        onboarded = true
    }

    func signOut(_ slug: String) {
        core?.signOut(slug: slug)
        suggestions.forget(slug)
        lapsed[slug] = nil
        refresh()
    }

    /// What the service of a song offers for it. An account that comes back may offer more than before, so
    /// whoever asks in a view is drawn again then.
    func features(of track: Track) -> SongFeatures {
        _ = session
        return core?.songFeatures(provider: track.provider, trackId: track.id) ?? SongModel.none
    }

    func isLiked(_ track: Track) -> Bool { library.isLiked(track) }

    /// Whether hearts are shown at all, which a guest session has no use for.
    var canLike: Bool { library.likes }

    func toggleLike(_ track: Track) { library.toggleLike(track) }

    /// The liked songs an artist is on.
    func favorites(of artist: String, in provider: String) -> [Track] {
        guard provider == active?.slug else { return [] }
        return library.likedTracks.filter { track in track.artistRefs.contains { $0.id == artist } }
    }

    /// Turns the app to the active account and reads its hearts. Only one account is in use at a time,
    /// so whatever is open of the one before closes. The same account in the hands of another listener
    /// counts as another one, as it does for the core.
    private func settle() {
        let before = settled
        settled = active
        var handed = false
        if let before {
            let other = before.slug != active?.slug
            handed = before.profile != nil && active?.profile != nil && before.profile != active?.profile
            if handed, !other { suggestions.forget(before.slug) }
            if other || handed {
                shell.clear()
                discussions.clear()
                if sheet?.belongs == true { sheet = nil }
                deleting = nil
            }
            // The core has to hear of an account that is shown without having been chosen.
            if other, let slug = active?.slug { core?.showAccount(slug: slug) }
        }
        library.show(active)
        widgets.show(active?.slug, handed: handed)
    }
}

/// A button on a message.
struct ToastAction {
    let label: String
    /// Called once the message is gone, whether the button was tapped or not.
    var gone: () -> Void = {}
    let run: () -> Void
}

extension Account {
    /// Whether its service was asked and did not answer.
    var unreachable: Bool { away && !opening }
}

extension Problem {
    /// What the listener is told when a track does not play.
    func message(song: String, service: String) -> String {
        switch self {
        case .unavailable, .refused: Words.toastTrackUnplayable(name: song)
        case .denied: Words.problemDenied(name: service)
        case .deviceLost(let device): Words.toastAccountDeviceLost(name: device)
        case .timedOut: Words.toastTrackTimedOut(name: song)
        case .throttled: Words.toastStillThrottled(name: service)
        case .gated: Words.toastSignInToPlay(name: service)
        case .unsubscribed: Words.toastPlanRefused(name: service)
        case .blocked: Words.toastNetworkBlocked(name: service)
        case .offline: Words.troubleOffline
        case .stopped(let timedOut):
            timedOut ? Words.toastPlaybackTimedOut : Words.toastPlaybackStopped
        case .noRadio(let name): Words.toastRadioFailed(name: name)
        // It comes before the core reports the song it is about, so it cannot name it.
        case .failed: Words.problemFailed
        }
    }
}

extension CoreError {
    /// What the listener is told when the phone has no connection.
    static let unreachable = Words.troubleOffline

    /// What the listener is told, or nil when only the log knows more.
    fileprivate var words: String? {
        switch self {
        case .NotSignedIn: Words.errorNotSignedIn
        case .Offline: Self.unreachable
        case .Busy: Words.troubleBusy
        case .Blocked: Words.troubleBlocked
        case .SignIn(let problem, _):
            switch problem {
            case .premium: Words.signInPremium
            case .subscription: Words.signInSubscription
            case .region: Words.signInRegion
            case .credentials: Words.signInCredentials
            case .password: Words.loginProblemPassword
            case .network: Words.loginProblemNetwork
            case .blocked: Words.loginProblemBlocked
            case .cancelled: Words.loginProblemCancelled
            case .refused: Words.signInRefused
            }
        case .Failed: nil
        }
    }
}

extension Error {
    /// Why a page did not load, or nil when there is nothing to add to that.
    var reason: String? { (self as? CoreError)?.words }

    /// Why a sign-in did not go through.
    var friendly: String { reason ?? Words.loginFailedTitle }
}
