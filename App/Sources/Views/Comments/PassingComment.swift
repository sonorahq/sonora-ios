import SwiftUI

/// The comment the playing song passes at the moment, or the one nearest to a finger on the seek bar, for a place
/// whose room never changes. It is empty while nothing or another song plays, and between two comments.
struct PassingComment: View {
    let talk: Discussion
    /// Told whether a comment is up, for a list under it that makes room.
    var stands: (Bool) -> Void = { _ in }
    /// What a tap on it does.
    var open: (SongComment) -> Void

    @Environment(Player.self) private var player

    var body: some View {
        let own = Track.same(player.track, talk.track)
        TimelineView(.animation(minimumInterval: 0.25, paused: !own || !player.isPlaying)) { timeline in
            let up = own ? up(at: timeline.date) : nil
            ZStack(alignment: .bottomLeading) {
                Color.clear
                if let up {
                    Button { open(up) } label: { PassingFace(comment: up, ground: nil) }
                        .buttonStyle(PressStyle(scale: 0.98))
                        .id(up.id)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .animation(.smooth(duration: 0.28), value: up?.id)
            .onChange(of: up != nil, initial: true) { _, on in stands(on) }
        }
        .frame(height: PassingFace.height)
        .task(id: talk.track.key) { await talk.needTimed() }
    }

    private func up(at date: Date) -> SongComment? {
        if let finger = player.scrubbed { return talk.nearest(to: finger)?.comment }
        return player.isPlaying ? talk.passing(at: player.position(at: date)) : nil
    }
}

/// A comment on one line, as it comes up while its moment plays.
struct PassingFace: View {
    let comment: SongComment
    /// The colour of what it stands on, or nil for glass.
    var ground: Color? = Theme.slab

    static let height: CGFloat = 36
    /// The face, and the space around it.
    static let face: CGFloat = 24
    static let inset = (height - face) / 2

    var body: some View {
        HStack(spacing: 8) {
            Face(person: comment.author, size: Self.face)
            Text(
                "\(Text(comment.author.name).font(.custom("Inter-Medium", size: 13, relativeTo: .footnote)).foregroundStyle(Theme.title))  \(comment.body.replacing("\n", with: " "))"
            )
            .type(.footnote)
            .foregroundStyle(Theme.muted)
            .fadesOut(comment.author.name + comment.body)
        }
        .padding(.leading, Self.inset)
        .padding(.trailing, 14)
        .frame(height: Self.height)
        .modifier(Stand(ground: ground))
        .contentShape(Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .combine)
    }

    private struct Stand: ViewModifier {
        let ground: Color?

        func body(content: Content) -> some View {
            if let ground { content.background(ground, in: Capsule()) } else { content.ground(in: Capsule(), fill: Theme.row) }
        }
    }
}
