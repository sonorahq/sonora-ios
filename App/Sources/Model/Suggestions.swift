import Intents
import UIKit

/// A collection or a station the system can hand back to be played.
struct Offer: Equatable, Sendable {
    let provider: String
    let origin: Origin

    /// Nil where the core cannot start the same thing again from its id alone. In the library that is only
    /// the list of liked songs, which goes by another name in a `catalog` that holds more than those.
    init?(_ origin: Origin, of provider: String, catalog: Bool) {
        switch origin.kind {
        case .album, .playlist, .artist, .station: break
        case .library where origin.id == (catalog ? LibraryShelf.favorites : .songs).rawValue: break
        case .library, .search, .home, .radio: return nil
        }
        (self.provider, self.origin) = (provider, origin)
    }

    /// Reads what `intent` wrote down.
    init?(_ intent: INPlayMediaIntent) {
        guard let item = intent.mediaContainer ?? intent.mediaItems?.first, let identifier = item.identifier else { return nil }
        self.init(identifier: identifier, name: item.title ?? "")
    }

    /// Reads an `identifier` back.
    init?(identifier: String, name: String) {
        guard let parts = try? JSONDecoder().decode([String].self, from: Data(identifier.utf8)),
            parts.count == 3, let kind = Self.kinds.first(where: { $0.name == parts[0] })?.kind
        else { return nil }
        (provider, origin) = (parts[1], Origin(kind: kind, id: parts[2], name: name))
    }

    /// Names it for as long as it exists, whatever it is called.
    var identifier: String {
        let parts = [Self.kinds.first { $0.kind == origin.kind }?.name ?? "", provider, origin.id]
        return (try? JSONEncoder().encode(parts)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static let kinds: [(kind: OriginKind, name: String)] = [
        (.album, "album"), (.playlist, "playlist"), (.artist, "artist"), (.library, "library"), (.station, "station"),
    ]

    fileprivate var type: INMediaItemType {
        switch origin.kind {
        case .album: .album
        case .artist: .artist
        case .station: .station
        case .playlist, .library, .search, .home, .radio: .playlist
        }
    }

    /// The intent that starts it. Only one that names a container and nothing else is offered on the lock
    /// screen, as `Intents.intentdefinition` has it.
    fileprivate func intent(artist: String?, cover: Data?) -> INPlayMediaIntent {
        let item = INMediaItem(
            identifier: identifier, title: origin.name, type: type, artwork: cover.map { INImage(imageData: $0) },
            artist: artist)
        return INPlayMediaIntent(
            mediaItems: nil, mediaContainer: item, playShuffled: nil, playbackRepeatMode: .unknown,
            resumePlayback: nil, playbackQueueLocation: .unknown, playbackSpeed: nil, mediaSearch: nil)
    }
}

/// Tells the system what the listener starts. From that it works out by itself what to offer on the lock
/// screen, in Control Center and in its search.
@MainActor
final class Suggestions {
    private let core: Sonora?
    /// What plays, which the system knows of already.
    private var last: Offer?
    private var telling: Task<Void, Never>?
    /// The longest side of a cover the system gets, in pixels.
    private static let side: CGFloat = 300

    init(core: Sonora?) { self.core = core }

    /// What the system was told of, by account. It deletes only what it is given the name of.
    private var told: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "suggested") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "suggested") }
    }

    /// Tells the system of `offer` once, when it starts to play with `track`. Without an offer the next
    /// one counts as a new start. `cover` is the one it was tapped by, where only that is known.
    func played(_ offer: Offer?, with track: Track, cover: String?) {
        guard offer != last else { return }
        last = offer
        telling?.cancel()
        guard let offer else { return }
        telling = Task {
            let (artist, own) = await face(of: offer, with: track)
            let image = await ImageStore.shared.image(for: cover ?? own ?? track.cover)
            let small = await image?.byPreparingThumbnail(ofSize: Self.fitting(image?.size ?? .zero))
            guard !Task.isCancelled else { return }
            await tell(offer.intent(artist: artist, cover: small?.jpegData(compressionQuality: 0.85)), of: offer)
        }
    }

    /// Takes `offer` as what plays next because the listener picked it among the suggestions. Its intent has
    /// the cover, so `tell` gets that one again once it plays. Nil takes that back.
    func picked(_ offer: Offer?) {
        telling?.cancel()
        last = offer
    }

    /// Tells the system that `offer` started by `intent`. The lock screen has the latest starts first.
    func tell(_ intent: INPlayMediaIntent, of offer: Offer) async {
        let (provider, name) = (offer.provider, offer.identifier)
        let start = INInteraction(intent: intent, response: INPlayMediaIntentResponse(code: .success, userActivity: nil))
        start.groupIdentifier = name
        if told[provider]?.contains(name) != true { told[provider, default: []].append(name) }
        do { try await start.donate() } catch {
            NSLog("the system was not told what plays: %@", String(describing: error))
        }
        // The account may have been signed out meanwhile.
        if told[provider]?.contains(name) != true { delete(name) }
    }

    /// Who made it and its cover. The core has them at hand when its page was open, and the service is asked
    /// otherwise, as after a start that brings back what played last.
    private func face(of offer: Offer, with track: Track) async -> (artist: String?, cover: String?) {
        guard let core else { return (nil, nil) }
        let (id, provider) = (offer.origin.id, offer.provider)
        switch offer.origin.kind {
        case .album:
            var album = core.keptAlbum(provider: provider, id: id)?.detail.album
            if album == nil { album = try? await core.album(provider: provider, id: id).album }
            return (album?.artists ?? track.artists, album?.cover)
        case .playlist:
            // It arranges every song on the way, which a long playlist takes a while for.
            let kept = await Task.detached {
                core.keptPlaylist(provider: provider, id: id, wanted: Arrangement(sorting: nil, sieve: .open, seed: 0))
            }.value
            if let kept { return (nil, kept.playlist.cover) }
            return (nil, try? await core.playlist(provider: provider, id: id).playlist.cover)
        case .artist:
            if let kept = core.keptArtist(provider: provider, id: id) { return (nil, kept.detail.cover) }
            return (nil, try? await core.artist(provider: provider, id: id).cover)
        case .station, .library, .search, .home, .radio: return (nil, nil)
        }
    }

    private static func fitting(_ size: CGSize) -> CGSize {
        let part = min(1, side / max(size.width, size.height, 1))
        return CGSize(width: size.width * part, height: size.height * part)
    }

    /// Has the system forget everything of an account.
    func forget(_ provider: String) {
        if last?.provider == provider { telling?.cancel() }
        for name in told[provider] ?? [] { delete(name) }
        told[provider] = nil
    }

    /// Has the system forget everything of every account.
    func forgetAll() {
        for provider in told.keys { forget(provider) }
    }

    /// Has the system forget a playlist that was deleted.
    func forget(_ playlist: Playlist) {
        let origin = Origin(kind: .playlist, id: playlist.id, name: playlist.name)
        guard let name = Offer(origin, of: playlist.provider, catalog: false)?.identifier,
            told[playlist.provider]?.contains(name) == true
        else { return }
        delete(name)
        told[playlist.provider]?.removeAll { $0 == name }
    }

    private func delete(_ name: String) {
        INInteraction.delete(with: name) { error in
            if let error { NSLog("the system kept a suggestion: %@", String(describing: error)) }
        }
    }
}

