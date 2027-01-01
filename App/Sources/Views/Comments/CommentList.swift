import SwiftUI

/// The comments on a song with their replies, in a lazy stack for any list that scrolls. It asks for the first
/// ones by itself and for more as its end comes near, and says so where there are none.
struct CommentList: View {
    let talk: Discussion

    @State private var deleting: SongComment?

    /// How many comments from the end the next ones are asked for.
    private static let ahead = 12

    var body: some View {
        let threads = talk.sheet.threads
        LazyVStack(alignment: .leading, spacing: 0) {
            if let failure = talk.failure, !talk.ready {
                Notice(
                    icon: failure.reason == CoreError.unreachable ? "wifi-off" : "circle-alert",
                    title: failure.reason ?? Words.commentsFailed,
                    action: (Words.troubleRetry, { Task { await talk.need() } })
                )
                .padding(.top, 40)
            } else if !talk.ready {
                Ghosts { GhostComments(count: 7) }
            } else if threads.isEmpty {
                Notice(
                    icon: "message-circle",
                    title: talk.sheet.closed
                        ? Words.commentsClosed : Words.commentsEmpty
                )
                .padding(.top, 40)
            } else {
                ForEach(Array(threads.enumerated()), id: \.element.comment.id) { index, thread in
                    ThreadRows(thread: thread, talk: talk) { deleting = $0 }
                        .padding(.vertical, CommentRow.spacing / 2)
                        .padding(.horizontal, Theme.gutter)
                        .onAppear { if index >= threads.count - Self.ahead { Task { await talk.more() } } }
                }
                if talk.sheet.more { Waiting().task(id: threads.count) { await talk.more() } }
            }
        }
        .animation(.easeOut(duration: 0.25), value: talk.ready)
        .task(id: talk.track.key) { await talk.need() }
        .modifier(DeleteComment(comment: $deleting, talk: talk))
        .modifier(TellsTrouble(talk: talk))
    }
}

/// The same in a scroll view of its own, under whatever scrolls with it. It goes to a comment the discussion
/// is asked to show, and drops the keyboard under a finger that pulls the list down.
struct CommentScroll: View {
    let talk: Discussion

    var body: some View {
        ScrollViewReader { reader in
            ScrollView { CommentList(talk: talk) }
                .scrollDismissesKeyboard(.interactively)
                .modifier(SeeksComment(talk: talk, reader: reader))
        }
    }
}

/// Goes to a comment the discussion is asked to show, once, and reads as far as it takes to have it.
struct SeeksComment: ViewModifier {
    let talk: Discussion?
    let reader: ScrollViewProxy

    func body(content: Content) -> some View {
        content.task(id: talk?.sought) {
            guard let talk, let sought = talk.sought else { return }
            let row = await talk.find(sought)
            // A list that only just opened, or only just got the row, cannot go to it yet.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            if let row { withAnimation(.smooth(duration: 0.4)) { reader.scrollTo(row, anchor: .center) } }
            talk.sought = nil
        }
    }
}

/// A comment with its replies folded under it, one level deep.
private struct ThreadRows: View {
    let thread: CommentThread
    let talk: Discussion
    let delete: (SongComment) -> Void

    var body: some View {
        let open = talk.shows(repliesOf: thread.comment)
        VStack(alignment: .leading, spacing: 0) {
            row(thread.comment, .comment)
            if thread.replyCount > 0 {
                fold(open).padding(.leading, CommentRow.indent)
                if open {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(thread.replies, id: \.id) { row($0, .reply) }
                        if thread.moreReplies { more }
                    }
                    .padding(.leading, CommentRow.indent)
                    .padding(.top, 12)
                    .transition(.opacity)
                }
            }
        }
    }

    private func row(_ comment: SongComment, _ look: CommentRow.Look) -> some View {
        CommentRow(
            comment: comment, talk: talk, look: look, reply: talk.writable ? { talk.answer(comment) } : nil,
            delete: { delete(comment) })
    }

    private func fold(_ open: Bool) -> some View {
        let loading = talk.unfolding.contains(thread.comment.id) && !open
        let count = Words.commentsReplies(thread.replyCount)
        return Button {
            Haptic.tick()
            withAnimation(.smooth(duration: 0.3)) { talk.fold(thread) }
        } label: {
            HStack(spacing: 4) {
                Text(open ? Words.commentsRepliesHide : loading ? Words.commentsLoadingReplies : count).type(.footnoteMedium)
                Icon("chevron-down", size: 14).rotationEffect(.degrees(open ? 180 : 0)).opacity(loading ? 0 : 1)
            }
            .foregroundStyle(Theme.muted)
            .padding(.top, 8)
            .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(PressStyle(scale: 0.98))
    }

    private var more: some View {
        let loading = talk.unfolding.contains(thread.comment.id)
        return Button { talk.moreReplies(to: thread) } label: {
            Text(loading ? Words.commentsLoadingReplies : Words.commentsRepliesMore)
                .type(.footnoteMedium)
                .foregroundStyle(Theme.muted)
                .contentShape(Rectangle().inset(by: -12))
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .disabled(loading)
    }
}

/// Says what went wrong with the comments where no field is there to say it.
struct TellsTrouble: ViewModifier {
    let talk: Discussion

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.onChange(of: talk.trouble) { _, trouble in
            guard let trouble, !talk.composing else { return }
            app.toast = trouble
            talk.trouble = nil
        }
    }
}

/// Asks once before a comment of the listener's own goes.
struct DeleteComment: ViewModifier {
    @Binding var comment: SongComment?
    let talk: Discussion

    func body(content: Content) -> some View {
        content.alert(
            Words.confirmDeleteCommentTitle, isPresented: Binding(get: { comment != nil }, set: { if !$0 { comment = nil } }),
            presenting: comment
        ) { gone in
            Button(Words.commonDelete, role: .destructive) { talk.delete(gone) }
            Button(Words.commonCancel, role: .cancel) {}
        } message: { _ in
            Text(Words.confirmDeleteComment)
        }
    }
}
