import SwiftUI

/// A square cover that fills whatever width it is given. Shows a quiet placeholder until the
/// picture loads, and for a row that has none.
struct Cover: View {
    let address: String?
    /// A smaller copy of the same picture, which shows until the one at `address` is here.
    var stand: String?
    /// The picture itself where the caller has it, for when the store no longer does.
    var held: UIImage?
    var radius: CGFloat = Radius.thumb
    var icon = "music"
    var round = false
    /// Whether the cover may move where its account is Subsonic's and the original behind the sized
    /// copy has frames. A still otherwise.
    var moves = false

    /// What was loaded and for which address, so a view that is given another cover never shows
    /// the last one under the new name.
    @State private var loaded: (address: String?, image: UIImage?) = (nil, nil)
    @State private var attempt = 0

    private struct Ask: Equatable {
        let address: String?
        let attempt: Int
    }

    var body: some View {
        let own = loaded.address == address ? loaded.image : nil
        let picture = own ?? ImageStore.shared.ready(address) ?? held ?? ImageStore.shared.ready(stand)
        Theme.surface
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    GeometryReader { box in
                        Icon(icon, size: min(40, box.size.width * 0.36))
                            .foregroundStyle(Theme.ink.opacity(0.22))
                            .frame(width: box.size.width, height: box.size.height)
                    }
                }
            }
            .overlay {
                // The frames of the original play over the still where it has more than one.
                if let film = moves ? CoverMotion.original(address) : nil {
                    MovingCover(address: film).allowsHitTesting(false)
                }
            }
            .clipShape(round ? AnyShape(Circle()) : AnyShape(.smooth(radius)))
            .outlined(radius: radius, round: round)
            .onReceive(NotificationCenter.default.publisher(for: ImageStore.hopeful).receive(on: RunLoop.main)) { _ in
                if address != nil, loaded.address == address, loaded.image == nil { attempt += 1 }
            }
            .task(id: Ask(address: address, attempt: attempt)) {
                // A page that is opened again has its covers still.
                if loaded.address == address, loaded.image != nil { return }
                if let ready = ImageStore.shared.ready(address) {
                    loaded = (address, ready)
                    return
                }
                let image = await ImageStore.shared.image(for: address)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { loaded = (address, image) }
            }
            .accessibilityHidden(true)
    }
}

/// Plays the original behind a Subsonic cover over the still a `Cover` shows, where the original
/// moves. A cover that does not move leaves the view empty, so the still shows through untouched.
private struct MovingCover: UIViewRepresentable {
    let address: String

    func makeCoordinator() -> CoverFilm { CoverFilm() }

    func makeUIView(context: Context) -> FilmBox {
        let view = FilmBox()
        let film = context.coordinator
        film.picture = view.picture
        film.onChange = { [weak view] moving in
            // Once the frames stop, the still underneath shows again.
            if !moving, view?.picture.image != nil { view?.picture.image = nil }
        }
        film.play(address, visible: true)
        return view
    }

    func updateUIView(_: FilmBox, context: Context) {
        context.coordinator.play(address, visible: true)
    }

    static func dismantleUIView(_: FilmBox, coordinator: CoverFilm) {
        coordinator.play(nil, visible: false)
    }
}

/// Holds the picture the frames are drawn on inside whatever square the cover gives it. A bare
/// picture view would be sized by the picture itself, which for a cover is as many points wide as
/// the file has pixels, and the square would show its middle only.
private final class FilmBox: UIView {
    let picture = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .clear
        isUserInteractionEnabled = false
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.backgroundColor = .clear
        picture.isUserInteractionEnabled = false
        addSubview(picture)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }

    override func sizeThatFits(_ size: CGSize) -> CGSize { size }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
    }
}

extension View {
    /// Draws the thin outline of a cover just inside its edge.
    func outlined(radius: CGFloat, round: Bool = false) -> some View {
        overlay {
            if round {
                Circle().strokeBorder(Theme.outline, lineWidth: Theme.rim)
            } else {
                RoundedRectangle.smooth(radius).strokeBorder(Theme.outline, lineWidth: Theme.rim)
            }
        }
    }
}

/// The small "E" the desktop app puts beside an explicit title.
struct ExplicitBadge: View {
    var size: CGFloat = 13

    var body: some View {
        Icon("explicit", size: size * 0.7)
            .foregroundStyle(Theme.ink.opacity(0.58))
            .frame(width: size, height: size)
            .background(Theme.ink.opacity(0.13), in: .smooth(4))
            .accessibilityElement()
            .accessibilityLabel(Words.songExplicit)
    }
}

/// The desktop app's mark of the playing song. Its bars breathe while the song plays and stand
/// still while it is paused.
struct PlayingMark: View {
    let playing: Bool
    /// Whether the song is still on its way.
    var loading = false
    var size: CGFloat = 22

    @Environment(\.unseen) private var unseen

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || unseen)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, box in
                // Lucide's audio-lines: where each bar stands and its half height at rest.
                let bars: [(CGFloat, CGFloat, CGFloat)] = [
                    (2, 11.5, 1.5), (6, 11.5, 5.5), (10, 12, 9), (14, 11.5, 3.5), (18, 11.5, 6.5), (22, 11.5, 1.5),
                ]
                let unit = box.width / 24
                for (index, bar) in bars.enumerated() {
                    let wave = playing ? 0.72 + 0.28 * sin(time * (5.2 + Double(index % 3)) + Double(index) * 1.7) : 1
                    let half = bar.2 * wave
                    var line = Path()
                    line.move(to: CGPoint(x: bar.0 * unit, y: (bar.1 - half) * unit))
                    line.addLine(to: CGPoint(x: bar.0 * unit, y: (bar.1 + half) * unit))
                    context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 2.2 * unit, lineCap: .round))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(playing ? Words.settingsGroupPlaying : loading ? Words.settingsTypefaceLoading : Words.paused)
    }
}

