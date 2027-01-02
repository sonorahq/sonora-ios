import Observation
import SwiftUI
import UIKit

/// The bar and the player as one thing: the slab of the bar grows into the player's background and
/// the small cover into the large one.
struct Stage: View {
    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.legibilityWeight) private var weight
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        StageHost(
            app: app,
            facts: StageFacts(
                song: player.track?.key, picture: player.artwork, film: player.movingOriginal(player.track),
                palette: player.palette, tab: shell.tab, mode: shell.mode,
                look: shell.look, remote: app.own.remote, away: player.away != nil, style: Appearance.shared.style,
                tones: Appearance.shared.tones, covering: shell.covering, travelling: shell.travelling),
            outside: Outside(phase: phase, type: type, weight: weight, contrast: contrast, still: still)
        )
        .ignoresSafeArea()
        .onChange(of: shell.reading && player.isPlaying) { _, reading in
            UIApplication.shared.isIdleTimerDisabled = reading
        }
        .onChange(of: player.track == nil) { _, nothing in
            if nothing, shell.present { shell.settle(open: false) }
        }
    }
}

/// What the stage itself draws from the app. The views on it read the rest on their own.
private struct StageFacts: Equatable {
    let song: String?
    let picture: UIImage?
    /// The original that holds the frames behind the playing cover, once it is known.
    let film: String?
    let palette: Palette
    let tab: TabID
    let mode: PlayerMode
    let look: BarLook
    /// Whether the player has the button of Sonora Remote.
    let remote: Bool
    /// Whether another device has the music, which gives the bar that button too.
    let away: Bool
    let style: UIUserInterfaceStyle
    let tones: Tones
    let covering: Bool
    let travelling: Bool
}

/// The settings of the phone that views inside a hosting controller would not hear of.
struct Outside: Equatable {
    let phase: ScenePhase
    let type: DynamicTypeSize
    let weight: LegibilityWeight?
    let contrast: ColorSchemeContrast
    let still: Bool
}

private struct StageHost: UIViewControllerRepresentable {
    let app: AppModel
    let facts: StageFacts
    let outside: Outside

    func makeUIViewController(context: Context) -> StageController {
        StageController(app: app, props: StageProps(app, outside))
    }

    func updateUIViewController(_ stage: StageController, context: Context) {
        stage.props.take(outside)
        stage.update(facts)
    }
}

/// What the views on the stage are given. Each of them is hosted on its own, so that it can be
/// moved as a finished layer.
@MainActor
@Observable
final class StageProps {
    let app: AppModel
    private(set) var outside: Outside
    var layout = PlayerLayout(size: CGSize(width: 402, height: 874), safeTop: 62, safeBottom: 34)
    /// Whether the lyrics and the queue are built. That waits for a moment in which nothing moves. The comments
    /// are read from the service, so they wait until they are asked for.
    var lyrics = false
    var queue = false
    var comments = false
    /// The playing song once its service turned out to have drawn no waveform for it.
    var waveless: String?
    /// Told whether the waveform is there for a finger, which goes to the seek bar otherwise.
    @ObservationIgnored fileprivate(set) var wave: (Bool) -> Void = { _ in }
    /// The song that each of the player's two places with its name shows. The one in sight has it at once and
    /// the other once that is drawn.
    fileprivate(set) var under: Track?
    fileprivate(set) var beside: Track?
    /// Goes up when the queue has left the screen, so that it opens on what comes next again.
    var visit = 0

    init(_ app: AppModel, _ outside: Outside) {
        self.app = app
        self.outside = outside
        name(app.player.track)
    }

    func take(_ now: Outside) { if now != outside { outside = now } }

    /// Shows the names of `track` everywhere.
    fileprivate func name(_ track: Track?) {
        for place in [\StageProps.under, \.beside] { name(track, at: place) }
    }

    fileprivate func name(_ track: Track?, at place: ReferenceWritableKeyPath<StageProps, Track?>) {
        if self[keyPath: place] != track { self[keyPath: place] = track }
    }
}

/// A view in a hosting controller of its own, with what the app gives every view. The environment is
/// not handed on as a whole, since that would tell the view that VoiceOver never asks for it.
struct Hosted<Content: View>: View {
    let props: StageProps
    @ViewBuilder let content: Content

    var body: some View {
        // Words and digits that change while something else moves never fade letter by letter.
        content.contentTransition(.identity).modifier(Tinted())
            .font(.inter(16))
            .foregroundStyle(Theme.body)
            .tint(Theme.title)
            .environment(props.app)
            .environment(props.app.player)
            .environment(props.app.shell)
            .environment(\.scenePhase, props.outside.phase)
            .environment(\.dynamicTypeSize, props.outside.type)
            .environment(\.legibilityWeight, props.outside.weight)
    }
}

/// Lets colours that follow the playing cover change calmly.
private struct Tinted: ViewModifier {
    @Environment(Player.self) private var player

    func body(content: Content) -> some View {
        content.animation(.easeInOut(duration: 0.6), value: player.palette)
    }
}

/// Holds the views of the bar and the player and lays them out at their full size, once. From then
/// on `StageView` moves their layers.
final class StageController: UIViewController {
    let props: StageProps
    private let shell: Shell
    private let player: Player
    private let stage: StageView
    private var facts: StageFacts?
    private var building: Task<Void, Never>?
    private var queued = false

    init(app: AppModel, props: StageProps) {
        (shell, player, self.props) = (app.shell, app.player, props)
        stage = StageView(shell: app.shell, player: app.player)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = stage
        stage.fitted = { [weak self] in self?.props.layout = $0 }
        host(Backdrop(), in: stage.backdrop, as: \.backdropHost)
        let props = props
        props.wave = { [weak stage] in stage?.waves = $0 }
        host(PaneSlot(props: props, mode: .lyrics), in: stage.lyrics, as: \.lyricsHost)
        host(PaneSlot(props: props, mode: .queue), in: stage.queue, as: \.queueHost)
        host(PaneSlot(props: props, mode: .comments), in: stage.comments, as: \.commentsHost)
        host(PlayerSource(), in: stage.content, as: \.source)
        host(PlayerHeading(props: props, beside: false), in: stage.content, as: \.large)
        host(PlayerHeading(props: props, beside: true), in: stage.content, as: \.small)
        host(PlayerCorners(), in: stage.content, as: \.corners)
        host(PlayerAids(), in: stage.content, as: \.aids)
        host(PlayerHeart(), in: stage.content, as: \.love)
        host(PlayerControls(props: props), in: stage.content, as: \.controls)
        host(PlayerWave(props: props), in: stage.content, as: \.wave)
        host(SongNames(songs: stage.train.songs), in: stage.train, as: \.names)
        host(PlayButton(), in: stage.row, as: \.play)
        host(BarHeart(), in: stage.row, as: \.heart)
        host(BarDevices(), in: stage.row, as: \.devices)
        shell.motion.drawer = stage
        player.turned = { [weak self] in self?.turned() }
        player.settled = { [weak stage] in
            stage?.turn.settle()
            stage?.cover.turn.settle()
        }
        player.hidden = { [shell] in shell.covered }
        turned()
        shell.draws = { [weak stage] in
            stage?.lyricsHost.setNeedsLayout()
            stage?.lyricsHost.layoutIfNeeded()
        }
    }

    /// Shows another song in the frame of the tap that brought it: the covers set off and the names in
    /// sight change. What nobody sees follows once that frame is out.
    private func turned() {
        let track = player.track
        if shell.travelling || !shell.covering {
            props.name(track)
            stage.turn.refresh()
        } else {
            let (place, view) = shell.mode == .cover ? (\StageProps.under, stage.large) : (\.beside, stage.small)
            if !Track.same(props[keyPath: place], track) {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.1
                view.layer.add(fade, forKey: "song")
            }
            props.name(track, at: place)
            afterFrame { [weak self] in
                guard let self else { return }
                props.name(player.track)
                stage.turn.refresh()
            }
        }
        stage.cover.turn.refresh()
    }

    private func host<V: View>(_ content: V, in place: UIView, as slot: ReferenceWritableKeyPath<StageView, UIView>) {
        let host = UIHostingController(rootView: Hosted(props: props) { content })
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        addChild(host)
        place.addSubview(host.view)
        host.didMove(toParent: self)
        stage[keyPath: slot] = host.view
    }

