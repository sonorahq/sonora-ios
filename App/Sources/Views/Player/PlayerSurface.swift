import SwiftUI

/// The largest text the lines around the cover have room for. The lyrics grow freely.
private let largest = DynamicTypeSize.xLarge

/// Where the song plays from. A tap goes there, and does nothing for a radio, which has no page.
struct PlayerSource: View {
    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player

    var body: some View {
        ZStack {
            if let waiting = app.listening.waiting {
                Text(waiting)
                    .type(.footnoteMedium)
                    .foregroundStyle(.white.opacity(0.88))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else if let track = player.track {
                // Without a name of its own the album stands in, and the tap has to go where the words say.
                let origin = player.playback.origin.flatMap { $0.name.isEmpty ? nil : $0 }
                let place = origin.map { $0.place(for: track) } ?? track.albumRoute.map { .page($0) }
                Button {
                    switch place {
                    case .page(let route): shell.go(route)
                    case .tab(let tab): shell.visit(tab)
                    case nil: break
                    }
                } label: {
                    Text(origin?.title ?? track.album)
                        .type(.footnoteMedium)
                        .foregroundStyle(.white.opacity(0.88))
                        .fadesOut(origin?.title ?? track.album)
                        .contentShape(Rectangle().inset(by: -14))
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .accessibilityLabel(Words.playingFrom(name: origin?.title ?? track.album))
                .allowsHitTesting(place != nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

extension Origin {
    /// What the listener reads as the place a song plays from. A radio is named after the song or the
    /// collection it grew from, and has to read as something else than that.
    var title: String { kind == .radio ? Words.queueFromRadio(name: name) : name }

    /// Somewhere in the app a queue can start.
    enum Place: Equatable {
        case page(Route)
        case tab(TabID)
    }

    /// Where the queue was started. A radio and a station are nowhere to be opened.
    func place(for track: Track) -> Place? {
        switch kind {
        case .album: .page(.album(provider: track.provider, id: id, name: name, cover: track.cover))
        case .playlist: .page(.playlist(provider: track.provider, id: id, name: name, cover: nil))
        case .artist: .page(.artist(provider: track.provider, id: id, name: name, cover: nil))
        case .library: .page(LibraryShelf(rawValue: id).map { .library($0) } ?? .downloads)
        case .search: .tab(.search)
        case .home: isRecents ? .page(.recents) : .tab(.home)
        case .radio, .station: nil
        }
    }
}

extension Track {
    var albumRoute: Route? {
        guard let id = albumId, !id.isEmpty else { return nil }
        return .album(provider: provider, id: id, name: album, cover: cover)
    }

    /// The song's own page.
    var songRoute: Route { .song(provider: provider, id: id, name: name, cover: cover) }
}

/// The song's name and artist, either under the large cover or beside the small one. Both are
/// there all the time, and the stage fades from one to the other while the cover travels. Halfway
/// the words would run under it.
struct PlayerHeading: View {
    let props: StageProps
    let beside: Bool

    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell

    /// From the top of the view to the middle between its two lines.
    private static let middle: CGFloat = 52
    /// What stays free between the text and the first glyph.
    private static let clear: CGFloat = 24

    /// Where it stands on the player.
    static func frame(_ layout: PlayerLayout, beside: Bool) -> CGRect {
        let at = beside ? layout.cornerCover.midY : layout.title + PlayerLayout.lines.large / 2
        return CGRect(x: 0, y: at - middle, width: layout.size.width, height: middle * 2)
    }

    var body: some View {
        let margin = PlayerLayout.margin
        let track = beside ? props.beside : props.under
        let likes = track.map(app.likes) ?? false
        let left = beside ? margin + PlayerLayout.cornerArt + 13 : margin
        let nameScale: CGFloat = beside ? 17 / 22 : 1
        let artistScale: CGFloat = beside ? 15 / 17 : 1
        let lines = beside ? PlayerLayout.lines.corner : PlayerLayout.lines.large
        // The first glyph begins 61 from the edge of the screen, and further in with each one more. Under the large
        // cover there is the heart alone, unless the menu stands beside it there too.
        let aids = (beside || props.layout.paired ? 1 : 0) + (likes ? 1 : 0)
        let taken = aids == 0 ? margin : 61 + PlayerLayout.aid * CGFloat(aids - 1) + Self.clear
        let room = props.layout.size.width - left - taken
        // Only the heading in sight runs, and only once the player rests.
        let runs = beside ? shell.covering && !shell.travelling && shell.mode != .cover : shell.shows(.cover)

        ZStack(alignment: .topLeading) {
            Color.clear
            Group {
                Button {
                    if let track, !track.id.isEmpty { openTitle(of: track) }
                } label: {
                    HStack(spacing: 7) {
                        Text(track?.name ?? "").type(.title2).foregroundStyle(Theme.title)
                            .runsPast(track?.name ?? "", while: runs)
                        if track?.explicit == true { ExplicitBadge(size: 15) }
                    }
                    .contentShape(Rectangle().inset(by: -10).offset(y: -8))
                }
                .frame(width: room / nameScale, alignment: .leading)
                .scaleEffect(nameScale, anchor: .topLeading)
                .offset(x: left, y: Self.middle - lines / 2 - 14 * nameScale)

                ArtistLine(track: track, runs: runs)
                    .frame(width: room / artistScale, alignment: .leading)
                    .scaleEffect(artistScale, anchor: .topLeading)
                    .offset(x: left, y: Self.middle + lines / 2 - 11 * artistScale)
            }
            .buttonStyle(PressStyle(scale: 0.98))
        }
        .dynamicTypeSize(...largest)
    }

    /// Opens the album of a song, or the song itself where it came out on none or where the songs of its
    /// service mostly stand on their own.
    private func openTitle(of track: Track) {
        if let route = track.albumRoute, !app.features(of: track).titleOpensSong { return shell.go(route) }
        shell.go(track.songRoute)
    }
}

/// The button of Sonora Remote and the menu in the corners over the large cover. Without Sonora Remote the menu is
/// beside the heart and both corners stay empty.
struct PlayerCorners: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player

    var body: some View {
        HStack(spacing: 0) {
            if app.own.remote {
                RemoteButton(tint: player.away == nil ? Theme.title : player.sleeve.accent)
                    .frame(width: PlayerLayout.aid, height: PlayerLayout.aid)
                Spacer(minLength: 0)
                if let track = player.track { MenuAid(track: track) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...largest)
    }
}

/// The menu in one line with the name of the song, with the heart in front of it.
struct PlayerAids: View {
    @Environment(Player.self) private var player

    var body: some View {
        ZStack {
            if let track = player.track { MenuAid(track: track) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...largest)
    }
}

/// The heart of the playing song, which goes up and down with its name.
struct PlayerHeart: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player

    var body: some View {
        ZStack {
            if let track = player.track, app.likes(track) {
                HeartButton(on: app.isLiked(track), size: 22) { app.toggleLike(track) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...largest)
    }
}

/// The way to Sonora Remote, which takes the room it is given.
struct RemoteButton: View {
    let tint: Color

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player

    var body: some View {
        Button {
            app.sheet = .ownDevices
        } label: {
            Icon("monitor-speaker", size: 22)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.8))
        .accessibilityLabel(Words.sonoraRemote)
        .accessibilityValue(player.away?.name ?? "")
    }
}

/// What can be done with the playing song.
private struct MenuAid: View {
    let track: Track

    var body: some View {
        Menu {
            TrackActions(track: track, sleeps: true)
        } label: {
            Icon("ellipsis", size: 22)
                .foregroundStyle(Theme.title)
                .frame(width: PlayerLayout.aid, height: PlayerLayout.aid)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Words.commonMore)
    }
}

extension AppModel {
    /// Whether the player has a heart for the song, which it has for those of the service in use.
    fileprivate func likes(_ track: Track) -> Bool { canLike && track.provider == active?.slug }
}

/// Who plays the song. A tap opens the artist, or asks which one when there are several.
private struct ArtistLine: View {
    let track: Track?
    /// Whether names with no room for their end run past.
    let runs: Bool

    @Environment(Shell.self) private var shell

    var body: some View {
        let routes = track.map { $0.artistRefs.routes(on: $0.provider) } ?? []
        if routes.count > 1 {
            Menu {
                ForEach(Array(routes.enumerated()), id: \.offset) { _, artist in
                    Button(artist.name) { shell.go(artist.route) }
                }
            } label: {
                words(track)
            }
        } else {
            Button {
                if let route = routes.first?.route { shell.go(route) }
            } label: {
                words(track)
            }
        }
    }

    private func words(_ track: Track?) -> some View {
        Text(track?.artists ?? "").type(.body).foregroundStyle(.white.opacity(0.76))
            .runsPast(track?.artists ?? "", while: runs)
            .contentShape(Rectangle().inset(by: -12).offset(y: 10))
    }
}

/// Stops the music after a while or once the song is over, and says what is left until then.
struct SleepMenu: View {
    @Environment(Player.self) private var player

    private static let times = [15, 30, 45, 60]

    var body: some View {
        let timer = player.playback.sleep
        Menu {
            choice(Words.settingsSleepOff, on: timer == nil) { player.cancelSleep() }
            choice(Words.settingsSleepEndOfTrack, on: timer == .endOfTrack) { player.sleepAtEndOfTrack() }
            Divider()
            ForEach(Self.times, id: \.self) { minutes in
                Button(Words.settingsSleepMinutes(minutes)) { player.sleep(after: minutes) }
            }
        } label: {
            Label(Words.settingsSleep, icon: "moon")
            if let left { Text(left) }
        }
    }

    /// What is left, in the words of the choices.
    private var left: String? {
        if player.playback.sleep == .endOfTrack { return Words.settingsSleepEndOfTrack }
        return player.sleepMinutes.map { Words.sleepLeft(minutes: $0) }
    }

    private func choice(_ title: String, on: Bool, pick: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { on }, set: { _ in pick() }))
    }
}

/// A heart that fills with a small beat.
struct HeartButton: View {
    let on: Bool
    var size: CGFloat = 19
    /// How many like it, on a page that has room for that.
    var count: UInt64?
    var ink = Theme.title
    /// Whether it puts things into the library and not among the favorites, for VoiceOver.
    var library = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Counted(count: count) {
                ZStack {
                    Icon("heart", size: size, weight: 1.9).opacity(on ? 0 : 1)
                    Icon("heart-filled", size: size).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.4)
                }
                .keyframeAnimator(initialValue: CGFloat(1), trigger: on) { heart, beat in
                    heart.scaleEffect(beat)
                } keyframes: { _ in
                    SpringKeyframe(1.22, duration: 0.14)
                    SpringKeyframe(1, duration: 0.3, spring: .bouncy)
                }
                .animation(.spring(duration: 0.25), value: on)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.8))
        .accessibilityLabel(HeartItem.words(on: on, library: library))
    }
}

/// The part of the player that never moves between the cover, the lyrics and the queue.
struct PlayerControls: View {
    let props: StageProps

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell

    /// Where it stands on the player, from a little over the seek bar down.
    static func frame(_ layout: PlayerLayout) -> CGRect {
        let top = layout.bar - Scrubber.height / 2 - 5
        return CGRect(x: 0, y: top, width: layout.size.width, height: layout.size.height - top)
    }

    var body: some View {
        let layout = props.layout
        let top = Self.frame(layout).minY
        ZStack(alignment: .topLeading) {
            Color.clear
            Scrubber(
                active: shell.present && !shell.aside, width: layout.size.width - PlayerLayout.margin * 2,
                waved: shell.mode == .comments && props.waves(player.track, app)
            )
                .drowses()
                .offset(x: PlayerLayout.margin, y: 5)
            Transport(width: layout.size.width)
                .frame(width: layout.size.width, height: 48)
                .drowses()
                .offset(y: layout.transport - 24 - top)
            ModeCapsule()
                .position(x: layout.size.width / 2, y: layout.modes - top)
        }
        .dynamicTypeSize(...largest)
    }
}

extension View {
    /// Goes out of focus as far as the controls step aside for the lyrics, as the desktop's do. The stage
    /// fades and sinks them meanwhile, on the same spring. Glass stays out of it, since it finds nothing to
    /// show in a picture made for a blur.
    func drowses() -> some View { modifier(Drowse()) }
}

private struct Drowse: ViewModifier {
    @Environment(Shell.self) private var shell

    func body(content: Content) -> some View {
        content
            .blur(radius: shell.aside ? 8 : 0)
            .animation(Animation.interpolatingSpring(stiffness: 360, damping: 38).calm, value: shell.aside)
    }
}

/// Where the bar passes over a part of the song: lighter while it is ahead, darker once it is behind.
private struct SkippedMark: View {
    let from: Double
    let to: Double
    let share: Double
    let width: CGFloat

    var body: some View {
        let turn = min(to, max(from, share))
        HStack(spacing: 0) {
            Rectangle().fill(.black.opacity(0.45)).frame(width: width * (turn - from))
            Rectangle().fill(.white.opacity(0.28)).frame(width: width * (to - turn))
        }
        .offset(x: width * from)
    }
}

/// The song's progress with both times under it. All of it grows under the finger, and the song only
/// moves once the finger lifts.
private struct Scrubber: View {
    let active: Bool
    /// How wide the bar is at rest.
    let width: CGFloat
    /// Whether a waveform stands in for the bar, which leaves the times alone in their place.
    let waved: Bool

    /// The room for a finger around the bar, which is in its middle.
    static let height: CGFloat = 35
    /// How it answers a finger that takes hold of it or lets go.
    private static let grip = Animation.spring(duration: 0.38, bounce: 0.12)

    @Environment(Player.self) private var player
    @State private var start: TimeInterval = 0

    var body: some View {
        let held = player.scrubbed != nil
        TimelineView(.animation(minimumInterval: 0.1, paused: !active || !player.isPlaying)) { timeline in
            let duration = player.duration
            let shown = player.place(at: timeline.date)
            ScrubberFace(shown: shown, duration: duration, skipped: player.playback.skipped, width: width, bar: waved ? 0 : 1, grip: held ? 1 : 0)
                .animation(Self.grip.calm, value: held)
                .animation(.easeOut(duration: 0.16), value: waved)
                .overlay {
                    // It takes a finger from over the bar to under the times, and out to the screen's edges.
                    Color.clear.contentShape(Rectangle())
                        .gesture(
                            // It moves by how far the finger goes, so touching the bar never jumps the song.
                            AxisPan(
                                way: .sideways,
                                began: {
                                    Haptic.tick()
                                    player.grabBar()
                                    start = player.scrubbed ?? 0
                                },
                                moved: { player.scrub(to: start + $0 / ScrubberFace.width(of: width, grip: 1) * player.duration) },
                                ended: { _, _ in player.releaseBar() })
                        )
                        .padding(EdgeInsets(top: -3, leading: -PlayerLayout.margin, bottom: -9, trailing: -PlayerLayout.margin))
                }
                .accessibilityElement()
                .accessibilityHidden(waved)
                .accessibilityLabel(Words.songPosition)
                .accessibilityValue(Words.timeOf(time: clock(shown), length: clock(duration)))
                .accessibilityAdjustableAction { direction in
                    let step: TimeInterval = direction == .increment ? 10 : -10
                    player.seek(to: min(player.duration, max(0, player.position(at: .now) + step)))
                }
        }
        .overlay(alignment: .top) { AwayName().frame(width: width - 112).offset(y: Self.height / 2 + ScrubberFace.drop.rest - AwayName.height / 2) }
    }
}

/// Names the other device the music plays on, between the times. The seek bar answers a finger on it.
private struct AwayName: View {
    static let height: CGFloat = 26

    @Environment(Player.self) private var player

    var body: some View {
        if let away = player.away {
            Text(Words.playingOn(name: away.name))
                .type(.caption1Medium)
                .foregroundStyle(player.sleeve.accent)
                .fadesOut(Words.playingOn(name: away.name))
                .frame(height: Self.height)
                .allowsHitTesting(false)
        }
    }
}

/// The bar and its times at any point between rest and a finger's hold. It is worked out anew for
/// every frame in between, so the bar, what fills it and the times under its ends grow as one while
/// the finger already moves the fill.
private struct ScrubberFace: View, Animatable {
    let shown: TimeInterval
    let duration: TimeInterval
    let skipped: [SkippedPart]
    /// How wide the bar is at rest.
    let width: CGFloat
    /// How much of the bar shows.
    var bar: CGFloat
    /// 0 is at rest and 1 held. The spring goes a little past both.
    var grip: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bar, grip) }
        set { (bar, grip) = (newValue.first, newValue.second) }
    }

    // The held measures are Apple Music's.
    private static let thickness: (rest: CGFloat, held: CGFloat) = (7, 16.5)
    /// How far each end of the held bar goes out.
    private static let reach: CGFloat = 8
    /// From the middle of the bar to the middle of the times.
    static let drop: (rest: CGFloat, held: CGFloat) = (21.5, 24.5)
    /// How large the times are at rest against their held size.
    private static let small: CGFloat = 12 / 13

    static func width(of rest: CGFloat, grip: CGFloat) -> CGFloat { rest + reach * 2 * grip }

    var body: some View {
        let share = duration > 0 ? min(1, max(0, shown / duration)) : 0
        let wide = Self.width(of: width, grip: grip)
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Rectangle().fill(.white.opacity(mix(0.74, 1, grip))).frame(width: wide * share)
                if duration > 0 {
                    ForEach(skipped, id: \.startMs) { part in
                        SkippedMark(
                            from: Double(part.startMs) / 1000 / duration, to: Double(part.endMs) / 1000 / duration,
                            share: share, width: wide)
                    }
                }
            }
            .frame(width: wide, height: mix(Self.thickness.rest, Self.thickness.held, grip))
            .clipShape(Capsule())
            .opacity(bar)
            .frame(width: width, height: Scrubber.height)
            HStack {
                time(clock(shown), .leading)
                Spacer()
                time(duration > 0 ? clock(duration) : "", .trailing)
            }
            .frame(width: wide)
            .frame(width: width, height: 16)
            .offset(y: mix(Self.drop.rest, Self.drop.held, grip) - Scrubber.height / 2 - 8)
        }
        // The spring moves `grip` alone. A change of a text that is animated by itself fades its digits
        // one by one, and a clock that runs on meanwhile leaves some of them out.
        .contentTransition(.identity)
        .transaction { $0.animation = nil }
    }

    /// A time that gets larger, brighter and bolder. The bold digits come in over the light ones, which
    /// stay until they are covered.
    private func time(_ words: String, _ edge: Alignment) -> some View {
        let bold = min(1, max(0, grip))
        return ZStack(alignment: edge) {
            Text(words).type(.caption1Medium).opacity(0.76 * (1 - pow(bold, 3)))
                .scaleEffect(mix(1, 1 / Self.small, grip), anchor: UnitPoint(x: edge == .leading ? 0 : 1, y: 0.5))
            Text(words).type(.footnoteSemi).opacity(bold)
                .scaleEffect(mix(Self.small, 1, grip), anchor: UnitPoint(x: edge == .leading ? 0 : 1, y: 0.5))
        }
        .monospacedDigit()
        .fixedSize()
        .foregroundStyle(.white)
    }
}

