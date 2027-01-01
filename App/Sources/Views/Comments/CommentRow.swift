import SwiftUI

/// One comment or reply: the face and the name of whoever wrote it with the moment of the song, what it says,
/// and under that its age, its likes and the way to answer it. A tap on the moment plays the song from there.
struct CommentRow: View {
    enum Look {
        case comment
        /// Under the comment it answers, with a smaller face.
        case reply
    }

    let comment: SongComment
    let talk: Discussion
    var look = Look.comment
    /// How many lines of it show until the listener asks for the rest.
    var lines = 4
    /// Answers it. Nil where nobody can write.
    var reply: (() -> Void)?
    /// Asks whether to delete it, on a comment of the listener's own.
    var delete: (() -> Void)?

    /// The face, the space after it and the space between two comments. Replies stand in by the first two.
    static let face: CGFloat = 32
    static let gap: CGFloat = 12
    static let spacing: CGFloat = 20
    static let indent = face + gap

    private static let smallFace: CGFloat = 24
    private static let heart: CGFloat = 44

    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    @Environment(\.commentPalette) private var palette

    var body: some View {
        content.modifier(LiftedMenu(inset: 10) {
            Button { UIPasteboard.general.string = comment.body } label: { Label(Words.commonCopy, icon: "copy") }
            if comment.mine, let delete {
                Button(role: .destructive, action: delete) { Label(Words.commonDelete, icon: "trash-2") }.tint(.red)
            }
        } face: {
            content
        })
    }

    private var content: some View {
        HStack(alignment: .top, spacing: look == .reply ? 10 : Self.gap) {
            author { Face(person: comment.author, size: look == .reply ? Self.smallFace : Self.face) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                heading
                FoldedText(Text(comment.body), lines: lines, style: .subhead).foregroundStyle(Theme.body)
                foot
            }
            Spacer(minLength: 0)
            if talk.features.commentLikes { like }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let at = comment.atMs else { return comment.author.name }
        return "\(comment.author.name), \(Words.commentAt(time: clock(TimeInterval(at) / 1000)))"
    }

    private var heading: some View {
        HStack(spacing: 6) {
            author { Text(comment.author.name).type(.footnoteMedium).foregroundStyle(Theme.title).fadesOut(comment.author.name) }
            if comment.byArtist {
                Text(Words.kindArtist)
                    .type(.caption2)
                    .foregroundStyle(Theme.ink.opacity(0.7))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.ink.opacity(0.11), in: .smooth(5))
                    .fixedSize()
            }
            if let at = comment.atMs {
                let place = TimeInterval(at) / 1000
                Button {
                    Haptic.tap()
                    player.play(talk.track, from: place)
                } label: {
                    Text(clock(place))
                        .type(.footnoteMedium)
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .contentShape(Rectangle().inset(by: -13))
                }
                .buttonStyle(PressStyle(scale: 0.94))
                .fixedSize()
                .accessibilityLabel(Words.commentsPlayFrom(time: clock(place)))
            }
        }
    }

    /// Makes `label` the way to whoever wrote the comment, where they have a page.
    @ViewBuilder private func author(@ViewBuilder _ label: () -> some View) -> some View {
        if let route = comment.author.route(on: talk.track.provider) {
            Button { shell.go(route) } label: { label().contentShape(Rectangle().inset(by: -6)) }
                .buttonStyle(PressStyle(scale: 0.97))
        } else {
            label()
        }
    }

    private var foot: some View {
        let likes = talk.likes(of: comment)
        return HStack(spacing: 14) {
            if let posted = comment.posted { Text(age(of: posted)) }
            if likes > 0 {
                Text(Words.commentsLikes(likes)).contentTransition(.numericText())
            }
            if let reply {
                Button(action: reply) {
                    Text(Words.commentsReply).type(.footnoteMedium).contentShape(Rectangle().inset(by: -13))
                }
                .buttonStyle(PressStyle(scale: 0.96))
            }
        }
        .type(.footnote)
        .monospacedDigit()
        .foregroundStyle(Theme.muted)
        .lineLimit(1)
        .padding(.top, 3)
        .animation(.easeOut(duration: 0.2), value: likes)
    }

    /// The heart, whose drawing ends at the margin while its room for a finger reaches over it.
    private var like: some View {
        let liked = talk.isLiked(comment)
        let size: CGFloat = look == .reply ? 15 : 17
        return HeartButton(on: liked, size: size, ink: liked ? (palette ?? player.palette).accent : Theme.muted) {
            Haptic.tap()
            talk.toggleLike(comment)
        }
        .frame(width: Self.heart, height: Self.heart)
        .accessibilityLabel(liked ? Words.commentsUnlike : Words.commentsLike)
        .padding(.trailing, (size - Self.heart) / 2)
        .padding(.leading, -8)
        .padding(.bottom, -4)
    }
}

private struct CommentPaletteKey: EnvironmentKey {
    static let defaultValue: Palette? = nil
}

extension EnvironmentValues {
    /// The colours of the comments where they are others than the app wears, as in the full player.
    var commentPalette: Palette? {
        get { self[CommentPaletteKey.self] }
        set { self[CommentPaletteKey.self] = newValue }
    }
}

extension Person {
    /// The page that opens for them, where the service keeps one.
    func route(on provider: String) -> Route? {
        profileId.map { .profile(provider: provider, id: $0, name: name, cover: avatar) }
    }
}

/// The round picture of a listener.
struct Face: View {
    let person: Person
    let size: CGFloat

    var body: some View {
        Cover(address: person.avatar, icon: "user-round", round: true).frame(width: size, height: size)
    }
}