    fileprivate func update(_ next: StageFacts) {
        let last = facts
        guard next != last else { return }
        facts = next
        if last?.song != next.song || last?.picture !== next.picture || last?.film != next.film {
            stage.cover.turn.refresh()
        }
        stage.look = next.look
        stage.paired = !next.remote
        if last?.style != next.style || last?.tones != next.tones { stage.dress(next.style, in: next.tones) }
        shell.seat(song: next.song != nil, still: last == nil)
        shell.lend(away: next.away, still: last == nil)
        stage.devices.accessibilityElementsHidden = !next.away
        stage.show(
            tab: next.tab, palette: next.palette, covering: next.covering, mode: next.mode, travelling: next.travelling,
            still: last == nil)
        if last?.mode != next.mode {
            // Whoever asks for a pane before it could be built in peace gets it now.
            switch next.mode {
            case .cover: break
            case .lyrics: props.lyrics = true
            case .queue: props.queue = true
            case .comments: props.comments = true
            }
        }
        if next.mode == .queue { queued = true }
        if queued, next.mode != .queue, !next.travelling {
            queued = false
            props.visit += 1
        }
        if next.song != nil, !next.travelling { build() } else { building?.cancel() }
    }

    /// Builds the lyrics and the queue one after the other once nothing has moved for a while.
    private func build() {
        guard !props.lyrics || !props.queue else { return }
        building?.cancel()
        building = Task { [props] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            props.queue = true
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            props.lyrics = true
        }
    }
}

/// Lets fingers through wherever none of its views is.
class OpenView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let found = super.hitTest(point, with: event)
        return found === self ? nil : found
    }
}

/// Cuts the song in the bar to the round ends of what it lies in. Fingers reach a little further.
private final class WellView: OpenView {
    init() {
        super.init(frame: .zero)
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override func point(inside _: CGPoint, with _: UIEvent?) -> Bool { true }
}

/// The part of the stage that is the player, for a pull down anywhere on it and VoiceOver's escape.
private final class DeckView: UIView {
    var escape: () -> Void = {}

    override func accessibilityPerformEscape() -> Bool {
        escape()
        return true
    }
}

/// The lyrics, which reach down behind the controls. They answer fingers there only while the
/// controls are away.
private final class PageView: UIView {
    let fade = CAGradientLayer()
    /// How far down it answers.
    var reach: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        fade.colors = [0, 1, 1, 0].map { UIColor(white: 0, alpha: $0).cgColor }
        layer.mask = fade
    }

    required init?(coder: NSCoder) { nil }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && point.y < reach
    }
}

/// The room of the song in the bar. It begins with the bar, ends in front of the buttons and stands still
/// while songs move in it, so what does not fit goes softly out of sight and nothing is laid out on the
/// way. A finger that finds no song because they turn is its own.
private final class WordsView: UIView, UIGestureRecognizerDelegate {
    /// Called for a tap on songs that turn. One at rest is a button of its own.
    var tapped: () -> Void = {}
    let edge = CAGradientLayer()
    /// The width of the soft end, and how far in front of the buttons it is over.
    static let soft: CGFloat = 22
    static let gap: CGFloat = 2
    /// How long the other soft end is, which goes before a cover at rest.
    static let lead: CGFloat = 14

    init() {
        super.init(frame: .zero)
        edge.colors = [0, 1, 1, 0].map { UIColor(white: 0, alpha: $0).cgColor }
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        layer.mask = edge
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @objc private func tap() { tapped() }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { touch.view === self }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        edge.frame = bounds
    }

    /// Where the soft ends are for a song that begins at `left` and has buttons from `right` on.
    func ends(_ left: CGFloat, _ right: CGFloat) -> NSArray {
        let width = max(1, bounds.width)
        let end = min(width, right - Self.gap)
        return [left - Self.lead, left, end - Self.soft, end].map { NSNumber(value: $0 / width) } as NSArray
    }
}

/// Tells when fingers are on the player, without ever taking a touch from anything else.
private final class TouchWatch: UIGestureRecognizer {
    private let told: (Bool) -> Void
    private var fingers = Set<UITouch>()

