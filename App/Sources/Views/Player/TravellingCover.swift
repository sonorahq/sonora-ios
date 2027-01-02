import SwiftUI
import UIKit

/// The playing cover on its way between the bar, the middle of the player and its corner. In the
/// middle it turns like a page: a swipe brings the next or the last song's cover in beside it. The
/// picture always has the size of the large cover, and the stage scales, rounds and shades it.
final class CoverView: UIView {
    private let shell: Shell
    private let player: Player
    private let strip = UIView()
    private let before = CoverSheet()
    private let middle = CoverSheet()
    private let after = CoverSheet()
    private var pans: [StagePan] = []

    /// The width of the screen, which is how far a turned cover goes.
    private var width: CGFloat = 1
    /// How far the player's top edge goes on its way down.
    private var travel: CGFloat = 1

    private(set) lazy var turn: SongTurn = SongTurn(
        .slide, motion: shell.motion, player: player, width: { [weak self] in self?.width ?? 1 },
        seen: { [weak self] in self?.atRest ?? false }, draw: { [weak self] in self?.show(fading: $0) })

    /// Whether the open player has come to rest in the middle with its cover in sight, which is
    /// when the covers turn and the playing one's frames may move. Read from the stage's numbers,
    /// as the turn reads them, so that no notice of a journey's end is waited for.
    private var atRest: Bool {
        let motion = shell.motion
        return motion.now(.open) > 0.98 && motion.goal(.open) == 1 && motion.now(.corner) < 0.02
            && motion.goal(.corner) == 0 && window != nil
    }

