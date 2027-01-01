import Foundation
import Observation

/// Everything the app shows about one song beside its comments: what it is, who made it, what its uploader
/// wrote, what goes with it and what the listener has to do with it. The core keeps what was read, so a song
/// that is opened again has it from the first frame.
@MainActor
@Observable
final class SongModel {
    /// What is asked for by itself, in the order it stands on a page.
    enum Part: Int, CaseIterable { case notes, detail, people, similar, listening }

    let provider: String
    let id: String
    private let core: Sonora?

    private(set) var track: Track?
    private(set) var features: SongFeatures
    private(set) var detail: SongDetail?
    private(set) var people: SongPeople?
    private(set) var notes: SongNotes?
    private(set) var similar: [Track]?
    private(set) var listening: SongListening?
    /// Whether the listener reposted it, or nil while nobody knows.
    private(set) var reposted: Bool?
    /// The parts that have answered or never will. A page shows a part once all before it are in here, so it
    /// only ever grows at its end.
    private(set) var settled: Set<Part> = []
    /// Why the song itself did not come, which matters only while nothing is known of it.
    private(set) var failure: Discussion.Failure?
    private var reposting = false

    init(provider: String, id: String, core: Sonora?) {
        (self.provider, self.id, self.core) = (provider, id, core)
        let kept = core?.keptSong(provider: provider, trackId: id)
        track = kept?.track
        detail = kept?.detail
        people = kept?.people
        notes = kept?.notes
        similar = kept?.similar
        features = core?.songFeatures(provider: provider, trackId: id) ?? SongModel.none
        reposted = core?.isReposted(provider: provider, trackId: id)
        if detail != nil { settled.insert(.detail) }
        if people != nil { settled.insert(.people) }
        if notes != nil { settled.insert(.notes) }
        if similar != nil { settled.insert(.similar) }
    }

    /// What a song of an account that is not there offers.
    static let none = SongFeatures(
        comments: false, commentLikes: false, commentWriting: false, reposts: false, waveform: false, similar: false,
        plays: false, titleOpensSong: false)

    /// Whether a part and all before it have answered.
    func stands(_ part: Part) -> Bool { Part.allCases.allSatisfy { $0.rawValue > part.rawValue || settled.contains($0) } }

    /// Reads what is missing, all of it at once. Every part waits for `ready` before it shows, for a page that
    /// is still on its way. The notes are read again behind the ones that were kept, since their counts move.
    func read(ready: @escaping @MainActor () async -> Void) async {
        guard let core else { return }
        failure = nil
        async let detail: Void = readHead(core, ready)
        async let notes: Void = readNotes(core, ready)
        async let people: Void = readPeople(core, ready)
        async let similar: Void = readSimilar(core, ready)
        async let listening: Void = readListening(core, ready)
        _ = await (detail, notes, people, similar, listening)
    }

    /// Whether it is reposted comes after the song, since an account that was still on its way offered nothing.
    private func readHead(_ core: Sonora, _ ready: @MainActor () async -> Void) async {
        await readDetail(core, ready)
        guard features.reposts, reposted == nil else { return }
        reposted = try? await core.readReposted(provider: provider, trackId: id)
    }

    private func readDetail(_ core: Sonora, _ ready: @MainActor () async -> Void) async {
        guard detail == nil else { return }
        do {
            let found = try await core.song(provider: provider, trackId: id)
            await ready()
            detail = found
            track = found.track
            features = core.songFeatures(provider: provider, trackId: id)
        } catch {
            await ready()
            failure = Discussion.Failure(reason: error.reason)
        }
        settle(.detail)
    }

    private func readNotes(_ core: Sonora, _ ready: @MainActor () async -> Void) async {
        let found = try? await core.songNotes(provider: provider, trackId: id)
        await ready()
        if let found, found != notes { notes = found }
        settle(.notes)
    }

    private func readPeople(_ core: Sonora, _ ready: @MainActor () async -> Void) async {
        guard people == nil else { return }
        let found = try? await core.songPeople(provider: provider, trackId: id)
        await ready()
        people = found
        settle(.people)
    }

    private func readSimilar(_ core: Sonora, _ ready: @MainActor () async -> Void) async {
        guard similar == nil else { return }
        let found = try? await core.similarSongs(provider: provider, trackId: id)
        await ready()
        similar = found
        settle(.similar)
    }

    private func readListening(_ core: Sonora, _ ready: @MainActor () async -> Void) async {
        let found = try? await core.songListening(provider: provider, trackId: id)
        await ready()
        if let found, found != listening { listening = found }
        settle(.listening)
    }

    private func settle(_ part: Part) { settled.insert(part) }

    /// Reposts the song to the listener's followers or takes the repost back. It shows at once, and `say` gets
    /// what came of it.
    func toggleRepost(say: @escaping @MainActor (String) -> Void) {
        guard let core, let before = reposted, !reposting else { return }
        reposting = true
        reposted = !before
        Task {
            do {
                try await core.setReposted(provider: provider, trackId: id, reposted: !before)
                say(before ? Words.toastRepostRemoved : Words.toastReposted)
            } catch {
                reposted = before
                say(Words.toastRepostFailed)
            }
            reposting = false
        }
    }
}