    init(_ told: @escaping (Bool) -> Void) {
        self.told = told
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by _: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        fingers.formUnion(touches)
        told(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { left(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { left(touches) }

    private func left(_ touches: Set<UITouch>) {
        fingers.subtract(touches)
        if fingers.isEmpty { state = .failed }
    }

    override func reset() {
        super.reset()
        fingers = []
        told(false)
    }
}

/// The handle at the top of the player, which is a button for VoiceOver only.
private final class GrabberView: UIView {
    var press: () -> Void = {}

    override func accessibilityActivate() -> Bool {
        press()
        return true
    }
}

/// The layers of the bar and the player. Nothing here is laid out while they move. Every number of
/// a pose goes to a property of a finished layer, either at once or as an animation that Core
/// Animation runs without the app.
final class StageView: UIView, StageDrawer {
    /// How far above and below its cover the row of the song still answers a finger.
    private static let reach: CGFloat = 10

    let cover: CoverView
    /// Turns the song in the bar.
    private(set) lazy var turn: SongTurn = SongTurn(
        .turn, motion: shell.motion, player: player, width: { [weak self] in (self?.room ?? 0) + WordsView.lead - WordsView.gap },
        seen: { [weak self] in
            guard let self else { return false }
            let motion = shell.motion
            return motion.now(.open) <= 0 && motion.goal(.open) == 0 && motion.now(.song) > 0.5 && window != nil
        },
        draw: { [weak self] in
            guard let self else { return }
            train.show(turn, room: turn.hand == nil ? rest : turn.width - WordsView.lead + WordsView.gap, fading: $0)
        })
    let backdrop = UIView()
    let content = UIView()
    let lyrics: UIView
    let queue = UIView()
    let comments = UIView()
    let row = OpenView()
    private let well = WellView()
    private let words = WordsView()
    fileprivate let train: SongTrain
    var backdropHost = UIView()
    var lyricsHost = UIView()
    var queueHost = UIView()
    var commentsHost = UIView()
    var source = UIView()
    var large = UIView()
    var small = UIView()
    var corners = UIView()
    var aids = UIView()
    var love = UIView()
    var controls = UIView()
    var wave = UIView()
    /// Whether the waveform is drawn over the seek bar. While it is not, it must not take the fingers meant for that.
    var waves = false { didSet { wave.isUserInteractionEnabled = waves && controls.isUserInteractionEnabled } }
    var names = UIView() { didSet { train.names = names } }
    var play = UIView()
    var heart = UIView()
    var devices = UIView()
    /// Told when the stage has a new size.
    var fitted: (PlayerLayout) -> Void = { _ in }

    private let shell: Shell
    private let player: Player
    private let sink = CAGradientLayer()
    /// Holds the bar's glass, which is made anew for each look of the bar, in its place under all else.
    private let ground = UIView()
    private var pool: any BarGround = makeGround(.together)
    /// The hollow in the bar that the song lies in.
    private let field = CALayer()
    /// The pill behind the current tab, where the tabs have a piece of their own.
    private let pill = CALayer()
    /// The tabs again in the accent, cut to the pill, while `hole` cuts it out of the others. So a pill on
    /// its way colours whatever part of an icon it covers.
    private let lit = UIView()
    private let faces = TabID.allCases.map(TabFace.init)
    private let lens = CAShapeLayer()
    private let hole = CAShapeLayer()
    /// Draws them bent while the pill is lifted as a lens, where the tabs have one.
    private var bender: LensDrawing?
    /// The finger on the tabs that the lens follows.
    private var hold: LensHold?
    /// The poses the glass goes through. The system draws its shape in the app, so it cannot be
    /// handed to Core Animation like everything else.
    private var film: (poses: [StagePose], start: CFTimeInterval, rate: Double)?
    private var reel: CADisplayLink?
    private let deck = DeckView()
    private let grabber = GrabberView()
    private let page = PageView()
    private let tabs = OpenView()
    private let marks = TabID.allCases.map(TabMark.init)
    private var pans: [StagePan] = []

    var look = BarLook.together { didSet { if look != oldValue { pour() } } }
    /// Whether the menu stands beside the heart in every mode.
    var paired = false { didSet { if paired != oldValue { setNeedsLayout() } } }

    private var layout: PlayerLayout?
    /// What the player showed when it last stood open, or nil while it is closed.
    private var stands: PlayerMode?
    private var selected = TabID.home
    /// The tab that was open last in the piece the tabs share, which folds into the drop.
    private var resident = TabID.home
    private var palette = Palette.neutral
    /// Whether the bar is in the light theme.
    private var light = false
    private var channels: [Channel] = []
    /// The ones of the tabs on a piece of glass of their own. They are set frame by frame with the
    /// glass, which Core Animation would leave behind.
    private var led: [Channel] = []
    /// The pages the channels were last tied to, which may come later than the stage.
    private weak var wired: PagesView?
    /// The numbers everything stands at, or nil while anything but the controls moves.
    private var settled: StageNumbers?
    /// How far the player's top edge goes between its poses.
    private var travel: CGFloat = 1

    /// One property of a layer, or of several alike, and what a pose says about it.
    private struct Channel {
        let layers: [CALayer]
        let key: String
        /// Whether it jumps from frame to frame, for what cannot be blended.
        var steps = false
        let value: (StagePose) -> NSObject
    }

    init(shell: Shell, player: Player) {
        self.shell = shell
        self.player = player
        cover = CoverView(shell: shell, player: player)
        train = SongTrain(player: player)
        lyrics = page
        super.init(frame: .zero)
        sink.locations = (0...10).map { NSNumber(value: Double($0) / 10 * 0.74) }
        layer.addSublayer(sink)
        ground.isUserInteractionEnabled = false
        addSubview(ground)
        field.cornerCurve = .continuous
        layer.addSublayer(field)
        layer.addSublayer(pill)

        // The player lies on the dark light of its cover, whatever the pages are.
        deck.overrideUserInterfaceStyle = .dark
        deck.layer.cornerCurve = .continuous
        deck.escape = { shell.settle(open: false) }
        backdrop.isUserInteractionEnabled = false
        backdrop.accessibilityElementsHidden = true
        // Words and icons do not lie over each other, so they fade one by one without a picture of
        // the whole player being made first.
        content.layer.allowsGroupOpacity = false
        grabber.backgroundColor = UIColor(white: 1, alpha: 0.34)
        grabber.layer.cornerRadius = PlayerLayout.grabberSize.height / 2
        grabber.isAccessibilityElement = true
        grabber.accessibilityLabel = Words.devicesJamCodeClose
        grabber.accessibilityTraits = .button
        grabber.press = { shell.settle(open: false) }
        deck.addSubview(backdrop)
        deck.addSubview(content)
        content.addSubview(grabber)
        content.addSubview(lyrics)
        content.addSubview(queue)
        content.addSubview(comments)
        addSubview(deck)

        addSubview(row)
        row.addSubview(well)
        well.addSubview(words)
        words.addSubview(train)
        addSubview(cover)
        train.turns = { [weak self] in self?.lend($0) }
        words.tapped = { shell.settle(open: true) }
        for mark in marks {
            mark.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                shell.tapped(mark.tab, whole: look == .separate && mark.tab == .search)
            }, for: .touchUpInside)
            tabs.addSubview(mark)
        }
        addSubview(tabs)
        lit.isUserInteractionEnabled = false
        lit.accessibilityElementsHidden = true
        lit.isHidden = true
        lit.layer.mask = lens
        hole.fillRule = .evenOdd
        for face in faces { lit.addSubview(face) }
        addSubview(lit)
        pour()
        drags()
        update(covering: false, mode: .cover)
        addGestureRecognizer(TouchWatch { shell.touch($0) })
        shell.obstructed = { [weak self] in
            guard let self, let window else { return true }
            // Whatever lies over the player takes the finger there.
            let hit = window.hitTest(convert(CGPoint(x: bounds.midX, y: grabber.center.y + 24), to: window), with: nil)
            return hit.map { !$0.isDescendant(of: self) } ?? true
        }
        for name in [
            UIAccessibility.voiceOverStatusDidChangeNotification, UIAccessibility.switchControlStatusDidChangeNotification,
        ] {
            NotificationCenter.default.addObserver(self, selector: #selector(listened), name: name, object: nil)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Brings the controls back for VoiceOver and Switch Control.
    @objc private func listened() {
        if UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning { shell.step(aside: false) }
    }

    private func drags() {
        let (shell, motion) = (shell, shell.motion)
        let lift: (CGFloat) -> Void = { [weak self] in shell.drag(by: $0, travel: self?.travel ?? 1) }
        let drop: (CGFloat, CGFloat) -> Void = { [weak self] in shell.release(speed: $1, travel: self?.travel ?? 1) }
        pans = [
            StagePan(
                on: deck, way: { motion.now(.open) < 0.98 ? .caught : .down }, began: { shell.grab() }, moved: lift,
                ended: drop),
            StagePan(on: row, way: { .up }, began: { shell.grab() }, moved: lift, ended: drop),
            StagePan(
                on: row, way: { .sideways }, ready: { motion.now(.open) <= 0 },
                began: { [weak self] in self?.turn.take() }, moved: { [weak self] in self?.turn.pull($0) },
                ended: { [weak self] in self?.turn.letGo($0, speed: $1) }),
            StagePan(
                on: tabs, way: { .sideways }, ready: { [weak self] in self?.look != .separate && motion.now(.fold) < 0.1 },
                began: { [weak self] in self?.slide(by: 0) }, moved: { [weak self] in self?.slide(by: $0) },
                ended: { _, _ in }),
        ]
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
        press.minimumPressDuration = 0
        press.delegate = self
        tabs.addGestureRecognizer(press)
    }

    /// A finger on tabs that have a lens.
    private struct LensHold {
        let since = CACurrentMediaTime()
        /// The tab it came down on and the one it is on.
        let first: Int
        var near: Int
        /// Whether it has left the first one, which makes it more than a tap.
        var strayed = false
    }
    /// A quick tap leaves the lens up for this long, or it would be down before it got anywhere.
    private static let flight: TimeInterval = 0.24
    /// A finger that rests this long on the tab already open does not mean to go back to its first page.
    private static let tap: TimeInterval = 0.35

    /// Lifts the lens to a finger on the tabs and lets it follow. The tab it is let go over opens.
    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        guard let layout else { return }
        let motion = shell.motion
        let place = layout.bar(fold: 0, song: 1).place(at: press.location(in: self).x)
        let near = Int(place.rounded())
        switch press.state {
        case .began:
            hold = LensHold(first: near, near: near)
            let open = layout.bar(fold: 0, song: 1)
            bender?.take(look.row.map { (faces[$0.rawValue], open.icon($0, selected: false).centre) }, bar: open.drop)
            motion.spring([(.lens, place), (.lift, 1), (.apart, 0)], .lens.calm)
        case .changed:
            guard var next = hold else { return }
            if near != next.near { Haptic.tick() }
            next.near = near
            if near != next.first { next.strayed = true }
            hold = next
            // Until it has caught up with the finger it goes on in its spring.
            if motion.runs(.lens) { motion.spring([(.lens, place)], .finish.calm) } else { motion.set(.lens, to: place) }
        case .ended:
            guard let held = hold else { return }
            settle(on: near)
            let tapped = !held.strayed && CACurrentMediaTime() - held.since < Self.tap
            let target = look.row[near]
            if tapped { shell.tapped(target) } else { shell.slid(to: target, silent: held.strayed) }
        case .cancelled, .failed: settle(on: resident.rawValue, apart: selected == .search)
        default: break
        }
    }

    /// Lets go of the lens, which comes down over a tab. It goes altogether if the search stays open, `apart`.
    private func settle(on place: Int, apart: Bool = false) {
        guard let since = hold?.since else { return }
        hold = nil
        shell.motion.spring([(.lens, CGFloat(place)), (.apart, apart ? 1 : 0)], .lens.calm)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, Self.flight - (CACurrentMediaTime() - since))))
            guard let self, hold == nil else { return }
            shell.motion.spring([(.lift, 0)], .lens.calm)
        }
    }

    /// The width of the song in the bar from its cover to the buttons, as the bar stands now.
    private var room: CGFloat { layout.map { room(in: $0.bar(fold: shell.motion.goal(.fold), song: 1, away: shell.motion.goal(.away))) } ?? 0 }

