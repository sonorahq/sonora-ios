import SwiftUI
import UIKit

/// The cover, the lyrics and the queue in one capsule, as on the desktop. The one on show carries a
/// pill, which goes to a finger that touches the capsule and stays under it until it lifts. The comments
/// join them for a song whose service keeps some, and the session while the listener is in one.
struct ModeCapsule: View {
    @Environment(AppModel.self) private var app
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var still

    /// A finger on the capsule.
    private struct Hold {
        /// Where the finger is, counted from the left of the first button.
        var finger: CGFloat
        let start: CGFloat
        let since = Date.now
        /// Whether it has left the button it came down on, which makes it more than a tap.
        var strayed = false
    }

    @State private var hold: Hold?
    /// Whether the pill is up, as it is under a finger and on its way to another button.
    @State private var lifted = false

    /// The width of one button, how far each is from the next, and the room at the ends.
    private static let button: CGFloat = 44
    private static let step: CGFloat = 48
    private static let end: CGFloat = 4
    /// A quick tap leaves the pill up for this long, or it would be down before it got anywhere.
    private static let flight: TimeInterval = 0.24
    /// A finger that rests this long on the button already on show does not mean to turn it off.
    private static let tap: TimeInterval = 0.35

    var body: some View {
        let near = hold.map { index(at: $0.finger) } ?? place
        HStack(spacing: Self.step - Self.button) {
            HStack(spacing: Self.step - Self.button) {
                ForEach(Array(modes.enumerated()), id: \.element) { index, mode in face(mode, on: index == near) }
            }
            .contentShape(Rectangle())
            .gesture(TouchHold(began: touch, moved: follow, ended: pick, cancelled: release))
            if app.listening.current != nil {
                company(.session, Words.session)
            } else if app.jams.state.jam != nil {
                company(.jam, Words.devicesSpotifyJams)
            }
        }
        .drowses()
        .padding(.horizontal, Self.end)
        .background(alignment: .leading) {
            ModeLens(lift: lifted && !still && Glazing.liquid ? 1 : 0)
                .frame(width: Self.button, height: 38)
                .offset(x: Self.end + centre - Self.button / 2)
                .animation(glide, value: centre)
                .animation(lifted ? .spring(duration: 0.22, bounce: 0.2) : .spring(duration: 0.36, bounce: 0.3), value: lifted)
        }
        // The lens is no part of what lies on the glass, which cuts that off at its own edge.
        .background { Color.clear.ground(in: Capsule(), fill: .white.opacity(0.11)) }
        .animation(.smooth(duration: 0.3), value: modes.count)
        .scaleEffect(hold != nil && !still && Glazing.liquid ? 1.05 : 1)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: hold != nil)
    }

    /// The comments stay while they are on show, for a song whose service keeps none between two that have some.
    private var modes: [PlayerMode] {
        let talks = player.track.map { app.features(of: $0).comments } == true
        return (player.look.on ? [.cover, .lyrics, .queue] : [.cover, .queue])
            + (talks || shell.mode == .comments ? [.comments] : [])
    }

    /// Which button is the one on show, counted from the left.
    private var place: Int { modes.firstIndex(of: shell.mode) ?? 0 }

    /// The middle of the pill, counted from the left of the first button.
    private var centre: CGFloat {
        let middle = Self.button / 2
        guard let hold else { return middle + Self.step * CGFloat(place) }
        return min(middle + Self.step * CGFloat(modes.count - 1), max(middle, hold.finger))
    }

    private var glide: Animation {
        if still { return .easeOut(duration: 0.2) }
        return hold == nil ? .spring(duration: 0.42, bounce: 0.22) : .spring(duration: 0.22, bounce: 0.1)
    }

    private func index(at finger: CGFloat) -> Int {
        min(modes.count - 1, max(0, Int((finger + (Self.step - Self.button) / 2) / Self.step)))
    }

    private func touch(_ finger: CGFloat) {
        hold = Hold(finger: finger, start: finger)
        lifted = true
    }

    private func follow(_ finger: CGFloat) {
        guard var next = hold else { return }
        // A finger that sets off downwards takes the whole player along.
        guard shell.grabbed == nil else { return release() }
        if index(at: finger) != index(at: next.finger) { Haptic.tick() }
        next.finger = finger
        if index(at: finger) != index(at: next.start) { next.strayed = true }
        hold = next
    }

    private func pick() {
        guard let hold else { return }
        let target = modes[index(at: hold.finger)]
        let tapped = !hold.strayed && Date.now.timeIntervalSince(hold.since) < Self.tap
        if shell.grabbed == nil, tapped || target != shell.mode { shell.show(target, silent: hold.strayed) }
        release()
    }

    /// Lets the pill go to the button on show and settle there.
    private func release() {
        guard let since = hold?.since else { return }
        hold = nil
        Task {
            try? await Task.sleep(for: .seconds(max(0, Self.flight - Date.now.timeIntervalSince(since))))
            if hold == nil { lifted = false }
        }
    }

    /// The way to the session or the Jam, there while the listener is in one.
    private func company(_ sheet: AppSheet, _ title: String) -> some View {
        Button {
            app.sheet = sheet
        } label: {
            Icon("users-round-collaboration", size: 18)
                .foregroundStyle(player.sleeve.accent)
                .frame(width: Self.button, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .accessibilityLabel(title)
        .transition(.opacity)
    }

    private func face(_ mode: PlayerMode, on: Bool) -> some View {
        let (icon, label) =
            switch mode {
            case .cover: ("disc-3", Words.fullscreenArtwork)
            case .lyrics: ("mic-vocal", Words.lyricsTitle)
            case .queue: ("list-music", Words.queueTitle)
            case .comments: ("message-circle", Words.commentsTitle)
            }
        return Icon(icon, size: 18)
            .foregroundStyle(.white.opacity(on ? 1 : 0.74))
            .animation(.easeOut(duration: 0.15), value: on)
            .frame(width: Self.button, height: 46)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(shell.mode == mode ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { shell.show(mode) }
    }
}

/// The pill of the switch. In Liquid Glass it swells into a clear lens as it is lifted, the way the
/// system's own tab bars pick a tab, and at rest it is plain. The icons lie over it, since the lens would
/// blur them.
private struct ModeLens: View, Animatable {
    /// 0 is at rest and 1 lifted. The spring goes a little past both.
    var lift: CGFloat

    nonisolated var animatableData: CGFloat {
        get { lift }
        set { lift = newValue }
    }

    var body: some View {
        Capsule().fill(.white.opacity(0.22 * (1 - 0.7 * min(1, max(0, lift)))))
            .background {
                if #available(iOS 26, *) {
                    Color.clear.glassEffect(lift > 0.01 ? .clear : .identity, in: Capsule())
                        .opacity(min(1, max(0, lift * 2.5)))
                }
            }
            .scaleEffect(x: 1 + 0.42 * lift, y: 1 + 0.34 * lift)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A finger from the moment it comes down until it lifts, wherever it goes meanwhile. The drags around
/// it may start all the same, and whoever listens has to give way to them. The numbers say how far from
/// the left of the view the finger is.
private struct TouchHold: UIGestureRecognizerRepresentable {
    var began: (CGFloat) -> Void
    var moved: (CGFloat) -> Void
    var ended: () -> Void
    /// The system took the finger away.
    var cancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        switch press.state {
        case .began: began(context.converter.localLocation.x)
        case .changed: moved(context.converter.localLocation.x)
        case .ended: ended()
        case .cancelled, .failed: cancelled()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            recognizer.numberOfTouches == 0
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { other.delegate is AxisPan.Coordinator }
    }
}