extension AppModel {
    /// Tells the system of a collection that plays because the listener started it. What another member of
    /// a Session plays is not theirs.
    func suggest(_ playback: Playback) {
        guard playback.status == .playing, playback.away == nil, let track = playback.track, listening.current?.hosting != false else { return }
        let catalog = accounts.first { $0.slug == track.provider }?.catalog == true
        let offer = playback.origin.flatMap { Offer($0, of: track.provider, catalog: catalog) }
        suggestions.played(offer, with: track, cover: offer.flatMap { player.cover(of: $0.origin) })
    }

    /// Plays what the listener picked among the system's suggestions, on the account it belongs to, and
    /// returns once it sounds. When it does not, the app says why, so the answer asks for it to be opened.
    @discardableResult
    func play(_ intent: INPlayMediaIntent) async -> INPlayMediaIntentResponseCode {
        guard let offer = Offer(intent) else { return .failureUnknownMediaType }
        guard accounts.contains(where: { $0.slug == offer.provider }) else {
            if let account = kept.first(where: { $0.slug == offer.provider }) {
                let service = services.first { $0.kind == account.kind }?.name ?? Words.theService
                offerSignIn(Words.toastSignInToPlay(name: service), slug: offer.provider)
            } else {
                suggestions.forget(offer.provider)
                toast = Words.toastTrackUnplayable(name: offer.origin.name)
            }
            return .failureRequiringAppLaunch
        }
        if offer.provider != active?.slug { activeSlug = offer.provider }
        suggestions.picked(offer)
        guard await player.start(offer.origin, of: offer.provider) else {
            suggestions.picked(nil)
            return .failureRequiringAppLaunch
        }
        Task { await suggestions.tell(intent, of: offer) }
        return .success
    }
}

/// Plays a suggestion for the system, which starts the app behind the lock screen for that.
private final class SuggestionHandler: NSObject, INPlayMediaIntentHandling {
    /// How long the system is kept waiting. It gives up on an app after ten seconds, and the start of the
    /// app may count into them.
    private static let patience: Duration = .seconds(6)

    func handle(intent: INPlayMediaIntent, completion: @escaping (INPlayMediaIntentResponse) -> Void) {
        Task { @MainActor in
            var waiting = true
            @MainActor func answer(_ code: INPlayMediaIntentResponseCode) {
                if waiting { completion(INPlayMediaIntentResponse(code: code, userActivity: nil)) }
                waiting = false
            }
            guard let app = AppDelegate.app else { return answer(.failureRequiringAppLaunch) }
            // The system stops an app that is silent and out of sight, and the songs may still be on their way.
            var time = UIBackgroundTaskIdentifier.invalid
            @MainActor func end() {
                guard time != .invalid else { return }
                UIApplication.shared.endBackgroundTask(time)
                time = .invalid
            }
            time = UIApplication.shared.beginBackgroundTask(withName: "suggestion") { MainActor.assumeIsolated { end() } }
            Task {
                try? await Task.sleep(for: Self.patience)
                answer(.inProgress)
            }
            answer(await app.play(intent))
            end()
        }
    }
}

/// Takes from the system what SwiftUI has no word for.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Set before the system asks for anything, also when it starts the app without a window.
    @MainActor static weak var app: AppModel?

    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is INPlayMediaIntent ? SuggestionHandler() : nil
    }
}