    /// What the names have of it. They keep the room of the open bar until it is folded all the way, and that of the
    /// button for the devices until it is there, or they would be laid out again on every step.
    private var rest: CGFloat {
        func there(_ name: StageNumbers.Name) -> CGFloat { shell.motion.goal(name) < 1 || shell.motion.runs(name) ? 0 : 1 }
        return layout.map { room(in: $0.bar(fold: there(.fold), song: 1, away: there(.away))) } ?? 0
    }

    /// Gives the names less room once the bar is folded or has one more button, and gives it back as soon as that changes.
    private func fitNames() {
        if turn.hand == nil, layout != nil { train.fit(room: rest) }
    }

    private func room(in bar: BarGeometry) -> CGFloat { bar.tail - bar.row.minX }

    /// Hides the player's cover while the bar draws covers of its own. An opening player takes it back.
    private func lend(_ away: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.isHidden = away && shell.motion.goal(.open) == 0 && shell.motion.now(.open) <= 0
        CATransaction.commit()
    }

    /// Shows the tab under a finger that slides along the bar.
    private func slide(by _: CGFloat) {
        guard let layout, let pan = tabs.gestureRecognizers?.first else { return }
        let bar = layout.bar(fold: 0, song: shell.motion.goal(.song))
        shell.slid(to: bar.tab(at: pan.location(in: self).x))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let next = PlayerLayout(
            size: bounds.size, safeTop: safeAreaInsets.top, safeBottom: safeAreaInsets.bottom, look: look, paired: paired)
        guard next.size.width > 0, next != layout else { return }
        layout = next
        fitted(next)
        arrange(next)
        shell.motion.redraw()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    private func arrange(_ layout: PlayerLayout) {
        let size = layout.size
        let whole = CGRect(origin: .zero, size: size)
        travel = layout.bar(fold: 0, song: 1).main.minY
        sink.frame = CGRect(x: 0, y: travel - 32, width: size.width, height: size.height - travel + 32)
        for view in [ground, backdrop, content, backdropHost, tabs, lit] { view.frame = whole }
        for shape in [lens, hole] { shape.frame = whole }
        grabber.bounds.size = PlayerLayout.grabberSize
        grabber.center = CGPoint(x: size.width / 2, y: layout.grabber)
        let (aid, edge) = (PlayerLayout.aid, PlayerLayout.aidMargin)
        corners.frame = CGRect(x: edge, y: layout.source - 7, width: size.width - edge * 2, height: aid)
        source.frame = corners.frame.insetBy(dx: aid + 4, dy: 0)
        for (view, host, frame) in [
            (lyrics, lyricsHost, layout.page), (queue, queueHost, layout.pane), (comments, commentsHost, layout.pane),
        ] {
            view.frame = frame
            host.frame = CGRect(origin: .zero, size: frame.size)
        }
        page.fade.frame = page.bounds
        large.frame = PlayerHeading.frame(layout, beside: false)
        small.frame = PlayerHeading.frame(layout, beside: true)
        for view in [aids, love] { view.frame = CGRect(x: size.width - edge - aid, y: 0, width: aid, height: aid) }
        controls.frame = PlayerControls.frame(layout)
        wave.frame = layout.wave
        cover.bounds = CGRect(origin: .zero, size: layout.cover.size)
        cover.fit(side: layout.cover.width, width: size.width, travel: travel)
        let open = layout.bar(fold: 0, song: 1)
        let high = open.art + Self.reach * 2
        train.fit(open)
        row.bounds = CGRect(x: 0, y: 0, width: size.width, height: high)
        for (view, middle) in [(play, open.play), (heart, open.heart), (devices, open.devices)] {
            view.frame = CGRect(x: middle - open.button / 2, y: 0, width: open.button, height: high)
        }
        // The buttons of a folded slab stand further to the right than those of the open one.
        let tail = max(open.tail, layout.bar(fold: 1, song: 1).tail)
        words.frame = CGRect(x: 0, y: 0, width: tail - WordsView.gap, height: high)
        train.bounds = CGRect(x: 0, y: 0, width: room(in: open), height: high)
        names.frame = train.bounds
        turn.refresh()
        for mark in marks {
            mark.bounds = CGRect(x: 0, y: 0, width: open.step, height: 56)
            let round = mark.tab == .search ? open.search : nil
            if let round { mark.bounds.size = round.size }
            mark.below = look == .separate && round == nil ? 14 : 0
        }
        wire()
    }

    /// Ties every moving property to the pose.
    private func wire() {
        guard let layout else { return }
        wired = shell.motion.pages
        settled = nil
        func number(_ layers: [CALayer], _ key: String, _ value: @escaping (StagePose) -> CGFloat) -> Channel {
            Channel(layers: layers, key: key) { NSNumber(value: value($0)) }
        }
        func point(_ layer: CALayer, _ value: @escaping (StagePose) -> CGPoint) -> Channel {
            Channel(layers: [layer], key: "position") { NSValue(cgPoint: value($0)) }
        }
        let side = layout.cover.width
        let (big, little) = (large.frame, small.frame)
        let last = layout.size.width - PlayerLayout.aidMargin - PlayerLayout.aid / 2
        let (pane, sheet, controls) = (layout.pane, layout.page, controls.frame)
        let high = row.bounds.height
        /// The well as the row counts, whose middle is at `row`.
        func well(_ pose: StagePose) -> CGRect { pose.well.offsetBy(dx: 0, dy: high / 2 - pose.row.y) }
        channels = [
            number([sink], "opacity") { $0.sink },
            Channel(layers: [deck.layer], key: "bounds") {
                NSValue(cgRect: CGRect(x: $0.slab.minX, y: 0, width: $0.slab.width, height: $0.slab.height))
            },
            point(deck.layer) { CGPoint(x: $0.slab.midX, y: $0.slab.midY) },
            number([deck.layer], "cornerRadius") { min($0.radius, $0.slab.height / 2) },
            number([backdrop.layer], "opacity") { $0.backdrop },
            number([content.layer], "opacity") { $0.content },
            number([source.layer, corners.layer], "opacity") { $0.source },
            number([grabber.layer], "opacity") { $0.grabber },
            point(large.layer) { CGPoint(x: big.midX + $0.large.shift.x, y: big.midY + $0.large.shift.y) },
            number([large.layer], "opacity") { $0.large.light },
            point(small.layer) { CGPoint(x: little.midX + $0.small.shift.x, y: little.midY + $0.small.shift.y) },
            number([small.layer], "opacity") { $0.small.light },
            number([aids.layer], "position.y") { $0.aids.y },
            number([aids.layer], "opacity") { $0.menu },
            point(love.layer) { CGPoint(x: last + $0.aids.x, y: $0.aids.y) },
            number([lyrics.layer], "opacity") { $0.lyrics.light },
            number([lyrics.layer], "position.y") { sheet.midY + $0.lyrics.y },
            Channel(layers: [page.fade], key: "locations") { $0.fade.map { NSNumber(value: $0) } as NSArray },
            number([self.controls.layer], "opacity") { $0.controls.light },
            number([self.controls.layer], "position.y") { controls.midY + $0.controls.y },
            number([queue.layer], "opacity") { $0.queue.light },
            number([queue.layer], "position.y") { pane.midY + $0.queue.y },
            number([comments.layer], "opacity") { $0.comments.light },
            number([comments.layer], "position.y") { pane.midY + $0.comments.y },
            number([wave.layer], "opacity") { $0.comments.light * $0.controls.light },
            Channel(layers: [field], key: "bounds") { NSValue(cgRect: CGRect(origin: .zero, size: $0.field.size)) },
            point(field) { CGPoint(x: $0.field.midX, y: $0.field.midY) },
            number([field], "cornerRadius") { min($0.radius, $0.field.height / 2) },
            number([field], "opacity") { $0.fieldLight },
            point(row.layer) { $0.row },
            Channel(layers: [self.well.layer], key: "bounds") { NSValue(cgRect: well($0)) },
            point(self.well.layer) { CGPoint(x: well($0).midX, y: well($0).midY) },
            number([self.well.layer], "cornerRadius") { min($0.radius, $0.well.height / 2) },
            number([play.layer], "position.x") { $0.play },
            number([heart.layer], "position.x") { $0.heart },
            number([heart.layer], "opacity") { $0.heartLight },
            number([devices.layer], "position.x") { $0.devices },
            number([devices.layer], "opacity") { $0.devicesLight },
            number([row.layer], "opacity") { $0.rowLight },
            number([train.layer], "position.x") { $0.names + $0.turn },
            Channel(layers: [words.edge], key: "locations") { [words] in words.ends($0.names, $0.tail) },
            point(cover.layer) { CGPoint(x: $0.cover.midX, y: $0.cover.midY) },
            number([cover.layer], "transform.scale") { max(0.01, $0.cover.width / side) },
            number([cover.layer], "opacity") { $0.coverLight },
            number(cover.pictures, "cornerRadius") { $0.coverRadius * side / max(1, $0.cover.width) },
            // The outline stays as thick as elsewhere while the cover is drawn smaller.
            number(cover.pictures, "borderWidth") { Theme.rim * side / max(1, $0.cover.width) },
            number(cover.shades, "shadowOpacity") { $0.shadow.light },
            number(cover.shades, "shadowRadius") { $0.shadow.radius },
            Channel(layers: cover.shades, key: "shadowOffset") {
                NSValue(cgSize: CGSize(width: 0, height: $0.shadow.drop))
            },
            number([cover.strips], "position.x") { side / 2 + $0.slide },
        ]
        var row = [
            Channel(layers: [pill], key: "bounds") { NSValue(cgRect: CGRect(origin: .zero, size: $0.pill.size)) },
            point(pill) { CGPoint(x: $0.pill.midX, y: $0.pill.midY) },
            number([pill], "cornerRadius") { $0.pill.height / 2 },
            number([pill], "opacity") { $0.pillLight },
            Channel(layers: [lens], key: "path", steps: true) { StageView.boxed($0.lens) },
            Channel(layers: [hole], key: "path", steps: true) { StageView.boxed($0.hole) },
            number(look.row.flatMap { [marks[$0.rawValue].face, faces[$0.rawValue]] }.map(\.caption.layer), "opacity") { $0.captions },
        ]
        for (index, pair) in zip(marks, faces).enumerated() {
            let layers = [pair.0.layer, pair.1.layer]
            row += layers.map { layer in point(layer) { $0.tabs[index].centre } }
            row += [
                number(layers, "transform.scale") { $0.tabs[index].scale },
                number(layers, "opacity") { $0.tabs[index].light },
            ]
        }
        led = look == .separate ? row : []
        if led.isEmpty { channels += row }
        if let pages = shell.motion.pages {
            channels += [
                number([pages.layer], "sublayerTransform.scale") {
                    UIAccessibility.isReduceMotionEnabled ? 1 : 1 - 0.05 * $0.depth
                },
                number([pages.shade.layer], "opacity") { 0.55 * $0.depth },
                number([pages.corners], "opacity") { min(1, $0.depth * 12) },
            ]
        }
    }

    /// A path as Core Animation's untyped setters take it.
    private static func boxed(_ path: CGPath) -> NSObject { unsafeBitCast(path, to: NSObject.self) }

    func place(_ numbers: StageNumbers) {
        // Wherever the stage comes to rest, the playing cover is told whether it may move now.
        cover.refresh()
        if yields([numbers], from: 0, rate: 1) { return }
        settled = numbers
        fitNames()
        draw([numbers]) { pose, _ in
            cut()
            flow(pose[0])
            for channel in channels {
                let value = channel.value(pose[0])
                for layer in channel.layers {
                    layer.removeAnimation(forKey: channel.key)
                    layer.setValue(value, forKeyPath: channel.key)
                }
            }
        }
    }

    /// Moves the controls and the end of the lyrics alone where nothing else of the stage does, which is
    /// the case under a finger that scrolls. To work out the whole stage would cost it a frame.
    private func yields(_ numbers: [StageNumbers], from start: CFTimeInterval, rate: Double) -> Bool {
        guard let layout, let settled, wired === shell.motion.pages, let last = numbers.last,
            numbers.allSatisfy({ $0.matches(settled) })
        else { return false }
        let ways = numbers.map { $0[.aside] }
        let poses = ways.map { StagePose.controls(aside: $0) }
        let middle = PlayerControls.frame(layout).midY
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        run(controls.layer, "opacity", poses.map { NSNumber(value: $0.light) }, from: start, rate: rate)
        run(controls.layer, "position.y", poses.map { NSNumber(value: middle + $0.y) }, from: start, rate: rate)
        let light = StagePose.light(settled[.comments])
        run(wave.layer, "opacity", poses.map { NSNumber(value: $0.light * light) }, from: start, rate: rate)
        run(
            page.fade, "locations", ways.map { StagePose.fade(aside: $0, layout).map { NSNumber(value: $0) } as NSArray },
            from: start, rate: rate)
        CATransaction.commit()
        reaches(aside: last[.aside], layout)
        return true
    }

    /// Lets fingers through to the lyrics where the controls have gone.
    private func reaches(aside: CGFloat, _ layout: PlayerLayout) {
        let away = aside > 0.5
        controls.isUserInteractionEnabled = !away
        wave.isUserInteractionEnabled = !away && waves
        page.reach = away ? layout.page.height : layout.pane.height
    }

    /// Takes one property of a layer through `values`, or puts it at the last of them if they are all alike.
    private func run(
        _ layer: CALayer, _ key: String, _ values: [NSObject], steps: Bool = false, from start: CFTimeInterval, rate: Double
    ) {
        let last = values[values.count - 1]
        layer.removeAnimation(forKey: key)
        layer.setValue(last, forKeyPath: key)
        guard values.contains(where: { !$0.isEqual(last) }) else { return }
        let run = CAKeyframeAnimation(keyPath: key)
        run.values = values
        run.calculationMode = steps ? .discrete : .linear
        run.beginTime = layer.convertTime(start, from: nil)
        run.duration = Double(values.count - 1) / rate
        run.fillMode = .backwards
        run.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        layer.add(run, forKey: key)
    }

    func play(_ numbers: [StageNumbers], from start: CFTimeInterval, rate: Double) {
        if yields(numbers, from: start, rate: rate) { return }
        settled = nil
        fitNames()
        draw(numbers) { poses, layout in
            roll(poses, from: start, rate: rate)
            for channel in channels {
                let values = poses.map(channel.value)
                for layer in channel.layers {
                    run(layer, channel.key, values, steps: channel.steps, from: start, rate: rate)
                }
            }
        }
    }

    private static func makeGround(_ look: BarLook) -> any BarGround {
        if #available(iOS 26, *) { return LiquidBar(look) }
        return BlurredBar()
    }

    /// Makes the glass of the bar as it looks now, and gives the tabs their pill where they have one.
    private func pour() {
        cut()
        pool.removeFromSuperview()
        bender?.removeFromSuperview()
        pool = Self.makeGround(look)
        pool.tint(palette, still: true)
        ground.addSubview(pool)
        bender = Glazing.liquid && look == .separate ? LensDrawing() : nil
        if let bender { insertSubview(bender, aboveSubview: lit) }
        lit.isHidden = look != .separate
        tabs.layer.mask = look == .separate ? hole : nil
        paint(still: true)
        setNeedsLayout()
    }

    /// Puts the bar in the light or the dark of the pages. The glass changes by itself, and what is painted
    /// on layers does not.
    func dress(_ style: UIUserInterfaceStyle, in tones: Tones) {
        overrideUserInterfaceStyle = style
        light = style == .light
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let page = worn(tones.background)
        sink.colors = (0...10).map { step in
            let t = CGFloat(step) / 10
            return page.withAlphaComponent((light ? Glass.lightSink : Glass.sink) * t * t * (3 - 2 * t)).cgColor
        }
        field.backgroundColor = UIColor(white: 0, alpha: light ? Glass.lightHollow : Glass.hollow).cgColor
        pill.backgroundColor = UIColor(white: 0, alpha: light ? Glass.lightPill : Glass.pill).cgColor
        CATransaction.commit()
        paint(still: true)
    }

    /// A colour as it is on the bar, for a layer that cannot tell light from dark.
    private func worn(_ colour: Color) -> UIColor {
        UIColor(colour).resolvedColor(with: UITraitCollection(userInterfaceStyle: light ? .light : .dark))
    }

    /// Colours the tabs. Those with a pill leave the accent to the ones in it.
    private func paint(still: Bool) {
        let (plain, accent) = (worn(Theme.ink).withAlphaComponent(0.8), worn(palette.accent))
        for mark in marks {
            let pilled = look == .separate && mark.tab != .search
            mark.show(on: mark.tab == selected, in: mark.tab == selected && !pilled ? accent : plain, still: still)
        }
        for face in faces { face.paint(accent, still: still) }
    }

    /// Puts the glass where `pose` has it, with all that has to stay on it. What a lifted lens shows
    /// of the tabs takes the place of the ones that lie flat.
    private func flow(_ pose: StagePose) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        pool.shape(pose)
        train.follow(room: pose.tail - pose.names)
        for channel in led {
            let value = channel.value(pose)
            for layer in channel.layers {
                layer.removeAnimation(forKey: channel.key)
                layer.setValue(value, forKeyPath: channel.key)
            }
        }
        guard let bender else { return }
        let bent = pose.bends && bender.show(pill: pose.pill, swell: pose.swell, lift: pose.lift)
        if bender.isHidden == bent { bender.isHidden = !bent }
        if lit.isHidden != bent { lit.isHidden = bent }
    }