private struct Transport: View {
    let width: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @State private var forwards = 0
    @State private var backwards = 0

    var body: some View {
        let centre = width / 2
        // The drawings leave 1 and 2 of their 24 units free at the sides, and it is the drawn edges
        // that stand on the margin.
        let first = PlayerLayout.margin + 10 - 20 / 24
        let last = width - PlayerLayout.margin - 10 + 20 * 2 / 24
        let holds = app.listening.holds
        let still = app.listening.holdsSteps
        let next = player.playback.hasNext && !still
        ZStack {
            aux("shuffle", on: player.playback.shuffle, label: Words.playerShuffle) { player.toggleShuffle() }
                .position(x: first, y: 24)
            skip("skip-back", nudge: -5, trigger: backwards, label: Words.commonPrevious) {
                backwards += 1
                player.previous()
            }
            .opacity(still ? 0.35 : 1)
            .disabled(still)
            .position(x: centre - 88, y: 24)
            Button {
                Haptic.thump()
                player.toggle()
            } label: {
                PlayGlyph(playing: player.wantsPlay, size: 44)
                    .frame(width: 72, height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.82))
            .accessibilityLabel(player.wantsPlay ? Words.playPause : Words.commonPlay)
            .opacity(holds ? 0.35 : 1)
            .disabled(holds)
            .position(x: centre, y: 24)
            skip("skip-forward", nudge: 5, trigger: forwards, label: Words.commonNext) {
                forwards += 1
                player.next()
            }
            .opacity(next ? 1 : 0.35)
            .disabled(!next)
            .position(x: centre + 88, y: 24)
            aux(
                player.playback.repeat == .one ? "repeat-one" : "repeat", on: player.playback.repeat != .off,
                label: repeatLabel
            ) { player.cycleRepeat() }
            .position(x: last, y: 24)
        }
    }

