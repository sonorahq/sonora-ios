import SwiftUI

/// All comments on a song that is not playing, on a page of their own, with the field over the bar of the app.
struct CommentsPage: View {
    let name: String

    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(\.card) private var card
    @State private var song: SongModel
    @State private var covered: CGFloat = 0
    @State private var attempt = 0

    /// Between the field and what is under it, the bar of the app or the keyboard.
    private static let gap: CGFloat = 12

    init(provider: String, id: String, name: String, core: Sonora?) {
        self.name = name
        _song = State(initialValue: SongModel(provider: provider, id: id, core: core))
    }

    var body: some View {
        let talk = song.track.flatMap { app.discussions.of($0, core: app.core) }
        ScrollViewReader { reader in
            SubPage(title: Words.commentsTitle, under: name.isEmpty ? song.track?.name ?? "" : name) {
                if let talk {
                    CommentList(talk: talk).padding(.bottom, 60)
                } else if let failure = song.failure {
                    Notice(
                        icon: failure.reason == CoreError.unreachable ? "wifi-off" : "circle-alert",
                        title: failure.reason ?? Words.commentsFailed, action: (Words.troubleRetry, { attempt += 1 })
                    )
                    .padding(.top, 40)
                } else {
                    Ghosts { GhostComments(count: 7) }
                }
            }
            .modifier(SeeksComment(talk: talk, reader: reader))
        }
        .overlay {
            GeometryReader { box in
                if let talk, talk.writable || talk.sheet.closed {
                    foot(talk, over: max(bar(in: box), covered)).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .background { KeyboardSight { covered = $0 } }
        .task(id: attempt) { if song.track == nil { await song.read { await card?.rests() } } }
        .onChange(of: talk?.failure == nil && song.failure == nil, initial: true) { _, fine in card?.keeps = fine }
    }

    /// How far the bar of the app reaches up from the end of the safe area, folded or not.
    private func bar(in box: GeometryProxy) -> CGFloat {
        let insets = box.safeAreaInsets
        let size = CGSize(width: box.size.width, height: box.size.height + insets.top + insets.bottom)
        let bar = BarGeometry(size: size, fold: shell.folded ? 1 : 0, song: player.track == nil ? 0 : 1, look: shell.look)
        return size.height - bar.main.minY - insets.bottom
    }

    /// The field over the end of the list, which sinks into the ground under it.
    private func foot(_ talk: Discussion, over room: CGFloat) -> some View {
        Composer(talk: talk)
            .padding(.horizontal, 16)
            .padding(.bottom, room + Self.gap)
            .animation(.smooth(duration: 0.3), value: shell.folded)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .top, endPoint: .bottom)
                        .frame(height: 40)
                    Theme.background
                }
                .padding(.top, -20)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
    }
}

extension Track {
    /// The page of the comments on the song.
    var commentsRoute: Route { .comments(provider: provider, id: id, name: name) }
}

extension AppModel {
    /// Shows the comments on a song: in the player for the one that plays, and on their own page for any other.
    func showComments(on track: Track) {
        Haptic.tap()
        guard Track.same(player.track, track) else { return shell.go(track.commentsRoute) }
        if shell.mode != .comments { shell.show(.comments, silent: true) }
        if !shell.covering { shell.settle(open: true) }
    }
}