    /// Takes the glass through `poses` in step with the layers around it.
    private func roll(_ poses: [StagePose], from start: CFTimeInterval, rate: Double) {
        cut()
        guard let first = poses.first else { return }
        flow(first)
        film = (poses, start, rate)
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        reel = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let film else { return cut() }
        let at = max(0, Int(((link.targetTimestamp - film.start) * film.rate).rounded()))
        flow(film.poses[min(at, film.poses.count - 1)])
        if at >= film.poses.count - 1 { cut() }
    }

    /// Ends the way of the glass where it is.
    private func cut() {
        reel?.invalidate()
        (reel, film) = (nil, nil)
    }

    /// Works out the poses, readies what depends on where the stage goes, and hands them on.
    private func draw(_ numbers: [StageNumbers], _ apply: ([StagePose], PlayerLayout) -> Void) {
        guard let layout, let last = numbers.last else { return }
        if wired !== shell.motion.pages { wire() }
        let poses = numbers.map { StagePose($0, layout: layout, selected: look.row.contains(selected) ? selected : resident) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let opens = numbers.map { $0[.open] }
        let (low, high) = (opens.min() ?? 0, opens.max() ?? 0)
        if high > 0, cover.isHidden { cover.isHidden = false }
        // At rest over the whole screen the player's corners are the phone's own.
        deck.clipsToBounds = high > 0 && (low < 1 || layout.safeTop <= 30)
        let hidden = low >= 1
        if let pages = shell.motion.pages, pages.isHidden != hidden { pages.isHidden = hidden }
        // A page that is only given more room is still under the finger and must stay live.
        let first = numbers[0]
        let moves = [.open, .corner, .lyrics, .queue, .comments].contains { first[$0] != last[$0] }
        flatten(moves || shell.travelling)
        apply(poses, layout)
        CATransaction.commit()
        let there = last[.open] >= 1
        deck.isUserInteractionEnabled = last[.open] > 0
        cover.isUserInteractionEnabled = there
        reaches(aside: last[.aside], layout)
        row.isUserInteractionEnabled = !there
        tabs.isUserInteractionEnabled = !there
    }

    /// Makes one picture of the lyrics and of the queue while they move. Their blurs and the fades at
    /// their ends would be drawn anew for every frame otherwise.
    private func flatten(_ flat: Bool) {
        for pane in [lyrics, queue] where pane.layer.shouldRasterize != flat {
            pane.layer.rasterizationScale = window?.screen.scale ?? 3
            pane.layer.shouldRasterize = flat
        }
    }

    func show(tab: TabID, palette: Palette, covering: Bool, mode: PlayerMode, travelling: Bool, still: Bool) {
        let moved = tab != selected
        selected = tab
        if BarLook.separate.row.contains(tab) { resident = tab }
        self.palette = palette
        paint(still: still)
        pool.tint(palette, still: still)
        update(covering: covering, mode: mode)
        if !travelling {
            flatten(false)
            stand(covering ? mode : nil)
        }
        // Only the open player's own cover moves, and only once it has come to rest in the middle.
        cover.refresh()
        let (place, apart) = (CGFloat(resident.rawValue), CGFloat(tab == .search ? 1 : 0))
        if still {
            shell.motion.set(.lens, to: place)
            shell.motion.set(.apart, to: apart)
        } else if hold == nil, shell.motion.goal(.lens) != place || shell.motion.goal(.apart) != apart {
            // A pill that was away grows in its new place.
            if shell.motion.now(.apart) >= 1 { shell.motion.set(.lens, to: place) }
            shell.motion.spring([(.lens, place), (.apart, apart)], apart == 1 ? .small.calm : .lens.calm)
        } else if moved {
            shell.motion.redraw()
        }
    }

    /// Tells the panes where they are once the player stands open or shows another one. A layer that moves
    /// tells SwiftUI nothing, and VoiceOver would look for the rows where the closed player is, below the
    /// screen. A view that moves does tell it, so each goes a point away and back.
    private func stand(_ mode: PlayerMode?) {
        guard mode != stands else { return }
        stands = mode
        guard mode != nil else { return }
        for host in [lyricsHost, queueHost, commentsHost] {
            let place = host.center
            host.center.y += 1
            host.center = place
        }
    }

    private func update(covering: Bool, mode: PlayerMode) {
        // It goes back and forth between the bar and the player, and shows a plate where a song has no cover.
        cover.overrideUserInterfaceStyle = covering ? .dark : .unspecified
        deck.accessibilityElementsHidden = !covering
        row.accessibilityElementsHidden = covering
        tabs.accessibilityElementsHidden = covering
        for view in [source, corners] { view.accessibilityElementsHidden = mode != .cover }
        large.accessibilityElementsHidden = mode != .cover
        small.accessibilityElementsHidden = mode == .cover
        aids.accessibilityElementsHidden = mode == .cover && !paired
        lyrics.accessibilityElementsHidden = mode != .lyrics
        queue.accessibilityElementsHidden = mode != .queue
        for view in [comments, wave] { view.accessibilityElementsHidden = mode != .comments }
        // A list that fades away no longer answers, so the player under it can be pulled.
        lyrics.isUserInteractionEnabled = mode == .lyrics
        queue.isUserInteractionEnabled = mode == .queue
        comments.isUserInteractionEnabled = mode == .comments
        for view in [source, corners] { view.isUserInteractionEnabled = mode == .cover }
        aids.isUserInteractionEnabled = mode != .cover || paired
    }

    /// Finds what a finger is on. The layers of a moving player are where it goes, so a finger on its
    /// way is measured against where it is drawn, and catches it as a whole.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let layout else { return nil }
        let motion = shell.motion
        let open = motion.now(.open)
        let bar = layout.bar(fold: motion.now(.fold), song: motion.now(.song))
        let slab = bar.slab(open: open)
        if motion.runs(.open), open > 0.02, open < 0.9 || motion.goal(.open) < 1 {
            return slab.contains(point) ? deck : nil
        }
        let found = super.hitTest(point, with: event)
        if let found, found !== self { return found }
        return bar.ground > 0.5 && slab.contains(point) || (bar.fold > 0.5 || look == .separate) && bar.drop.contains(point)
            || bar.search?.contains(point) == true ? self : nil
    }
}

