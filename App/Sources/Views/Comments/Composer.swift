import SwiftUI

/// The field for a comment on a song, with the moment it goes to. The moment is the one that plays as the
/// field takes the keyboard, since typing on a phone takes longer than a drop lasts, and a tap on it moves it
/// to now. An answer has the moment of the comment it answers. What is written stays with the song.
struct Composer: View {
    let talk: Discussion
    /// Off while its place is out of sight, where it takes no keyboard and says nothing.
    var active = true
    /// Told when the field takes the keyboard and when it gives it back.
    var typing: (Bool) -> Void = { _ in }

    @Environment(Player.self) private var player
    @Environment(\.commentPalette) private var palette
    @FocusState private var focused: Bool

    private static let height: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let trouble = talk.trouble {
                Text(trouble).type(.footnote).foregroundStyle(.red).padding(.horizontal, 16).transition(.opacity)
            }
            if talk.sheet.closed {
                if !talk.sheet.threads.isEmpty {
                    Text(Words.commentsClosed)
                        .type(.footnote)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: Self.height)
                }
            } else {
                if let answered = talk.draft.answers { answering(answered).transition(.opacity) }
                field
            }
        }
        .onChange(of: active, initial: true) { _, active in
            talk.composing = active
            if !active { focused = false }
        }
        .onDisappear {
            talk.composing = false
            typing(false)
        }
        .animation(.smooth(duration: 0.25), value: talk.draft.answers?.id)
        .animation(.smooth(duration: 0.25), value: talk.trouble)
        .onChange(of: focused) { _, on in
            typing(on)
            if on {
                talk.trouble = nil
                if talk.draft.moment == nil { talk.draft.moment = now }
            } else if !talk.drafted {
                talk.draft = Discussion.Draft()
            }
        }
        .onChange(of: active && talk.asksForKeyboard, initial: true) { _, asks in
            guard asks else { return }
            talk.asksForKeyboard = false
            // A field that is not on screen yet takes no keyboard.
            Task { focused = true }
        }
    }

    /// Where the song is, or its start while another one plays.
    private var now: TimeInterval { Track.same(player.track, talk.track) ? player.position(at: .now).rounded(.down) : 0 }

    private func answering(_ comment: SongComment) -> some View {
        HStack(spacing: 8) {
            Text(Words.commentsReplying(name: comment.author.name)).type(.footnote).foregroundStyle(Theme.muted).fadesOut(Words.commentsReplying(name: comment.author.name))
            Spacer(minLength: 0)
            Button { talk.dropAnswer(at: now) } label: {
                Icon("x", size: 14).foregroundStyle(Theme.muted).contentShape(Rectangle().inset(by: -15))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(Words.commentsReplyCancel)
        }
        .padding(.horizontal, 16)
    }

    private var field: some View {
        @Bindable var talk = talk
        let written = talk.drafted
        return HStack(alignment: .bottom, spacing: 6) {
            TextField(
                Words.commentsWriteHint, text: $talk.draft.text,
                prompt: Text(talk.draft.answers == nil ? Words.commentsWriteHint : Words.commentsReplyHint).foregroundStyle(Theme.muted), axis: .vertical
            )
            .type(.callout)
            .foregroundStyle(Theme.title)
            .tint((palette ?? player.palette).accent)
            .lineLimit(1...5)
            .focused($focused)
            .padding(.vertical, (Self.height - 21) / 2)
            .padding(.leading, 16)
            if let moment = talk.draft.moment { chip(moment) }
            if written { send.transition(.scale(scale: 0.6).combined(with: .opacity)) }
        }
        .padding(.trailing, 6)
        .frame(minHeight: Self.height)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .ground(in: .smooth(Self.height / 2), fill: Theme.slab)
        .animation(.spring(duration: 0.3, bounce: 0.2), value: written)
        .animation(.easeOut(duration: 0.2), value: talk.draft.moment == nil)
        .disabled(talk.posting)
        .opacity(talk.posting ? 0.6 : 1)
    }

    private func chip(_ moment: TimeInterval) -> some View {
        Button {
            Haptic.tick()
            talk.draft.moment = now
        } label: {
            Text(clock(moment))
                .type(.footnoteMedium)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(Theme.body)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Theme.ink.opacity(0.1), in: Capsule())
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(PressStyle(scale: 0.94))
        // An answer goes where the comment is, and a song that is over has no now.
        .disabled(talk.draft.answers != nil || player.track != nil && !Track.same(player.track, talk.track))
        .animation(.easeOut(duration: 0.2), value: moment)
        .padding(.bottom, 6)
        .transition(.opacity)
        .accessibilityLabel(Words.commentAt(time: clock(moment)))
        .accessibilityHint(Words.commentAtNow)
    }

    private var send: some View {
        Button {
            Haptic.tap()
            focused = false
            talk.send()
        } label: {
            Icon("send", size: 16)
                .foregroundStyle((palette ?? player.palette).ink)
                .offset(x: -1, y: 1)
                .frame(width: 32, height: 32)
                .background((palette ?? player.palette).accent, in: Circle())
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .padding(.bottom, 6)
        .accessibilityLabel(Words.commentsSend)
    }
}
