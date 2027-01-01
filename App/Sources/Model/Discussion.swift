import Foundation
import Observation

/// The comments on one song, as every list of them shows them. The core reads and keeps them, and this
/// mirrors what it has, with what the listener is writing until that is sent.
@MainActor
@Observable
final class Discussion {
    /// What the listener has written so far and where in the song it goes.
    struct Draft: Equatable {
        var text = ""
        /// The moment of the song it was begun at, in seconds. Nil until the field takes the keyboard.
        var moment: TimeInterval?
        /// The comment it answers, whose moment it takes.
        var answers: SongComment?
        /// The moment it had before it became an answer.
        var own: TimeInterval?

        /// What would be sent, without the blanks around it.
        var body: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Why the comments did not come, in words where there are any worth showing.
    struct Failure: Equatable { let reason: String? }

    let track: Track
    let features: SongFeatures
    private let core: Sonora
    private let comments: SongComments

    private(set) var sheet: CommentSheet
    /// The comments left at a moment of the song, in the song's order.
    private(set) var timed: [TimedComment]
    private(set) var failure: Failure?
    var draft = Draft()
    /// Whether the draft is on its way.
    private(set) var posting = false
    /// What went wrong with the last thing the listener did, until the next one.
    var trouble: String?
    /// Set to have the composer on screen take the keyboard, which clears it again.
    var asksForKeyboard = false
    /// Whether a field for a comment is on screen, which says what went wrong by itself.
    var composing = false
    /// The comment a list on screen is to scroll to, which clears it again.
    var sought: String?

    /// The comments that show their replies, and those whose replies are being read.
    private(set) var unfolded: Set<String> = []
    private(set) var unfolding: Set<String> = []
    /// Likes on their way, which show before the service has answered.
    private var wanted: [String: Bool] = [:]
    private var reading = false
    private var readTimed = false
    /// When the comments were read from their start.
    private var readAt: Date?

    /// How long comments are good for before a list that opens reads them again.
    private static let lasts: TimeInterval = 5 * 60
    /// How many pages are read at the most to find one comment.
    private static let reach = 20

    init?(_ track: Track, core: Sonora) {
        guard let comments = core.songComments(provider: track.provider, trackId: track.id) else { return nil }
        self.track = track
        self.core = core
        self.comments = comments
        features = core.songFeatures(provider: track.provider, trackId: track.id)
        sheet = comments.sheet()
        timed = comments.timed()
        // What the core kept from before is of an age nobody knows.
        readAt = sheet.read ? .distantPast : nil
    }

    /// Whether the comments can be shown, be it only to say that there are none.
    var ready: Bool { sheet.read }
    /// Whether the listener may write here.
    var writable: Bool { features.commentWriting && !sheet.closed }
    /// Whether something is written that a change of song would lose.
    var drafted: Bool { !draft.body.isEmpty }

    private func take() {
        let next = comments.sheet()
        if next != sheet { sheet = next }
        let timed = comments.timed()
        if timed != self.timed { self.timed = timed }
    }

    /// Reads the first comments, or reads them again behind the ones on show when those are some minutes old.
    /// The count and whether comments are closed come with the notes of the song, which are asked for beside
    /// them where nobody has yet.
    func need() async {
        guard !reading else { return }
        async let counted: Void = count()
        if sheet.read { await refresh() } else { await more() }
        await counted
    }

    private func refresh() async {
        guard let readAt, Date.now.timeIntervalSince(readAt) > Self.lasts else { return }
        reading = true
        defer { reading = false }
        guard (try? await comments.reload()) != nil else { return }
        self.readAt = .now
        readTimed = false
        take()
        await needTimed()
    }

    /// Reads on until the comment `id` is in and has the thread it is in show it. Answers the comment a list
    /// is to go to, or nil where the comments end without it.
    func find(_ id: String) async -> String? {
        var pages = 0
        while pages < Self.reach {
            if let thread = sheet.threads.first(where: { $0.comment.id == id || $0.replies.contains { $0.id == id } }) {
                if thread.comment.id != id { unfolded.insert(thread.comment.id) }
                return thread.comment.id
            }
            guard sheet.more || !sheet.read, failure == nil else { return nil }
            // Another list may be reading them already.
            if reading {
                try? await Task.sleep(for: .milliseconds(100))
            } else {
                pages += 1
                await more()
            }
            if Task.isCancelled { return nil }
        }
        return nil
    }

    private func count() async {
        guard sheet.count == nil else { return }
        _ = try? await core.songNotes(provider: track.provider, trackId: track.id)
        take()
    }

    /// Reads the first comments again after they did not come, or the next ones.
    func more() async {
        guard !reading, sheet.more || !sheet.read else { return }
        reading = true
        failure = nil
        let first = !sheet.read
        do { _ = try await comments.more() } catch { if first { failure = Failure(reason: error.reason) } }
        take()
        if first, sheet.read { readAt = .now }
        reading = false
    }

    /// Reads the comments that are pinned along the song, once, for whatever shows them as it plays.
    func needTimed() async {
        guard !readTimed else { return }
        readTimed = true
        do { _ = try await comments.readTimed() } catch { readTimed = false }
        take()
    }