extension StageView: UIGestureRecognizerDelegate {
    /// Leaves the tabs of a folded bar, and of one without a lens, to their own buttons.
    func gestureRecognizer(_ press: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        look == .separate && press.numberOfTouches == 0 && (touch.view as? TabMark)?.tab != .search && shell.motion.goal(.fold) < 0.1 && shell.motion.now(.open) <= 0
    }
}

@MainActor
private protocol BarGround: UIView {
    func shape(_ pose: StagePose)
    func tint(_ palette: Palette, still: Bool)
}

/// One blur behind all three pieces so their overlap stays the same colour as the rest of the bar.
private final class BlurredBar: UIVisualEffectView, BarGround {
    private let outline = CALayer()
    private let bar = CAShapeLayer()
    private let drop = CAShapeLayer()
    private let search = CAShapeLayer()
    private let paint = UIView()

    init() {
        super.init(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        paint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(paint)
        for piece in [bar, drop, search] { outline.addSublayer(piece) }
        layer.mask = outline
    }

    required init?(coder: NSCoder) { nil }

    func shape(_ pose: StagePose) {
        isHidden = pose.glassLight <= 0 && pose.beadLight <= 0
        guard !isHidden else { return }
        // Keep the blur close to the visible pieces. The paths stay in the stage's coordinates.
        var region = pose.slab
        if pose.beadLight > 0 {
            region = region.union(pose.bead)
            if !pose.searchBead.isEmpty { region = region.union(pose.searchBead) }
        }
        region = region.integral
        if frame != region {
            frame = region
            paint.frame = contentView.bounds
            outline.bounds = region
            outline.position = CGPoint(x: region.width / 2, y: region.height / 2)
        }
        bar.path = pose.outline
        bar.opacity = Float(pose.glassLight)
        drop.path = CGPath.slab(pose.bead, radius: pose.bead.height / 2)
        drop.opacity = Float(pose.beadLight)
        search.path = pose.searchBead.isEmpty ? nil : CGPath(ellipseIn: pose.searchBead, transform: nil)
        search.opacity = drop.opacity
    }

    func tint(_ palette: Palette, still: Bool) {
        let colour = palette.glass
        guard paint.backgroundColor != colour else { return }
        UIView.animate(withDuration: still ? 0 : 0.6, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.paint.backgroundColor = colour
        }
    }
}

/// The bar and its drop as the system's glass. They share a container, so the drop comes off the bar the way
/// the system's own glass parts. The lens over the tabs lies on them and is no part of it, or it would
/// flow into the bar.
@available(iOS 26, *)
private final class LiquidBar: UIView, BarGround {
    private let pool = UIVisualEffectView()
    private let bar = UIVisualEffectView()
    private let drop = UIVisualEffectView()
    private let search = UIVisualEffectView()
    private let lens = UIVisualEffectView(effect: UIGlassEffect(style: .clear))
    private var painted: Palette?