    private var repeatLabel: String {
        switch player.playback.repeat {
        case .off: Words.playerRepeat
        case .all: Words.playerRepeatAll
        case .one: Words.playerRepeatOne
        }
    }

    private func skip(
        _ icon: String, nudge: CGFloat, trigger: Int, label: String, action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptic.tap()
            action()
        } label: {
            Icon(icon, size: 30, weight: 2.8, solid: true)
                .foregroundStyle(.white)
                .keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { glyph, shift in
                    glyph.offset(x: shift)
                } keyframes: { _ in
                    SpringKeyframe(nudge, duration: 0.12)
                    SpringKeyframe(0, duration: 0.35, spring: .bouncy)
                }
                .frame(width: 72, height: 64)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.82))
        .accessibilityLabel(label)
    }

    /// One of the two small switches at the ends. On is the accent with a dot under it.
    private func aux(_ icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptic.tick()
            action()
        } label: {
            Icon(icon, size: 20)
                .foregroundStyle(on ? player.sleeve.accent : .white.opacity(0.56))
                .overlay(alignment: .bottom) {
                    Circle().fill(player.sleeve.accent).frame(width: 4, height: 4)
                        .scaleEffect(on ? 1 : 0.1).opacity(on ? 1 : 0).offset(y: 10)
                }
                .frame(width: 48, height: 56)
                .contentShape(Rectangle())
                .animation(.spring(duration: 0.3, bounce: 0.3), value: on)
        }
        .buttonStyle(PressStyle(scale: 0.82))
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// The room between the header and the controls for the lyrics, the queue or the comments. What it holds is built
/// once while nothing moves and stays, and the stage only fades and shifts it.
struct PaneSlot: View {
    let props: StageProps
    let mode: PlayerMode

    var body: some View {
        ZStack {
            Color.clear
            if mode == .lyrics, props.lyrics { LyricsPane(stand: props.layout.pane.height) }
            if mode == .queue, props.queue {
                QueuePane().id(props.visit).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            if mode == .comments, props.comments {
                CommentsPane(props: props).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
    }
}
