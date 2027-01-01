import SwiftUI

/// How far the lyrics stand from either edge of the screen.
private let inset = PlayerLayout.margin

/// The lyrics of the playing song. Timed lines follow the music, the sung one sharp and large and
/// the rest out of focus, and a tap on a line jumps there. Plain lyrics just scroll.
///
/// The pane is there as long as a song is. It is filled as soon as the player rests on the screen,
/// so the lyrics are finished before anyone asks for them, and never while something moves.
struct LyricsPane: View {
    /// The room over the controls. The pane itself goes on behind them to the end of the screen.
    let stand: CGFloat

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @State private var shown = Shown()

    /// One text gives way to the next.
    private static let change = Animation.easeInOut(duration: 0.25)

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            switch shown.page {
            case .waiting:
                // Lyrics that are kept come a moment later, with no need to show a wait.
                Waiting().environment(\.unseen, !shell.singing).frame(height: stand)
                    .transition(.asymmetric(insertion: .opacity.animation(Self.change.delay(0.2)), removal: .opacity.animation(Self.change)))
            case .failed:
                Notice(
                    icon: "wifi-off", title: Words.lyricsFailed,
                    action: (Words.troubleRetry, { player.needLyrics() })
                ).frame(height: stand)
            case .missing: Notice(icon: "mic-vocal", title: Words.lyricsMissing).frame(height: stand)
            case .instrumental: Notice(icon: "music", title: Words.lyricsInstrumental).frame(height: stand)
            case .timed(let model):
                TimedLyrics(model: model, stand: stand).id(ObjectIdentifier(model)).transition(.opacity.animation(Self.change))
            case .plain(let sheet):
                PlainLyrics(lyrics: sheet.lyrics, stand: stand).id(sheet).transition(.opacity.animation(Self.change))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Finder(shown: shown) }
        .background { Stillness(reads: shown.page.reads) }
    }
}

/// Tells one sheet from the next, whether the song or the source changed.
private struct Sheet: Hashable {
    let track: String?
    let lyrics: Lyrics
}

/// What the pane has to show.
private enum Page: Equatable {
    case waiting, failed, missing, instrumental
    case timed(SheetModel)
    case plain(Sheet)

    /// Whether there is a text to read.
    var reads: Bool {
        switch self {
        case .timed, .plain: true
        default: false
        }
    }

    static func == (one: Page, other: Page) -> Bool {
        switch (one, other) {
        case (.waiting, .waiting), (.failed, .failed), (.missing, .missing), (.instrumental, .instrumental): true
        case (.timed(let one), .timed(let other)): one === other
        case (.plain(let one), .plain(let other)): one == other
        default: false
        }
    }
}

@MainActor
@Observable
private final class Shown {
    var page = Page.waiting
}

/// Asks for the lyrics of the playing song and turns the pane to them. It draws nothing, so all the
/// steps of a lookup cost the pane no more than the pages it really turns.
private struct Finder: View {
    let shown: Shown

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    /// The timed sheet that was worked out last.
    @State private var made: (sheet: Sheet, model: SheetModel)?

    /// When lyrics are looked up: for a player on screen, and before it opens where it opens on them.
    private struct Wish: Equatable {
        let track: String?
        let wanted: Bool
        /// Whether nobody has asked yet, which is so again after a step to another song and back.
        let open: Bool
    }

    var body: some View {
        let wish = Wish(
            track: player.track?.key, wanted: shell.mode == .lyrics || shell.present && !shell.travelling,
            open: player.lyrics == nil)
        Color.clear
            .onChange(of: page, initial: true) { _, page in if let page, shown.page != page { turn(to: page) } }
            .task(id: wish) { if wish.wanted { player.needLyrics() } }
            .onChange(of: player.wantsPlay) { _, plays in if !plays { shell.step(aside: false) } }
            // The next song's lyrics are on their way for a moment, which is no reason to come back.
            .onChange(of: empty) { _, empty in if empty { shell.step(aside: false) } }
            .task(id: timed) {
                guard let sheet = timed, made?.sheet != sheet else { return }
                // Cutting a song into its timed letters takes too long for the main thread.
                let verses = await Task.detached(priority: .userInitiated) { Verses(sheet.lyrics) }.value
                if !Task.isCancelled { made = (sheet, SheetModel(verses, of: sheet.track)) }
            }
    }