    init(_ look: BarLook) {
        super.init(frame: .zero)
        let container = UIGlassContainerEffect()
        // Less than what lies between the two in the folded bar, and between the song and tabs that have
        // swollen under the lens.
        container.spacing = look == .separate ? 5 : 7
        pool.effect = container
        isUserInteractionEnabled = false
        for piece in [drop, search, bar] { pool.contentView.addSubview(piece) }
        for layer in [pool, lens] { addSubview(layer) }
        lens.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        guard let superview else { return }
        frame = superview.bounds
        pool.frame = bounds
        for view in [self, pool] { view.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
    }

    func shape(_ pose: StagePose) {
        UIView.performWithoutAnimation {
            put(bar, at: pose.glass, radius: pose.glassRadius, light: pose.glassLight)
            put(drop, at: pose.bead, radius: pose.bead.height / 2, light: pose.beadLight)
            put(search, at: pose.searchBead, radius: pose.searchBead.height / 2, light: pose.searchBead.isEmpty ? 0 : pose.beadLight)
            put(lens, at: pose.pill, radius: pose.pill.height / 2, light: pose.bends ? min(1, pose.lift * 2.5) : 0)
        }
    }

    private func put(_ piece: UIVisualEffectView, at place: CGRect, radius: CGFloat, light: CGFloat) {
        let hidden = light <= 0
        if piece.isHidden != hidden { piece.isHidden = hidden }
        guard !hidden else { return }
        if piece.alpha != light { piece.alpha = light }
        if piece.frame != place { piece.frame = place }
        let corners = UICornerConfiguration.uniformCorners(radius: .fixed(min(radius, place.height / 2)))
        if piece.cornerConfiguration != corners { piece.cornerConfiguration = corners }
    }

    func tint(_ palette: Palette, still: Bool) {
        guard painted != palette else { return }
        painted = palette
        UIView.animate(withDuration: still ? 0 : 0.6, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            // Both have the same paint, or the drop would show inside the bar it comes off.
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = palette.glass
            for piece in [self.bar, self.drop, self.search] { piece.effect = effect }
        }
    }
}

/// How the bar's glass is painted.
private enum Glass {
    /// How much of the theme's accent is in the black of the paint.
    static let colour: CGFloat = 0.10
    /// How much white is in it, which keeps the bar's edge in sight over a black page.
    static let light: CGFloat = 0.02
    /// How strong the paint is. The glass is dark by itself.
    static let opacity: CGFloat = Glazing.liquid ? 0.30 : 0.60
    /// How dark the black that pages sink into behind the bar gets. More would hide what the glass bends.
    static let sink: CGFloat = Glazing.liquid ? 0.25 : 0.50
    /// How much black is in the hollow of the song.
    static let hollow: CGFloat = 0.28
    /// The same in the pill behind the current tab.
    static let pill: CGFloat = 0.42
    /// The same three on a bar in the light theme, whose paint is white.
    static let lightSink: CGFloat = 0.5
    static let lightHollow: CGFloat = 0.06
    static let lightPill: CGFloat = 0.08
}

extension Palette {
    fileprivate var glass: UIColor {
        let accent = UIColor(accent)
        return UIColor { traits in
            var (red, green, blue, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
            accent.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            let base = traits.userInterfaceStyle == .light ? 1 - Glass.colour : Glass.light
            let parts = [red, green, blue].map { $0 * Glass.colour + base }
            return UIColor(red: parts[0], green: parts[1], blue: parts[2], alpha: Glass.opacity)
        }
    }
}

/// One of the four places of the app in the bar. The one that is open is drawn in the accent, and
/// the folded bar keeps only that one, in the drop on the left.
private final class TabMark: UIControl {
    let tab: TabID
    let face: TabFace
    /// How far under its bounds it still answers a finger, for the caption there.
    var below: CGFloat = 0

    init(tab: TabID) {
        self.tab = tab
        face = TabFace(tab: tab)
        super.init(frame: .zero)
        addSubview(face)
        isAccessibilityElement = true
        accessibilityLabel = tab.title
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        face.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: -below, right: 0)).contains(point)
    }

    func show(on: Bool, in colour: UIColor, still: Bool) {
        accessibilityTraits = on ? [.button, .selected] : .button
        face.paint(colour, still: still)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(
                withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.65, initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.face.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity
                self.face.alpha = self.isHighlighted ? 0.75 : 1
            }
        }
    }
}

/// The three songs the bar has names for. The one in the middle plays, and its neighbours are there while
/// they turn.
@MainActor
@Observable
final class BarSongs {
    fileprivate(set) var before: Track?
    fileprivate(set) var middle: Track?
    fileprivate(set) var after: Track?
    /// How far one is from the next.
    fileprivate(set) var step: CGFloat = 1
    /// The side of a cover.
    fileprivate(set) var art: CGFloat = 40
    /// From the cover to the names.
    fileprivate(set) var gap: CGFloat = 12
    /// Whether the names are set small, for the low piece the song has to itself.
    fileprivate(set) var small = false
    /// The room the names are laid out for.
    fileprivate(set) var room: CGFloat = 0
    /// The room the bar has for them in this frame, which is less while an open bar folds.
    fileprivate(set) var now = CGFloat.infinity
    /// Whether the songs move, which takes the end of a name away from where the bar fades it out.
    fileprivate(set) var turning = false
}

/// The song in the bar with its neighbours to both sides, covers and names. At rest its cover is the
/// player's own, which lies over the bar, and that one gives way while the song turns.
private final class SongTrain: OpenView {
    let songs = BarSongs()
    var names = UIView()
    private let player: Player
    private let sheets = [CoverSheet(), CoverSheet(), CoverSheet()]
    private let covers = UIView()
    /// Told when the bar's own covers come and go.
    var turns: (Bool) -> Void = { _ in }

    init(player: Player) {
        self.player = player
        super.init(frame: .zero)
        layer.anchorPoint = .zero
        covers.isUserInteractionEnabled = false
        covers.isHidden = true
        for sheet in sheets {
            covers.addSubview(sheet)
        }
        addSubview(covers)
    }

    required init?(coder: NSCoder) { nil }

    /// Takes the measures of the cover in the bar.
    func fit(_ bar: BarGeometry) {
        for sheet in sheets { sheet.picture.layer.cornerRadius = bar.artRadius }
        if songs.art != bar.art { songs.art = bar.art }
        if songs.gap != bar.artGap { songs.gap = bar.artGap }
        if songs.small != (bar.look == .separate) { songs.small = bar.look == .separate }
    }

    /// Gives the names their room.
    func fit(room: CGFloat) {
        if songs.room != room { songs.room = room }
    }

    /// Tells the badge behind a long name how much room the bar has in this frame.
    func follow(room: CGFloat) {
        if songs.now != room { songs.now = room }
    }