    init(shell: Shell, player: Player) {
        self.shell = shell
        self.player = player
        super.init(frame: .zero)
        accessibilityElementsHidden = true
        addSubview(strip)
        for sheet in [before, after, middle] { strip.addSubview(sheet) }
        let motion = shell.motion
        pans = [
            StagePan(
                on: self, way: { .sideways },
                ready: { motion.now(.open) > 0.98 && motion.now(.corner) < 0.02 },
                began: { [weak self] in self?.turn.take() },
                moved: { [weak self] in self?.turn.pull($0) },
                ended: { [weak self] in self?.turn.letGo($0, speed: $1) }),
            StagePan(
                on: self, way: { .down }, began: { shell.grab() },
                moved: { [weak self] in shell.drag(by: $0, travel: self?.travel ?? 1) },
                ended: { [weak self] in shell.release(speed: $1, travel: self?.travel ?? 1) }),
        ]
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { nil }

    var strips: CALayer { strip.layer }
    /// The layers that carry the shadows, and the ones that cut the pictures round.
    var shades: [CALayer] { [before, middle, after].map(\.layer) }
    var pictures: [CALayer] { [before, middle, after].map(\.picture.layer) }

    /// Fits the covers to a screen of `width` points.
    func fit(side: CGFloat, width: CGFloat, travel: CGFloat) {
        self.width = width
        self.travel = travel
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        strip.bounds = square
        strip.center.y = side / 2
        for (sheet, place) in [(before, -width), (middle, 0), (after, width)] {
            sheet.frame = square.offsetBy(dx: place, dy: 0)
        }
    }

    /// Brings the playing cover in line with where the player stands now. Its frames play only while
    /// the player has come to rest in the middle with this song on it; the neighbours that turn in
    /// beside it and the cover in the closed bar keep their still. The stage calls this whenever it
    /// is placed or shown, so a cover that comes to rest late is still told.
    func refresh() {
        show(fading: false)
    }

    private func show(fading: Bool) {
        let track = turn.middle
        let playing = Track.same(track, player.track)
        let moving = atRest && playing
        // Nobody sees it change while the bar shows covers of its own.
        middle.show(
            track, of: player, image: playing ? player.artwork : nil, fading: fading && !isHidden,
            replacing: true, playing: moving)
        before.show(turn.hand?.before, of: player)
        after.show(turn.hand?.after, of: player)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A cover that only now has a window can begin.
        if window != nil { refresh() }
    }

    @objc private func tapped() {
        if shell.mode != .cover { shell.show(shell.mode) }
    }
}

/// One cover, its small picture until the large one is there, or a note for a song without any.
/// Where it is the open player's own cover and a Subsonic original moves, its frames play over the
/// still, which comes back when they stop.
final class CoverSheet: UIView {
    let picture = UIImageView()
    private let note = UIImageView(image: IconBook.picture("music", size: 120))
    private var key: String?
    private var address: String?
    private var load: Task<Void, Never>?
    /// The still drawn last, which comes back when the frames stop.
    private var still: UIImage?
    /// The frames of the original behind the still, where that one moves.
    private let film = CoverFilm()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = true
        layer.shadowColor = UIColor.black.cgColor
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerCurve = .continuous
        picture.layer.borderWidth = Theme.rim
        // A cover of a thousand pixels is drawn a tenth as large in the bar.
        picture.layer.minificationFilter = .trilinear
        note.tintColor = UIColor(Theme.faint)
        addSubview(picture)
        picture.addSubview(note)
        film.picture = picture
        film.onChange = { [weak self] moving in self?.settle(moving) }
        rim()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (sheet: CoverSheet, _) in
            sheet.rim()
        }
    }

    /// Gives the outline the colour of the surrounding, which a layer does not follow by itself.
    private func rim() {
        picture.layer.borderColor = UIColor(Theme.outline).resolvedColor(with: traitCollection).cgColor
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        note.bounds.size = CGSize(width: bounds.width * 0.36, height: bounds.width * 0.36)
        note.center = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Radius.hero).cgPath
    }

    /// Shows the cover of `track`, `image` where that is already here. Another song may fade in.
    /// `replacing` says this is the open player's own cover, the one that may move, and `playing`
    /// that it is in sight and playing on this phone. Every other cover keeps its still.
    func show(
        _ track: Track?, of player: Player, image: UIImage? = nil, fading: Bool = false,
        replacing: Bool = false, playing: Bool = false
    ) {
        let store = ImageStore.shared
        let large = track.flatMap(player.large)
        let changes = key != track?.key
        let still = image ?? store.ready(large) ?? (address == large && !changes ? self.still : nil)
            ?? store.ready(track?.cover)
        if changes, fading, !isHidden, track != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            picture.layer.add(fade, forKey: "song")
        }
        key = track?.key
        isHidden = track == nil
        draw(still)
        // The frames sit over the still and only when the open player shows them moving.
        let original = replacing ? player.movingOriginal(track) : nil
        film.play(original, visible: replacing && playing && window != nil)
        guard address != large || changes else { return }
        address = large
        load?.cancel()
        guard large != nil, store.ready(large) == nil else { return }
        load = Task { [weak self] in
            let loaded = await store.image(for: large)
            if !Task.isCancelled, let loaded { self?.draw(loaded) }
        }
    }

    /// Draws the still of the cover, under the frames where they move. The frames already on the
    /// picture stay until they stop.
    private func draw(_ image: UIImage?) {
        still = image
        picture.backgroundColor = image == nil && !film.moving ? UIColor(Theme.surface) : nil
        note.isHidden = film.moving || image != nil
        if !film.moving, picture.image !== image { picture.image = image }
    }

    /// Told when the frames have gone up over the still and when they stop. The still is put back
    /// the moment they stop, so a cover that goes out of sight never keeps the last frame on show.
    private func settle(_ moving: Bool) {
        if moving {
            picture.backgroundColor = nil
            note.isHidden = true
            return
        }
        if picture.image !== still { picture.image = still }
        picture.backgroundColor = still == nil ? UIColor(Theme.surface) : nil
        note.isHidden = still != nil
    }
}

/// A drag on a view of the stage, with the same manners toward lists and other drags as `AxisPan`.
@MainActor
final class StagePan: NSObject {
    private final class Guard: AxisPan.Coordinator {
        var current: () -> AxisPan.Way = { .down }
        var ready: () -> Bool = { true }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard ready() else { return false }
            way = current()
            return super.gestureRecognizerShouldBegin(recognizer)
        }
    }

    private let rules = Guard()
    private let began: () -> Void
    private let moved: (CGFloat) -> Void
    private let ended: (CGFloat, CGFloat) -> Void

    init(
        on view: UIView, way: @escaping () -> AxisPan.Way, ready: @escaping () -> Bool = { true },
        began: @escaping () -> Void = {}, moved: @escaping (CGFloat) -> Void,
        ended: @escaping (_ distance: CGFloat, _ speed: CGFloat) -> Void
    ) {
        (self.began, self.moved, self.ended) = (began, moved, ended)
        super.init()
        rules.current = way
        rules.way = way()
        rules.ready = ready
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = rules
        view.addGestureRecognizer(pan)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let across = rules.way == .sideways || rules.way == .left
        let (offset, speed) = (pan.translation(in: nil), pan.velocity(in: nil))
        let (distance, pace) = across ? (offset.x, speed.x) : (offset.y, speed.y)
        switch pan.state {
        case .began:
            rules.take(pan)
            began()
        case .changed: moved(distance - rules.start)
        case .ended: ended(distance, pace)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