    /// A pane nobody sees turns at once. The song before must not still fade there when it opens.
    private func turn(to page: Page) {
        var turn = Transaction()
        turn.disablesAnimations = !shell.singing
        withTransaction(turn) { shown.page = page }
    }

    /// The timed lyrics the player has for its song.
    private var timed: Sheet? {
        guard case .loaded(.found) = player.lyrics, let shown = player.sheets?.shown, shown.synced else { return nil }
        return Sheet(track: player.track?.key, lyrics: shown)
    }

    /// Whether it is settled that the song has nothing to read.
    private var empty: Bool {
        switch player.lyrics {
        case .failed, .loaded(.missing), .loaded(.instrumental): true
        default: false
        }
    }

    /// What the pane turns to, or nil for as long as it keeps what it has, as it does while the
    /// player moves.
    private var page: Page? {
        if shell.travelling { return nil }
        return switch player.lyrics {
        case .none, .loading: .waiting
        case .failed: .failed
        case .loaded(.missing): .missing
        case .loaded(.instrumental): .instrumental
        case .loaded(.found): player.sheets.map { found($0.shown) } ?? .waiting
        }
    }

    private func found(_ lyrics: Lyrics) -> Page? {
        let sheet = Sheet(track: player.track?.key, lyrics: lyrics)
        guard lyrics.synced else { return .plain(sheet) }
        if let made, made.sheet == sheet { return .timed(made.model) }
        // Another source for the same song takes over once it is ready.
        return made?.sheet.track == sheet.track ? nil : .waiting
    }
}

/// Where the lyrics come from, under the last line. A tap offers the other sources and the pages
/// this one asks to be credited with.
private struct SourceLine: View {
    let lyrics: Lyrics
    var trailing = false

    @Environment(Player.self) private var player

    var body: some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 4) {
            if !lyrics.writers.isEmpty {
                Text(Words.lyricsWriters(writers: lyrics.writers.joined(separator: ", ")))
            }
            let all = player.sheets?.all ?? []
            if all.count > 1 || lyrics.link != nil {
                Menu {
                    if all.count > 1 {
                        Picker(Words.lyricsSource(source: lyrics.source), selection: picked) {
                            ForEach(all, id: \.source) { Text($0.source).tag($0.source) }
                        }
                    }
                    if let page = lyrics.link.flatMap(URL.init(string:)) {
                        Link(Words.commonOpenNamed(name: lyrics.source), destination: page)
                    }
                    if let submitter = lyrics.submitter, let page = URL(string: submitter.page) {
                        Link(Words.lyricsSubmitter(name: submitter.name), destination: page)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(Words.lyricsSource(source: lyrics.source))
                        Icon("chevrons-up-down", size: 11)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .padding(.vertical, -8)
            } else {
                Text(Words.lyricsSource(source: lyrics.source))
            }
        }
        .type(.caption1)
        .foregroundStyle(.white.opacity(0.5))
        .multilineTextAlignment(trailing ? .trailing : .leading)
    }

    private var picked: Binding<String> {
        Binding(
            get: { lyrics.source },
            set: { source in withAnimation(.easeInOut(duration: 0.25)) { player.pickLyrics(from: source) } })
    }
}

/// Sends the controls away once nobody has touched the screen for a while and the song plays on.
private struct Stillness: View {
    let reads: Bool

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player

    private static let wait = Duration.seconds(4.5)

    private struct Watch: Equatable {
        let counts: Bool
        let touches: Int
    }

    var body: some View {
        let counts = reads && shell.reading && !shell.travelling && !shell.pressed && !shell.aside && player.wantsPlay
        Color.clear.task(id: Watch(counts: counts, touches: shell.touches)) {
            guard counts else { return }
            repeat {
                try? await Task.sleep(for: Self.wait)
                if Task.isCancelled { return }
            } while shell.obstructed()
            shell.step(aside: true)
        }
    }
}