    /// Lets the names blend into what they change to next.
    private func soften() {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.2
        names.layer.add(fade, forKey: "song")
    }

    func show(_ turn: SongTurn, room: CGFloat, fading: Bool) {
        let tracks = [turn.hand?.before, turn.middle, turn.hand?.after]
        if fading, turn.hand == nil, songs.middle != nil, !Track.same(songs.middle, turn.middle) { soften() }
        let moving = turn.hand != nil
        if songs.turning != moving { songs.turning = moving }
        if moving {
            for (index, sheet) in sheets.enumerated() {
                sheet.frame = CGRect(
                    x: turn.width * CGFloat(index - 1), y: (bounds.height - songs.art) / 2, width: songs.art,
                    height: songs.art)
                let playing = Track.same(tracks[index], player.track)
                sheet.show(tracks[index], of: player, image: playing ? player.artwork : nil)
            }
            if songs.step != turn.width { songs.step = turn.width }
        }
        if songs.room != room { songs.room = room }
        for (place, track) in zip([\BarSongs.before, \.middle, \.after], tracks) where songs[keyPath: place] != track {
            songs[keyPath: place] = track
        }
        covers.isHidden = !moving
        turns(moving)
    }
}

/// The names in the bar beside their covers. A tap or a pull up opens the player.
private struct SongNames: View {
    let songs: BarSongs

    @Environment(Shell.self) private var shell

    /// From the left of a cover to the names.
    private var lead: CGFloat { songs.art + songs.gap }

    var body: some View {
        Button {
            shell.settle(open: true)
        } label: {
            names(songs.middle, runs: !shell.covering && !shell.travelling)
                .overlay(alignment: .leading) {
                    if songs.before != nil { names(songs.before).offset(x: -songs.step).accessibilityHidden(true) }
                }
                .overlay(alignment: .leading) {
                    if songs.after != nil { names(songs.after).offset(x: songs.step).accessibilityHidden(true) }
                }
                .padding(.leading, lead)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Words.openPlayer)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// They end where the bar begins to fade them out. What has no room goes on under that fade, which is
    /// the same while the bar folds and after it.
    private func names(_ track: Track?, runs: Bool = false) -> some View {
        let (title, artists) = (track?.name ?? "", track?.artists ?? "")
        let name = Text(title).type(songs.small ? .footnoteSemi : .subheadSemi).foregroundStyle(Theme.title)
        return VStack(alignment: .leading, spacing: songs.small ? -1 : 0) {
            if track?.explicit == true {
                if title.readsFromRight {
                    HStack(spacing: BadgePlace.gap) {
                        name.runsPast(title, while: runs)
                        ExplicitBadge(size: BadgePlace.side)
                    }
                    .modifier(NameRoom(songs: songs, back: true))
                } else {
                    BadgedName(songs: songs, name: title, letters: name, runs: runs)
                        .modifier(NameRoom(songs: songs, back: false))
                }
            } else {
                name.runsPast(title, while: runs, over: WordsView.soft, fades: songs.turning)
                    .modifier(NameRoom(songs: songs, back: title.readsFromRight))
            }
            Text(artists).type(songs.small ? .caption1 : .footnote).foregroundStyle(Theme.ink.opacity(0.7))
                .runsPast(artists, while: runs, over: WordsView.soft, fades: songs.turning)
                .modifier(NameRoom(songs: songs, back: artists.readsFromRight))
        }
    }
}

/// Gives a line of the bar its room. One that reads from the right begins where the room ends, so it is laid out
/// anew in each frame while the bar folds.
private struct NameRoom: ViewModifier {
    let songs: BarSongs
    let back: Bool

    func body(content: Content) -> some View {
        let room = back ? min(songs.now, songs.room) : songs.room
        content.frame(width: songs.span(in: room), alignment: .leading)
    }
}

extension BarSongs {
    /// What the names have of a room that begins with the cover and ends at the buttons.
    fileprivate func span(in room: CGFloat) -> CGFloat {
        max(0, room - art - gap - WordsView.soft - WordsView.gap)
    }
}

/// The name of a song in the bar with the badge behind it. Both are laid out for the room of the open bar
/// while it folds, and the badge and the fade in front of it are drawn where the bar ends in each frame.
private struct BadgedName<Letters: View>: View {
    let songs: BarSongs
    let name: String
    let letters: Letters
    let runs: Bool

    /// The width of the whole name.
    @State private var whole = CGFloat.infinity

    var body: some View {
        HStack(spacing: BadgePlace.gap) {
            letters.runsPast(name, while: runs, fades: false)
                .background {
                    letters.lineLimit(1).fixedSize().hidden()
                        .onGeometryChange(for: CGFloat.self, of: \.size.width) { whole = $0 }
                }
                .modifier(BadgeFade(songs: songs, whole: whole))
            ExplicitBadge(size: BadgePlace.side).modifier(BadgeSlide(songs: songs, whole: whole))
        }
    }
}

private enum BadgePlace {
    static let gap: CGFloat = 6
    static let side: CGFloat = 13

    /// Where a name of the width `whole` ends in front of its badge in such a room.
    @MainActor static func end(of whole: CGFloat, in room: CGFloat, _ songs: BarSongs) -> CGFloat {
        min(whole, max(0, songs.span(in: room) - gap - side))
    }
}

/// Fades a name out in front of its badge where the bar has no room for all of it.
private struct BadgeFade: ViewModifier {
    let songs: BarSongs
    let whole: CGFloat

    private static let soft: CGFloat = 20
    /// How far letters may reach out of their line.
    private static let reach: CGFloat = 8

    func body(content: Content) -> some View {
        let end = BadgePlace.end(of: whole, in: min(songs.now, songs.room), songs)
        let hidden = whole - end
        let soft = min(Self.soft, hidden, end)
        content.mask(alignment: .leading) {
            HStack(spacing: 0) {
                Color.black.frame(width: end - soft + Self.reach + (hidden > 0 ? 0 : Self.reach))
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: soft)
            }
            .padding(.vertical, -Self.reach)
            .offset(x: -Self.reach)
        }
    }
}

/// Keeps the badge at the end of its name while the bar has less room than the name was laid out for.
private struct BadgeSlide: ViewModifier {
    let songs: BarSongs
    let whole: CGFloat

    func body(content: Content) -> some View {
        let end = BadgePlace.end(of: whole, in: min(songs.now, songs.room), songs)
        content.transformEffect(
            CGAffineTransform(translationX: end - BadgePlace.end(of: whole, in: songs.room, songs), y: 0))
    }
}

private struct PlayButton: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player

    var body: some View {
        let holds = app.listening.holds
        Button {
            Haptic.tap()
            player.toggle()
        } label: {
            PlayGlyph(playing: player.wantsPlay, size: 25).modifier(BarKey())
        }
        .buttonStyle(PressStyle(scale: 0.8))
        .opacity(holds ? 0.35 : 1)
        .disabled(holds)
        .accessibilityLabel(player.wantsPlay ? Words.playPause : Words.commonPlay)
    }
}

/// The heart of the playing song. It is faint for a song that the shown account cannot keep.
private struct BarHeart: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player

    var body: some View {
        let track = player.track
        let able = track.map(app.canLike) ?? false
        HeartButton(on: track.map(app.isLiked) ?? false, size: 23) {
            if let track { app.toggleLike(track) }
        }
        .frame(height: 44)
        .opacity(able ? 1 : 0.35)
        .disabled(!able)
    }
}

/// The way to Sonora Remote while the music plays on another device. The stage shows it only then.
private struct BarDevices: View {
    @Environment(Player.self) private var player

    var body: some View {
        RemoteButton(tint: player.palette.accent).frame(height: 44)
    }
}

/// Gives a button beside the song all the width it has in the bar.
private struct BarKey: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(Rectangle())
    }
}

/// Play and pause in one place, the one shrinking away as the other grows in.
struct PlayGlyph: View {
    let playing: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Icon("pause-filled", size: size)
                .scaleEffect(playing ? 1 : 0.5)
                .opacity(playing ? 1 : 0)
            Icon("play-filled", size: size)
                .scaleEffect(playing ? 0.5 : 1)
                .opacity(playing ? 0 : 1)
        }
        .foregroundStyle(Theme.ink)
        .animation(.spring(duration: 0.28, bounce: 0.3), value: playing)
    }
}
