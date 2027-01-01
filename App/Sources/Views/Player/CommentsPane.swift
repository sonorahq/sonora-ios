import SwiftUI

/// The comments on the playing song in the middle of the player: the list, the
/// comment that is passing over its foot, and the field for a new one, which rides on the keyboard. It goes on to
/// the next song with the player, unless something is written for the one before.
struct CommentsPane: View {
    let props: StageProps

    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    /// The song whose comments show.
    @State private var track: Track?
    /// How far the keyboard reaches over the foot of the pane.
    @State private var covered: CGFloat = 0

    /// Between the field and the controls or the keyboard under it.
    private static let gap: (rest: CGFloat, typing: CGFloat) = (14, 10)

    private struct Next: Equatable {
        let song: String?
        let held: Bool
    }

    var body: some View {
        let shown = shell.present && shell.mode == .comments
        let talk = track.flatMap { app.discussions.of($0, core: app.core) }
        // Whoever writes stays with the song they write about, and goes on once they are done.
        let held = shell.writing || talk?.drafted == true
        let foot = props.waves(player.track, app) ? props.layout.pane.maxY - props.layout.wave.minY : 0
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if let talk {
                    CommentReel(talk: talk, passes: shown).id(talk.track.key).transition(.opacity)
                } else if track != nil {
                    Notice(icon: "message-circle", title: Words.commentsUnsupported)
                        .padding(.top, 40)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            if let talk, talk.writable || talk.sheet.closed {
                VStack(alignment: .leading, spacing: 8) {
                    if held, player.track != nil, !Track.same(player.track, talk.track) { bygone(talk.track) }
                    Composer(talk: talk, active: shown) { shell.write($0) }
                }
                .id(talk.track.key)
                .padding(.horizontal, PlayerLayout.coverMargin)
                .padding(.top, 4)
            }
        }
        .padding(.bottom, max(foot + Self.gap.rest, covered + Self.gap.typing))
        .environment(\.commentPalette, player.sleeve)
        .animation(.easeOut(duration: 0.25), value: track?.key)
        .animation(.smooth(duration: 0.3), value: foot)
        .background { KeyboardSight { covered = $0 } }
        .onChange(of: shown, initial: true) { _, shown in if shown { take() } }
        .onChange(of: Next(song: player.track?.key, held: held)) { _, next in
            if shown, !next.held { take() }
            // A closed player does not open again on comments that the song in it cannot have.
            if !shell.present, shell.mode == .comments, let song = player.track, !app.features(of: song).comments {
                shell.show(.cover, silent: true)
            }
        }
    }

    private func take() {
        guard let song = player.track, !Track.same(song, track) else { return }
        track = song
    }

    /// Says that the field is still for a song that is over, with the way on to the playing one. What is written
    /// stays with its song.
    private func bygone(_ track: Track) -> some View {
        HStack(spacing: 8) {
            Text(Words.commentsOn(name: track.name)).type(.footnote).foregroundStyle(Theme.muted).fadesOut(Words.commentsOn(name: track.name))
            Spacer(minLength: 0)
            Button {
                Haptic.tap()
                shell.dropKeyboard()
                take()
            } label: {
                Icon("x", size: 14).foregroundStyle(Theme.muted).contentShape(Rectangle().inset(by: -15))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(Words.commentsPlaying)
        }
        .padding(.horizontal, 16)
    }
}

/// The list with its soft ends and the comment that is up over its foot.
private struct CommentReel: View {
    let talk: Discussion
    /// Whether comments come up while the song passes them, which they do only on screen.
    let passes: Bool

    @Environment(Player.self) private var player
    @State private var scrolled = false
    /// Whether a comment is up, which has the list end above it.
    @State private var passing = false

    /// The room under the last comment, which leaves it readable while another one is up.
    private static let foot = PassingFace.height + 12

    var body: some View {
        CommentScroll(talk: talk)
            .contentMargins(.horizontal, PlayerLayout.margin - Theme.gutter, for: .scrollContent)
            .contentMargins(.bottom, Self.foot, for: .scrollContent)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 4 } action: { _, now in
                withAnimation(.easeOut(duration: 0.15)) { scrolled = now }
            }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(scrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 28)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                    Color.clear.frame(height: passes && passing ? PassingFace.height : 0)
                }
                .animation(.smooth(duration: 0.28), value: passing)
            }
            .overlay(alignment: .bottom) {
                if passes {
                    PassingComment(talk: talk, stands: { passing = $0 }) { talk.sought = $0.parent ?? $0.id }
                        .padding(.horizontal, PlayerLayout.coverMargin)
                        .padding(.bottom, 4)
                }
            }
    }
}

/// The waveform of the playing song in the place of the seek bar, while the player shows comments. The times stay
/// the seek bar's own.
struct PlayerWave: View {
    let props: StageProps

    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    /// The song it draws. It stays with the last one while nobody sees it.
    @State private var track: Track?

    var body: some View {
        let shown = shell.present && shell.mode == .comments
        let place = props.layout.wave
        ZStack {
            Color.clear
            if let track, props.waves(track, app) {
                SongWave(
                    track: track, width: place.width, height: place.height, accent: player.sleeve.accent, taps: false,
                    core: app.core, absent: { props.waveless = track.key }
                )
                .id(track.key)
                .transition(.opacity)
            }
        }
        // It grows under the finger as far as the times under it move apart.
        .scaleEffect(player.scrubbed == nil ? 1 : (place.width + 16) / place.width, anchor: .bottom)
        .animation(.spring(duration: 0.38, bounce: 0.12).calm, value: player.scrubbed == nil)
        .animation(.easeOut(duration: 0.25), value: track?.key)
        .drowses()
        .environment(\.unseen, !shown)
        .onChange(of: shown && props.waves(track, app), initial: true) { _, draws in props.wave(draws) }
        .onChange(of: Sight(song: player.track?.key, shown: shown), initial: true) { _, sight in
            if sight.shown { track = player.track }
        }
    }

    private struct Sight: Equatable {
        let song: String?
        let shown: Bool
    }
}

extension StageProps {
    /// Whether a waveform stands in for the seek bar while comments show. It does until its service turns out to
    /// have none for this one song.
    func waves(_ track: Track?, _ app: AppModel) -> Bool {
        guard let track else { return false }
        return waveless != track.key && app.features(of: track).waveform
    }
}

extension PlayerLayout {
    /// Where the waveform stands in for the seek bar, just over the times.
    var wave: CGRect { CGRect(x: Self.margin, y: bar - 34, width: size.width - Self.margin * 2, height: 40) }
}