/// Tells from the way lyrics are scrolled whether the controls should be there.
final class LyricsReader {
    /// The furthest place since the controls last came or went.
    private var far: CGFloat = 0

    /// A finger takes hold of the text, which may have coasted on since it was let go.
    func begins(at place: CGFloat) { far = place }

    /// A little on through the text sends the controls away and a clear pull back brings them again.
    @MainActor func reaches(_ place: CGFloat, _ shell: Shell, playing: Bool) {
        if shell.aside {
            far = max(far, place)
            guard place < far - 50 else { return }
            shell.step(aside: false)
        } else {
            far = min(far, place)
            guard playing, place > far + 10 else { return }
            shell.step(aside: true)
        }
        far = place
    }
}

private struct PlainLyrics: View {
    let lyrics: Lyrics
    let stand: CGFloat

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @State private var reader = LyricsReader()
    @State private var pace = PlainPace()
    @State private var full: CGFloat = 0
    /// Whether a finger scrolls the text or it still coasts from one.
    @State private var scrolling = false
    @State private var place = SheetExtent()

    var body: some View {
        let share = player.look.share
        let mirrored = lyrics.lines.readRightToLeft
        ScrollView {
            VStack(alignment: mirrored ? .trailing : .leading, spacing: LyricsType.plainGap) {
                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                    VStack(alignment: mirrored ? .trailing : .leading, spacing: 2) {
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.inter(LyricsType.plain * share, .bold))
                            .tracking(-0.4)
                            .foregroundStyle(Theme.title)
                        if let under = line.under {
                            Text(under.text).font(.inter(LyricsType.reading * share, .medium)).foregroundStyle(.white.opacity(0.66))
                        }
                    }
                    .multilineTextAlignment(mirrored ? .trailing : .leading)
                }
                SourceLine(lyrics: lyrics, trailing: mirrored).padding(.top, 16)
            }
            .frame(maxWidth: .infinity, alignment: mirrored ? .trailing : .leading)
            .padding(.horizontal, inset)
            .padding(.vertical, 24)
            .contentShape(Rectangle())
            .onTapGesture { shell.step(aside: false) }
            .background { PlainScroll(pace: pace, wanted: player.look.scrollPlain, runs: shell.singing && !shell.travelling) }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, max(0, full - stand), for: .scrollContent)
        .onScrollGeometryChange(for: LyricsExtent.self) { scroll in
            // The container's size leaves the insets out.
            LyricsExtent(
                gone: scroll.contentOffset.y + scroll.contentInsets.top,
                way: scroll.contentSize.height - scroll.containerSize.height, height: scroll.containerSize.height)
        } action: { _, extent in
            if scrolling { place.take(extent) }
        }
        .overlay { LyricsBar(extent: place, shown: scrolling, stand: stand) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { scrolling = true }
            if phase == .idle { scrolling = false }
        }
        .onAppear { shell.readies = { [weak pace = pace] in pace?.place() } }
        .onScrollGeometryChange(for: CGFloat.self) { scroll in
            // The give at either end is not reading.
            let last = scroll.contentSize.height + scroll.contentInsets.bottom - scroll.containerSize.height
            return min(max(0, last), max(0, scroll.contentOffset.y))
        } action: { _, place in
            // Text also moves with the song, and when its room or its size changes, which is not reading.
            let reads = scrolling && !pace.follows
            if reads { reader.reaches(place, shell, playing: player.wantsPlay) } else { reader.begins(at: place) }
        }
    }
}

/// Shows the bar while the sheet is read ahead. It stands apart so that nothing else hears of that.
private struct SheetBar: View {
    let model: SheetModel
    let stand: CGFloat

    var body: some View { LyricsBar(extent: model.extent, shown: model.browsing, stand: stand) }
}

/// The small scroll bar of the lyrics, which shows while the listener scrolls them and not while the
/// song does. The system's own would show for both.
private struct LyricsBar: View {
    let extent: SheetExtent
    let shown: Bool
    /// The room over the controls.
    let stand: CGFloat

