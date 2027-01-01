import BackgroundTasks
import Foundation
import Network
import Observation
import UIKit

/// Hands what the core reports about downloads, on its own threads, to the model.
private final class DownloadsRelay: DownloadsListener, @unchecked Sendable {
    private let change: @MainActor () -> Void
    private let progress: @MainActor () -> Void

    init(change: @escaping @MainActor () -> Void, progress: @escaping @MainActor () -> Void) {
        self.change = change
        self.progress = progress
    }

    func changed() { Task { @MainActor in change() } }
    func progressed() { Task { @MainActor in progress() } }
}

/// What can be downloaded as a whole: an album, a playlist or the favorite songs of an account.
struct Downloadable: Hashable {
    let kind: CollectionKind
    let provider: String
    let id: String
    let name: String

    static func favorites(of provider: String) -> Downloadable {
        Downloadable(kind: .favorites, provider: provider, id: "", name: Words.libraryLikedSongs)
    }
}

/// The songs kept on the phone. The core holds the list and does the work. This asks it whenever a
/// view draws, and tells the views when to draw again.
@MainActor
@Observable
final class Downloads {
    /// Shows the listener a short message.
    @ObservationIgnored var say: (String) -> Void = { _ in }

    @ObservationIgnored private let core: Sonora?
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let background = BackgroundDownloads()
    /// Goes up when anything was added, finished or removed.
    private var revision = 0
    /// Goes up while downloads run, as they get further.
    private var beat = 0
    /// The collections whose songs the core is still reading. It tells of them only once it has some,
    /// which takes a while for a long list.
    private var listing: Set<Downloadable> = []
    /// Goes up when the phone has a network again after it had none.
    private(set) var returns = 0
    /// Whether the phone has any network.
    @ObservationIgnored private(set) var reachable = true

    init(core: Sonora?) {
        self.core = core
        guard let core else { return }
        core.watchDownloads(
            listener: DownloadsRelay(
                change: { [weak self] in self?.moved(whole: true) },
                progress: { [weak self] in self?.moved(whole: false) }))
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            core.setNetwork(reachable: reachable, metered: path.isExpensive)
            Task { @MainActor in self?.heard(reachable) }
            if reachable { NotificationCenter.default.post(name: ImageStore.hopeful, object: nil) }
        }
        monitor.start(queue: DispatchQueue(label: "sonora.network"))
        ImageStore.shared.open(core)
        background.core = core
    }

    private func heard(_ reachable: Bool) {
        if reachable, !self.reachable { returns += 1 }
        self.reachable = reachable
    }

    private func moved(whole: Bool) {
        if whole { revision += 1 } else { beat += 1 }
        background.follow()
    }

    /// Whether songs of this account can be downloaded.
    func offers(_ provider: String) -> Bool {
        _ = revision
        return core?.offersDownloads(provider: provider) ?? false
    }

    /// Whether an account has a page of downloads. One that is out of reach shows what it has.
    func has(_ provider: String) -> Bool {
        offers(provider) || !list(of: provider).songs.isEmpty
    }

    /// Where a song stands, or nil when it was never asked for.
    func state(of track: Track) -> DownloadState? {
        _ = revision
        return core?.trackDownload(provider: track.provider, trackId: track.id)
    }

    /// Where a collection stands, or nil when it was not downloaded as a whole.
    func state(of whole: Downloadable) -> CollectionDownload? {
        _ = (revision, beat)
        return core?.collectionDownload(provider: whole.provider, kind: whole.kind, id: whole.id)
            ?? (listing.contains(whole) ? CollectionDownload(state: .waiting, done: 0, total: 0, share: 0) : nil)
    }

    /// Whether a collection was downloaded as a whole or is on its way. A view that asks only this
    /// does not draw again with every step.
    func keeps(_ whole: Downloadable) -> Bool {
        _ = revision
        return core?.collectionDownload(provider: whole.provider, kind: whole.kind, id: whole.id) != nil
    }

    /// Everything downloaded from an account but its favorites, which are asked for by themselves.
    func list(of provider: String) -> DownloadList {
        _ = revision
        return core?.downloads(provider: provider) ?? DownloadList(collections: [], songs: [])
    }

    /// What is on its way from an account besides its favorites.
    func underway(of provider: String) -> DownloadsUnderway {
        _ = (revision, beat)
        return core?.downloadsUnderway(provider: provider) ?? DownloadsUnderway(active: [], left: nil)
    }

    func download(_ tracks: [Track]) {
        guard let core, let first = tracks.first else { return }
        let count = core.downloadTracks(provider: first.provider, trackIds: tracks.map(\.id))
        guard count > 0 else { return }
        Haptic.tap()
        say(tracks.count == 1 ? Words.toastDownloadStarted(name: first.name) : Words.toastDownloadsStarted(count))
        background.start()
    }

    /// Downloads a collection with every song there is in it, and those that join it later.
    func download(_ whole: Downloadable) {
        guard let core else { return }
        Haptic.tap()
        say(Words.toastDownloadStarted(name: whole.name))
        background.start()
        listing.insert(whole)
        Task {
            defer { listing.remove(whole) }
            do {
                try await core.downloadCollection(provider: whole.provider, kind: whole.kind, id: whole.id)
            } catch {
                say(error.reason ?? Words.toastDownloadFailed)
            }
        }
    }

    /// Removes songs, or cancels them while they are on their way.
    func remove(_ tracks: [Track]) {
        guard let core, let first = tracks.first else { return }
        core.removeDownloadedTracks(provider: first.provider, trackIds: tracks.map(\.id))
    }

    /// Removes a collection, or cancels it while it is on its way.
    func remove(_ whole: Downloadable) {
        listing.remove(whole)
        core?.removeDownloadedCollection(provider: whole.provider, kind: whole.kind, id: whole.id)
    }

    func cancelAll(of provider: String) {
        guard let core else { return }
        let count = core.cancelDownloads(provider: provider)
        if count > 0 { say(Words.toastDownloadsCancelled(count)) }
    }

    func retry(_ provider: String) { core?.retryDownloads(provider: provider) }

    func removeAll() async { try? await core?.removeAllDownloads() }

    func clearPlayed() async { try? await core?.clearPlayed() }

    /// What the songs took when they were last counted, for a page to show while they are counted again.
    private(set) var usage: DownloadUsage?

    func count() async {
        if let counted = try? await core?.downloadUsage() { usage = counted }
    }

    var settings: DownloadSettings {
        get {
            _ = revision
            return core?.downloadSettings() ?? DownloadSettings(wifiOnly: true, keepsPlayed: true, cacheGigabytes: 2)
        }
        set {
            core?.setDownloadSettings(settings: newValue)
            revision += 1
        }
    }

    /// Lets the downloads go on for as long as iOS allows once the app is out of sight.
    func leave() { background.leave() }
}