extension View {
    /// Dims a small cover under the mark of what plays.
    func playingVeil(_ current: Bool, size: CGFloat = 22) -> some View {
        overlay {
            if current {
                ZStack {
                    RoundedRectangle.smooth(Radius.thumb).fill(.black.opacity(0.52))
                    LiveMark(size: size).foregroundStyle(.white)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: current)
    }
}

/// The mark of the playing song as the player stands, so only the mark follows the player.
private struct LiveMark: View {
    let size: CGFloat

    @Environment(Player.self) private var player

    var body: some View { PlayingMark(playing: player.isPlaying, loading: player.wantsPlay, size: size) }
}

/// A short message that drops in over the page and leaves by itself.
struct ToastHost: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if let toast = app.toast {
                let action = app.toastAction
                HStack(spacing: 14) {
                    Text(toast)
                        .foregroundStyle(Theme.title)
                        .multilineTextAlignment(action == nil ? .center : .leading)
                    if let action {
                        Button {
                            Haptic.tap()
                            action.run()
                            app.toast = nil
                        } label: {
                            Text(action.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(app.player.palette.accent)
                                .fixedSize()
                                .contentShape(Rectangle().inset(by: -14))
                        }
                        .buttonStyle(PressStyle(scale: 0.94))
                    }
                }
                    .type(.footnoteMedium)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .ground(in: Capsule(), fill: Theme.slab)
                    .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                    .padding(.horizontal, 24)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { app.toast = nil }
                    .task(id: app.toastSerial) {
                        AccessibilityNotification.Announcement(toast).post()
                        // One with a button takes longer to act on than to read.
                        try? await Task.sleep(for: .seconds(action == nil ? 3.5 : 6))
                        if !Task.isCancelled { app.toast = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.2), value: app.toast)
    }
}

/// A few words in the middle of an otherwise empty page, with something to do about it.
struct Notice: View {
    let icon: String
    let title: String
    var action: (label: String, run: () -> Void)?

    /// How far under a page's title or buttons a notice stands.
    static let drop: CGFloat = 100

    var body: some View {
        VStack(spacing: 0) {
            Icon(icon, size: 34, weight: 1.6).foregroundStyle(Theme.muted).padding(.bottom, 14)
            Text(title).type(.headline).foregroundStyle(Theme.title)
            if let action {
                Button(action: action.run) {
                    Text(action.label)
                        .type(.subheadMedium)
                        .foregroundStyle(Theme.title)
                        .padding(.horizontal, 20)
                        .frame(height: 44)
                        .ground(in: Capsule(), fill: Theme.ink.opacity(0.11))
                }
                .buttonStyle(GroundPress())
                .padding(.top, 18)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 48)
        .frame(maxWidth: .infinity)
    }
}

/// Three dots that breathe, while a page waits for its data.
struct Waiting: View {
    var color = Theme.ink

    @Environment(\.unseen) private var unseen

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: unseen)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 7) {
                ForEach(0..<3) { index in
                    Circle()
                        .fill(color.opacity(0.28 + 0.3 * (0.5 + 0.5 * sin(time * 4.4 - Double(index) * 0.9))))
                        .frame(width: 7, height: 7)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60)
        .accessibilityElement()
        .accessibilityLabel(Words.settingsTypefaceLoading)
    }
}

/// What a page shows while it waits, and when its data did not come.
struct LoadView<Value, Wait: View, Content: View>: View {
    let load: Load<Value>
    var retry: (() -> Void)?
    /// Stands in for the content, in its measures, while it is on its way.
    @ViewBuilder var waiting: () -> Wait
    @ViewBuilder var content: (Value) -> Content

    @Environment(\.card) private var card
    @Environment(\.holdsContent) private var holds

    var body: some View {
        let load = holds ? .loading : self.load
        ZStack(alignment: .top) {
            switch load {
            case .loading:
                Ghosts(content: waiting).transition(.opacity)
            case .failed(let reason):
                Notice(
                    icon: reason == CoreError.unreachable ? "wifi-off" : "circle-alert",
                    title: reason ?? Words.troubleNotLoaded, action: retry.map { (Words.troubleRetry, $0) }
                )
                .padding(.top, Notice.drop)
                .transition(.opacity)
            case .loaded(let value):
                content(value).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.25), value: load.stage)
        .onChange(of: load.stage, initial: true) { _, stage in card?.keeps = stage == 1 }
        .modifier(OnReturn(waits: load.offline) { retry?() })
    }
}

private struct HoldsContentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a `LoadView` goes on waiting with data at hand, since its page is still opening and
    /// rows would cost the motion frames.
    var holdsContent: Bool {
        get { self[HoldsContentKey.self] }
        set { self[HoldsContentKey.self] = newValue }
    }
}

/// Runs something once the phone has a network again, for a page that failed without one. A page of
/// an account that is out of reach loads when the account is back.
struct OnReturn: ViewModifier {
    let waits: Bool
    let run: () -> Void

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.onChange(of: app.downloads.returns) {
            if waits, app.active?.away != true { run() }
        }
    }
}

extension Load {
    /// Which of the three it is, so a change of data alone does not count as a change of stage.
    var stage: Int {
        switch self {
        case .loading: 0
        case .loaded: 1
        case .failed: 2
        }
    }

    /// Whether it is still on its way.
    var waits: Bool { stage == 0 }

    /// Whether it failed for want of a network.
    var offline: Bool {
        if case .failed(let reason) = self { return reason == CoreError.unreachable }
        return false
    }

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }
}