    @Environment(Shell.self) private var shell

    private static let width: CGFloat = 2
    private static let shortest: CGFloat = 24

    var body: some View {
        GeometryReader { box in
            // It keeps to where the page does not fade out.
            let top = stand * 0.06
            let end = shell.aside ? box.size.height - stand * 0.3 : stand * 0.84
            let room = max(0, end - top)
            let tall = min(room, max(Self.shortest, room * extent.seen))
            Capsule()
                .fill(.white.opacity(0.4))
                .frame(width: Self.width, height: tall)
                .offset(x: box.size.width - Self.width - 4)
                .modifier(Slid(extent: extent, top: top, way: room - tall))
        }
        .animation(.smooth(duration: 0.3), value: shell.aside)
        .opacity(shown && extent.seen < 1 ? 1 : 0)
        .animation(shown ? .easeOut(duration: 0.15) : .easeOut(duration: 0.35).delay(0.5), value: shown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Alone in reading how far the text is scrolled, which changes with every frame.
    private struct Slid: ViewModifier {
        let extent: SheetExtent
        let top: CGFloat
        let way: CGFloat

        func body(content: Content) -> some View { content.modifier(Shifted(y: top + way * extent.along)) }
    }
}

extension [LyricsLine] {
    /// Whether most lines read from the right, which puts the first singer on the right.
    var readRightToLeft: Bool {
        reduce(0) { sum, line in
            guard line.text.contains(where: \.isLetter) else { return sum }
            return sum + (line.text.readsRightToLeft ? 1 : -1)
        } > 0
    }
}

/// The sheet of timed lines. Under a finger it is a list like any other. With the song each line hangs on a
/// spring of its own and the lines further down follow a little later, which is how the desktop's sheet
/// moves. `SheetModel` decides where everything is.
private struct TimedLyrics: View {
    let model: SheetModel
    let stand: CGFloat

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var scale
    @State private var reader = LyricsReader()

    /// What the sheet is fitted to.
    private struct Fit: Equatable {
        let stand: CGFloat
        let share: CGFloat
        let pixel: CGFloat
    }

    var body: some View {
        let awake = phase != .background
        GeometryReader { box in
            ScrollView {
                SheetText(model: model, width: box.size.width)
                    .modifier(Scrollable(model: model, height: box.size.height))
                    .contentShape(Rectangle())
                    .onTapGesture { shell.step(aside: false) }
                    .background { SheetBed(model: model, height: box.size.height, reader: reader) }
            }
            .scrollIndicators(.hidden)
            .opacity(model.placed ? 1 : 0)
            .overlay { SheetBar(model: model, stand: stand) }
            .background { ScrubEar(model: model) }
            .background { ReachEar(model: model, stand: stand, height: box.size.height) }
        }
        .onChange(of: Fit(stand: stand, share: player.look.share, pixel: 1 / scale), initial: true) { _, fit in
            model.fit(fit.stand, share: fit.share, pixel: fit.pixel)
        }
        .onChange(of: still, initial: true) { model.still = still }
        // The first frame after the background shows the place the song is at by then.
        .onChange(of: awake) { _, awake in if awake { shell.glance() } else { model.sleep() } }
        .task(id: awake) { if awake { await model.follow(player, shell) } }
        .onAppear {
            shell.readies = { [weak model = model, weak player = player] in
                if let model, let player { model.wake(player) }
            }
        }
    }
}

/// All that lies on the sheet. Its parts are apart from what the finger and the controls change, so that
/// neither has the lines looked through.
private struct SheetText: View {
    let model: SheetModel
    let width: CGFloat

    @Environment(Player.self) private var player

    var body: some View {
        let sheet = model.sheet
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.built, id: \.self) { index in
                // A line that turns has every other one asked for its size if they share a stack. What
                // lies in an overlay is laid out on its own.
                Color.clear.frame(height: 0).overlay(alignment: .topLeading) {
                    SheetLine(model: model, index: index, width: width - inset * 2)
                }
            }
            ZStack(alignment: .topLeading) {
                if let rest = model.rest {
                    RestDots(rest: rest, sheet: sheet, share: player.look.share)
                        .id(rest.id).transition(.opacity.animation(.easeOut(duration: 0.15)))
                }
            }
            SourceLine(lyrics: sheet.lyrics, trailing: sheet.mirrored)
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, alignment: sheet.mirrored ? .trailing : .leading)
                .modifier(Placed(spot: model.credits))
        }
    }
}