/// Keeps downloads going while the app is in the background. A download the listener starts runs
/// on under iOS 26, with its progress shown by the system. Before that there is the half minute
/// every app gets, and a longer turn whenever the system finds one.
@MainActor
final class BackgroundDownloads {
    weak var core: Sonora?
    private var last = UIBackgroundTaskIdentifier.invalid
    /// The task of iOS 26 that runs right now, which has to be told how far the downloads are.
    private var continued: BGTask?
    private var registered = false

    private static let turn = "org.sonorahq.sonora.downloads"
    private static let unbroken = "org.sonorahq.sonora.downloads.continued"
    /// The turn iOS gave the app before or after it had a core to do the work.
    private static var waiting: BGTask?
    private static weak var current: BackgroundDownloads?

    init() { Self.current = self }

    /// Has to run before the app has finished launching.
    static func register() {
        let taken = BGTaskScheduler.shared.register(forTaskWithIdentifier: turn, using: .main) { task in
            MainActor.assumeIsolated {
                waiting = task
                task.expirationHandler = { Task { @MainActor in finish(false) } }
                current?.follow()
            }
        }
        if !taken { NSLog("downloads get no turn in the background") }
    }

    private static func finish(_ done: Bool) {
        waiting?.setTaskCompleted(success: done)
        waiting = nil
        if !done { current?.ask() }
    }

    /// Asks for a task that outlives the app going to the background. Only a tap may do that.
    func start() {
        guard #available(iOS 26, *), continued == nil else { return }
        // The system takes it only under the app's own id, which a build signed for one phone has not.
        guard Bundle.main.bundleIdentifier.map({ Self.unbroken.hasPrefix($0) }) == true else { return }
        if !registered {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.unbroken, using: .main) {
                [weak self] task in
                MainActor.assumeIsolated {
                    self?.continued = task
                    task.expirationHandler = { Task { @MainActor in self?.end(false) } }
                    self?.follow()
                }
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.unbroken, title: Words.downloadsActive, subtitle: "Sonora")
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("downloads stop with the app: %@", String(describing: error))
        }
    }

    /// Tells the running tasks how far the downloads are and ends them with the last song.
    func follow() {
        guard continued != nil || Self.waiting != nil || last != .invalid else { return }
        guard let left = core?.downloadsLeft() else {
            end(true)
            Self.finish(true)
            rest()
            return
        }
        if #available(iOS 26, *), let task = continued as? BGContinuedProcessingTask {
            task.progress.totalUnitCount = 1000
            task.progress.completedUnitCount = Int64(left.share * 1000)
            task.updateTitle(Words.downloadsActive, subtitle: Words.downloadsLeft(left.songs))
        }
    }

    private func end(_ done: Bool) {
        continued?.setTaskCompleted(success: done)
        continued = nil
    }

    /// Takes the half minute every app gets and asks for a longer turn later.
    func leave() {
        guard core?.downloadsLeft() != nil else { return }
        ask()
        guard last == .invalid else { return }
        last = UIApplication.shared.beginBackgroundTask(withName: "downloads") { [weak self] in
            MainActor.assumeIsolated { self?.rest() }
        }
    }

    private func rest() {
        guard last != .invalid else { return }
        UIApplication.shared.endBackgroundTask(last)
        last = .invalid
    }

    private func ask() {
        let request = BGProcessingTaskRequest(identifier: Self.turn)
        request.requiresNetworkConnectivity = true
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("downloads get no turn later: %@", String(describing: error))
        }
    }
}