    func shows(repliesOf comment: SongComment) -> Bool { unfolded.contains(comment.id) }

    /// Shows the replies to a comment or folds them again. Where the service lists them apart they are
    /// read first.
    func fold(_ thread: CommentThread) {
        let id = thread.comment.id
        if unfolded.remove(id) != nil { return }
        guard thread.replies.isEmpty, thread.moreReplies else {
            unfolded.insert(id)
            return
        }
        readReplies(of: thread) { self.unfolded.insert(id) }
    }

    /// Reads the next replies to a comment.
    func moreReplies(to thread: CommentThread) { readReplies(of: thread) {} }

    private func readReplies(of thread: CommentThread, then: @escaping () -> Void) {
        let id = thread.comment.id
        guard unfolding.insert(id).inserted else { return }
        Task {
            do {
                _ = try await comments.moreReplies(commentId: id)
                then()
            } catch { trouble = error.reason ?? Words.commentsFailed }
            unfolding.remove(id)
            take()
        }
    }

    /// The comment that is up while the song plays past `place`.
    func passing(at place: TimeInterval) -> SongComment? {
        let now = UInt64(milliseconds: place)
        return timed.last { ($0.shownFromMs ?? .max) <= now }.flatMap { ($0.shownUntilMs ?? 0) > now ? $0.comment : nil }
    }

    /// The comment left nearest to `place`.
    func nearest(to place: TimeInterval) -> TimedComment? {
        let now = UInt64(milliseconds: place)
        func away(_ comment: TimedComment) -> UInt64 { max(comment.atMs, now) - min(comment.atMs, now) }
        return timed.min { away($0) < away($1) }
    }

    /// Has the next thing written answer `comment`, and asks for the keyboard.
    func answer(_ comment: SongComment) {
        // What is on its way still stands in the field.
        guard !posting else { return }
        if draft.answers == nil { draft.own = draft.moment }
        draft.answers = comment
        draft.moment = comment.atMs.map { TimeInterval($0) / 1000 } ?? 0
        asksForKeyboard = true
    }

    /// Goes back from an answer to a comment of its own, at the moment it was begun or else at `now`.
    func dropAnswer(at now: TimeInterval) {
        draft.answers = nil
        draft.moment = draft.own ?? now
    }

    /// Sends the draft, which stays when that fails.
    func send() {
        let draft = draft
        guard writable, !posting, !draft.body.isEmpty else { return }
        posting = true
        trouble = nil
        Task {
            do {
                let written = try await comments.post(
                    body: draft.body, atMs: UInt64(milliseconds: draft.moment ?? 0), replyTo: draft.answers?.id)
                take()
                if let parent = written.parent { unfolded.insert(parent) }
                sought = written.parent ?? written.id
                self.draft = Draft()
            } catch { trouble = error.reason ?? Words.commentsPostFailed }
            posting = false
        }
    }

    func delete(_ comment: SongComment) {
        trouble = nil
        Task {
            do {
                try await comments.delete(commentId: comment.id)
                if draft.answers?.id == comment.id { draft.answers = nil }
            } catch { trouble = error.reason ?? Words.toastCommentDeleteFailed }
            take()
        }
    }

    func isLiked(_ comment: SongComment) -> Bool { wanted[comment.id] ?? comment.liked }

    /// How many like a comment, the listener's own change taken in.
    func likes(of comment: SongComment) -> UInt64 {
        let counted = comment.likes ?? 0
        return isLiked(comment) == comment.liked ? counted : isLiked(comment) ? counted + 1 : max(1, counted) - 1
    }

    /// Likes a comment or takes the like back. It shows at once and goes back when the service refuses.
    func toggleLike(_ comment: SongComment) {
        guard features.commentLikes, wanted[comment.id] == nil else { return }
        let liked = !comment.liked
        wanted[comment.id] = liked
        trouble = nil
        Task {
            do { _ = try await comments.setLiked(commentId: comment.id, liked: liked) } catch {
                trouble = error.reason ?? (liked ? Words.commentLikeFailed : Words.commentUnlikeFailed)
            }
            take()
            wanted[comment.id] = nil
        }
    }
}

/// The comments of the songs opened last, so that a list which opens again has its comments and what was being
/// written from the first frame.
@MainActor
final class Discussions {
    private var held: [String: Discussion] = [:]
    /// The songs in `held`, the one asked for last at the end.
    private var order: [String] = []
    private static let most = 24

    /// The comments on a song, or nil where its service keeps none.
    func of(_ track: Track, core: Sonora?) -> Discussion? {
        guard let core else { return nil }
        let key = track.key
        guard let found = held[key] ?? Discussion(track, core: core) else { return nil }
        held[key] = found
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > Self.most, let old = order.first(where: { held[$0]?.drafted != true }) {
            held[old] = nil
            order.removeAll { $0 == old }
        }
        return found
    }

    /// Lets go of all of them, for another account.
    func clear() { (held, order) = ([:], []) }
}