/// Gives the text the room it can be scrolled through.
private struct Scrollable: ViewModifier {
    let model: SheetModel
    /// How tall the scroll view is.
    let height: CGFloat

    func body(content: Content) -> some View { content.frame(height: height + model.way, alignment: .top) }
}

/// Tells the sheet how far down it is seen, which is further while the controls are away.
private struct ReachEar: View {
    let model: SheetModel
    let stand: CGFloat
    let height: CGFloat

    @Environment(Shell.self) private var shell

    var body: some View {
        Color.clear.onChange(of: shell.aside ? height : stand, initial: true) { _, reach in model.reach = reach }
    }
}

/// Tells the sheet of every move of a finger on the seek bar. It draws nothing, so the moves redraw
/// no more than the lines they reach.
private struct ScrubEar: View {
    let model: SheetModel

    @Environment(Player.self) private var player

    var body: some View {
        Color.clear.onChange(of: player.scrubbed) { model.hear(player) }
    }
}

/// Puts something where the sheet has it.
private struct Placed: ViewModifier {
    let spot: Spot

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(spot.inside)
            // Lines cut off at either end would lie over the controls for VoiceOver.
            .accessibilityHidden(!spot.inside)
            .opacity(spot.near ? 1 : 0)
            .modifier(Moved(spot: spot))
    }

    /// Alone in reading the place, which changes with every frame. What animates around the sheet,
    /// such as the colours of a new cover, must never take the place along.
    private struct Moved: ViewModifier {
        let spot: Spot

        func body(content: Content) -> some View { content.modifier(Shifted(y: spot.y)).transaction { $0.animation = nil } }
    }
}

/// Moves something down by exactly `y`. `offset` rounds the place of a text to whole pixels, so
/// that one which moves slowly stands still and jumps by turns.
private struct Shifted: GeometryEffect {
    var y: CGFloat

    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 0, y: y)) }
}

/// A line on the sheet, out of focus as far as it is from the sung one. A tap goes there.
private struct SheetLine: View {
    let model: SheetModel
    let index: Int
    let width: CGFloat

    @Environment(Player.self) private var player
    @ScaledMetric(relativeTo: .title) private var grown: CGFloat = 1

    var body: some View {
        let verse = model.sheet.verses[index]
        let spot = model.lines[index]
        let share = player.look.share
        let light = 1 - 0.6 * spot.haze
        let blur = spot.haze * (spot.under ? 0.75 : 4.2)
        Button {
            Haptic.tap()
            model.aim(at: index)
            player.seek(to: verse.start)
        } label: {
            SungLine(
                verse: verse,
                size: LyricsType.fitted(LyricsType.size * share, widest: verse.widest, width: width, grown: grown), sung: spot.sung,
                moving: spot.moving, played: spot.played, browsing: spot.browsed)
        }
        .buttonStyle(LinePressStyle(trailing: verse.trailing))
        .padding(.horizontal, inset)
        .frame(maxWidth: .infinity, alignment: verse.trailing ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.measured(index, $0) }
        .blur(radius: spot.near && player.look.blur && !spot.passed ? blur : 0)
        .opacity(light)
        .animation(spot.arrives ? nil : .easeOut(duration: 0.4), value: spot.haze)
        .animation(spot.arrives ? nil : .easeInOut(duration: 0.35), value: spot.browsed)
        .animation(spot.arrives ? nil : .easeInOut(duration: 0.35), value: spot.passed)
        .modifier(Placed(spot: spot))
    }
}

/// How a line answers a finger. It gives a little and comes back without a bounce, since the sheet
/// already moves by then.
private struct LinePressStyle: ButtonStyle {
    let trailing: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1, anchor: trailing ? .trailing : .leading)
            .animation(.easeOut(duration: configuration.isPressed ? 0.12 : 0.3), value: configuration.isPressed)
    }
}

/// The dots of a long wait, in the room the sheet keeps for them.
private struct RestDots: View {
    let rest: Rest
    let sheet: Verses
    let share: CGFloat

    var body: some View {
        PauseDots(
            from: sheet.cues.rest(before: rest.index), to: sheet.verses[rest.index].start, mirrored: sheet.mirrored,
            settled: !rest.fresh
        )
            .scaleEffect(share, anchor: sheet.mirrored ? .topTrailing : .topLeading)
            .padding(.horizontal, inset)
            .frame(maxWidth: .infinity, alignment: sheet.mirrored ? .trailing : .leading)
            // They breathe out by themselves with the song. A song that stands still would keep them
            // over the line that takes their room.
            .opacity(rest.open ? 1 : 0)
            .animation(.easeOut(duration: 0.2).delay(rest.open ? 0 : 0.1), value: rest.open)
            .modifier(Shifted(y: rest.y))
            .transaction { $0.animation = nil }
            .allowsHitTesting(false)
    }
}

/// One line with its other text, and the voices behind it while it is sung. Its letters light up as
/// they are sung where the source times the words.
private struct SungLine: View {
    let verse: Verses.Verse
    let size: CGFloat
    let sung: Bool
    let moving: Bool
    let played: Bool
    let browsing: Bool

    @Environment(Player.self) private var player

    /// The desktop's curve for a line that takes the lead or leaves it.
    private static let change = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.2)

    var body: some View {
        let share = player.look.share
        // A listener who reads ahead sees every line as dim as what is left of the sung one.
        let light: CGFloat = browsing ? KaraokeRenderer.unsung : played ? 0.4 : 0.6
        // The light of a whole line is one of its layer. Letters that carried it themselves would all be
        // drawn anew in every frame as the listener starts to read ahead. Only where some letters are
        // brighter than others it is theirs.
        let rings = moving && !sung
        let parts = sung || rings
        VStack(alignment: verse.trailing ? .trailing : .leading, spacing: 4) {
            if let song = verse.song {
                Letters(line: song, size: size, moving: moving) { position in
                    KaraokeRenderer(
                        line: song, position: position, size: size, rest: size * LyricsType.rest / LyricsType.size,
                        trailing: verse.trailing, light: sung ? KaraokeRenderer.unsung : rings ? light : 1, lead: sung ? 1 : 0,
                        rings: rings)
                }
            } else {
                Text(verse.line.text.isEmpty ? "♪" : verse.line.text).karaokeType(size)
            }
            if let under = verse.under {
                if let song = under.song {
                    let size = LyricsType.reading * share
                    Letters(line: song, size: size, reading: true, moving: moving) { position in
                        KaraokeRenderer(
                            line: song, position: position, size: size, rest: size, trailing: verse.trailing, moves: false,
                            light: sung ? KaraokeRenderer.unsung : rings ? light * 0.7 : 1, lead: sung ? 1 : 0, rings: rings)
                    }
                    .opacity(parts ? 1 : 0.7)
                } else {
                    Text(under.text).font(.inter(LyricsType.reading * share, .medium)).opacity(rings ? light * 0.7 : 0.7)
                }
            }
            if sung {
                ForEach(verse.lanes.indices, id: \.self) { index in
                    BackingLine(lane: verse.lanes[index], moving: moving, trailing: verse.trailing)
                        // The lines below have to make room before it shows.
                        .transition(
                            .asymmetric(
                                insertion: .opacity.animation(.easeInOut(duration: 0.2).delay(0.2)),
                                removal: .opacity.animation(.easeOut(duration: 0.1))))
                }
            }
        }
        .multilineTextAlignment(verse.trailing ? .trailing : .leading)
        .foregroundStyle(.white)
        .opacity(parts ? 1 : light)
        .scaleEffect(sung ? 1 : LyricsType.rest / LyricsType.size, anchor: verse.trailing ? .trailing : .leading)
        .animation(Self.change, value: sung)
        .animation(Self.change, value: played)
        .contentShape(Rectangle())
    }
}

/// A voice behind the sung line, smaller and standing still while its words fill.
private struct BackingLine: View {
    let lane: Verses.Lane
    let moving: Bool
    let trailing: Bool

    @Environment(Player.self) private var player

    var body: some View {
        let share = player.look.share
        let size = LyricsType.backing * share
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            if let song = lane.song {
                Letters(line: song, size: size, moving: moving) { position in
                    KaraokeRenderer(
                        line: song, position: position, size: size, rest: size, trailing: trailing, moves: false,
                        light: KaraokeRenderer.unsung, lead: 1)
                }
            } else {
                Text(lane.text).karaokeType(size).opacity(0.66)
            }
            if let under = lane.under {
                if let song = under.song {
                    let size = LyricsType.backingReading * share
                    Letters(line: song, size: size, reading: true, moving: moving) { position in
                        KaraokeRenderer(
                            line: song, position: position, size: size, rest: size, trailing: trailing, moves: false,
                            light: KaraokeRenderer.unsung, lead: 1)
                    }
                    .opacity(0.8)
                } else {
                    Text(under.text).font(.inter(LyricsType.backingReading * share, .medium)).opacity(0.5)
                }
            }
        }
    }
}

/// The letters of a sung text over an unseen copy that stands still. SwiftUI takes every new drawing of
/// a text for a new size of it and would lay the whole sheet out anew with each frame. What lies in
/// an overlay has no say in that, so the copy alone tells how large the text is.
private struct Letters: View {
    let line: KaraokeLine
    let size: CGFloat
    /// Whether they are the small text under a line, which has a type of its own.
    var reading = false
    let moving: Bool
    /// Draws them for a place of the song.
    let renderer: (Double) -> KaraokeRenderer

    var body: some View {
        line.text.sungType(size, reading: reading).sung(by: KaraokeRenderer(line: line, position: -1, light: 0, lead: 0))
            .hidden()
            .overlay(alignment: .topLeading) {
                Singing(moving: moving) { position in line.text.sungType(size, reading: reading).sung(by: renderer(position)) }
            }
            .multilineTextAlignment(.leading)
    }
}

/// Hands the place of the song to letters that move with it, frame by frame while they do. Letters
/// that stopped keep the last place, so that their light can fade. They are the same view either way,
/// as a line that a finger on the seek bar passes would vanish while one view gives way to another.
private struct Singing<Content: View>: View {
    let moving: Bool
    @ViewBuilder let content: (Double) -> Content

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @State private var last = Last()

    private final class Last {
        var place = -1.0
    }

    var body: some View {
        let pen = pen
        TimelineView(.animation(minimumInterval: pen?.pause, paused: pen?.rests ?? true)) { timeline in
            content(place(pen, timeline.date))
        }
    }

    /// Nil for letters that stand still. Those must not hear of the player, or all of them would be
    /// drawn anew with each of its changes.
    private var pen: Pen? {
        guard moving else { return nil }
        _ = shell.glances
        // Under a finger on the seek bar only its moves draw the letters anew.
        return Pen(playing: player.isPlaying && player.scrubbed == nil, seen: shell.singing, travelling: shell.travelling)
    }

    private func place(_ pen: Pen?, _ frame: Date) -> Double {
        if let pen { last.place = player.place(at: pen.moment(frame, now: .now)) }
        return last.place
    }
}

extension Text {
    fileprivate func karaokeType(_ size: CGFloat) -> some View {
        font(.custom("InterDisplay-Bold", size: size, relativeTo: .title))
            .tracking(-0.3)
            .lineSpacing(1)
    }

    @ViewBuilder fileprivate func sungType(_ size: CGFloat, reading: Bool) -> some View {
        if reading { font(.inter(size, .medium)) } else { karaokeType(size) }
    }
}
