import SwiftUI

/// The three dots of a long silence. The first springs up and spits the other two out, the sung
/// light crosses them as it crosses a word, a slow breath runs along the row, and just before the
/// next line they breathe out to nothing. The motion and its figures are the desktop app's.
struct PauseDots: View {
    let from: Double
    let to: Double
    let mirrored: Bool
    /// Whether they are there already, with no need to come in.
    @State private var settled: Bool

    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var came = Date()

    init(from: Double, to: Double, mirrored: Bool, settled: Bool) {
        (self.from, self.to, self.mirrored) = (from, to, mirrored)
        _settled = State(initialValue: settled)
    }

    var body: some View {
        let pen = Pen(
            playing: player.isPlaying && player.scrubbed == nil || !settled, seen: shell.singing, travelling: shell.travelling)
        let _ = shell.glances
        TimelineView(.animation(minimumInterval: pen.pause, paused: pen.rests)) { timeline in
            let moment = pen.moment(timeline.date, now: .now)
            let position = player.place(at: moment)
            let dots = Dots(
                from: from, to: to, position: position,
                // A timeline that stands still has no use for the time, but its dots are in place.
                shown: min(settled ? .infinity : moment.timeIntervalSince(came), max(0, position - from)),
                moving: !still)
            Canvas { context, size in
                context.translateBy(x: Dots.spill, y: Dots.spill)
                let row = CGSize(width: size.width - 2 * Dots.spill, height: size.height - 2 * Dots.spill)
                dots.draw(in: context, size: row, mirrored: mirrored)
            }
            // The dots may stand and glow past their row, and a canvas cuts off what leaves it.
            .padding(-Dots.spill)
        }
        .frame(width: LyricsType.dots.width, height: LyricsType.dots.height)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(Dots.entrance + 0.1))
            settled = true
        }
    }
}

/// Where the dots stand at one moment of a silence.
private struct Dots {
    let from: Double
    let to: Double
    let position: Double
    /// How long they have been on screen, which is less than the silence after a seek into it.
    let shown: Double
    let moving: Bool

    static let entrance = 1.2
    /// How far a dot or its glow may reach past the row.
    static let spill: CGFloat = 20
    private static let verse = LyricsType.rest
    private static let dot = verse * 0.36
    private static let gap = verse * 0.32
    private static let leave = 0.33
    private static let gone = 0.13
    /// The step the springs are worked out by, in seconds.
    private static let step = 1.0 / 600

    /// Where a dot stands against its place in the row.
    private struct Pose {
        /// How far back toward the first dot, in steps from one dot to the next.
        var back = 0.0
        /// How high above the row, in sizes of the text.
        var up = 0.0
        var scale = 1.0
        /// In widths of a dot.
        var blur = 0.0
        var opacity = 1.0

        static let hidden = Pose(scale: 0, opacity: 0)
    }

    private struct Link {
        var along = 0.0
        var up = 0.0
        var speed = 0.0
        var rising = 0.0
        var out = 0.0
    }

    private var leaving: Double { max(0, to - Self.gone - Self.leave) }
    /// When the light sets out across the dots, once they are in.
    private var lighting: Double { min(from + 0.5, leaving) }
    private var swept: Double { KaraokeRenderer.through(lighting, leaving, at: position) }

    func draw(in context: GraphicsContext, size: CGSize, mirrored: Bool) {
        let (dot, gap) = (Double(Self.dot), Double(Self.gap))
        let pitch = dot + gap
        let front = (dot * 4 + gap * 2) * swept
        let gone = position - leaving
        let poses = entering()
        let radius = max(4, Self.verse * 0.14)
        for index in 0..<3 {
            var pose = poses[index]
            let lifted = lifted(index, front: front)
            if moving, gone >= 0 {
                let left = exiting(index, gone: gone, raised: 0.1 * lifted)
                pose.up += left.up
                pose.scale *= left.scale
                pose.opacity *= left.opacity
            } else {
                pose.up += 0.1 * lifted
            }
            pose.scale *= breath(index)
            guard pose.opacity > 0, pose.scale > 0.01 else { continue }

            // Everything is counted from the edge the text starts at and turned round for a mirrored row.
            var layer = context
            if mirrored {
                layer.translateBy(x: size.width, y: 0)
                layer.scaleBy(x: -1, y: 1)
            }
            let x = Double(Self.verse) * 0.05 + pitch * (Double(index) - pose.back)
            layer.translateBy(x: x, y: size.height / 2 - pose.up * Double(Self.verse))
            // The first grows from the text's edge, the others from their middle.
            let anchor = index == 0 ? 0 : dot / 2
            layer.translateBy(x: anchor, y: 0)
            layer.scaleBy(x: pose.scale, y: pose.scale)
            layer.translateBy(x: -anchor, y: 0)

            let reach = (front - pitch * Double(index)) / dot
            let glow = glow(index, reach: reach) * pose.opacity
            let circle = Path(ellipseIn: CGRect(x: 0, y: -dot / 2, width: dot, height: dot))
            if glow > 0.004 {
                var halo = layer
                halo.addFilter(.shadow(color: .white.opacity(glow), radius: radius, options: .shadowOnly))
                halo.fill(circle, with: .color(.white))
            }
            if pose.blur * dot > 0.3 { layer.addFilter(.blur(radius: pose.blur * dot)) }
            let dark = Color.white.opacity(Double(KaraokeRenderer.unsung) * pose.opacity)
            let light = Color.white.opacity((1 - 0.12 * min(1, glow / 0.35)) * pose.opacity)
            layer.fill(
                circle,
                with: .linearGradient(
                    Gradient(colors: [light, dark]), startPoint: CGPoint(x: (reach - 1) * dot, y: 0),
                    endPoint: CGPoint(x: reach * dot, y: 0)))
        }
    }

    private func glow(_ index: Int, reach: Double) -> Double {
        let (dot, gap) = (Double(Self.dot), Double(Self.gap))
        let along = dot * 4 + gap * 2
        let near = (dot + gap) * Double(index)
        let start = lighting + (leaving - lighting) * near / along
        let end = lighting + (leaving - lighting) * (near + dot * 2) / along
        return Double(KaraokeRenderer.glowing(.init(start: start, end: end), held: end - start, at: position))
            * Double(KaraokeRenderer.eased(reach / 2))
    }

    /// How far a dot is lifted, from 0 to 1. The lift is handed from dot to dot as the light crosses them.
    private func lifted(_ index: Int, front: Double) -> Double {
        guard moving else { return 0 }
        let (dot, pitch) = (Double(Self.dot), Double(Self.dot + Self.gap))
        let along = dot * 4 + Double(Self.gap) * 2
        let here = pitch * Double(index) + dot
        let reach = front < here ? (index == 0 ? here : pitch) : (index < 2 ? pitch : along - here)
        let away = min(1, max(-1, (front - here) / reach))
        return pow(cos(away * .pi / 2), 2)
    }

    /// The size a slow breath gives a dot. Whole breaths fill the silence.
    private func breath(_ index: Int) -> Double {
        guard moving, position < leaving else { return 1 }
        let lag = 0.22
        let body = leaving - lighting - lag * 2
        guard body > 0 else { return 1 }
        let breaths = max(1, (body / 2.6).rounded())
        let into = min(body, max(0, position - lighting - lag * Double(index)))
        return 1 + 0.12 * (1 - cos((into / body * breaths) * 2 * .pi)) / 2
    }

    private func entering() -> [Pose] {
        guard moving, shown < Self.entrance else { return [Pose(), Pose(), Pose()] }
        let links = fanned(shown - 0.13)
        let grown = shown - 0.08
        var poses = [
            grown > 0
                ? Pose(
                    up: links[0].up, scale: Self.sprung(0.38, bounce: 0.25, speed: 5, at: grown),
                    blur: 0.3 * (1 - Self.quint(grown / 0.3)), opacity: min(1, grown / 0.04))
                : .hidden
        ]
        for index in 1...2 {
            let link = links[index]
            poses.append(
                link.out > 0
                    ? Pose(
                        back: Double(index) - link.along, up: link.up, scale: 0.25 + 0.75 * Self.quint(link.out / 0.35),
                        blur: 0.3 * (1 - Self.quint(link.out / 0.44)), opacity: min(1, link.out / 0.04))
                    : .hidden)
        }
        // Each comes out of the one before it. Two of them over each other would show brighter, so
        // one stays hidden as far as it still lies inside.
        func middle(_ index: Int) -> (x: Double, y: Double) {
            let pose = poses[index]
            return (
                (Double(index) - pose.back) * (0.36 + 0.32) / 0.36 + (index == 0 ? (pose.scale - 1) / 2 : 0), pose.up / 0.36
            )
        }
        for index in 1...2 {
            let (into, here) = (middle(index - 1), middle(index))
            let (size, other) = (poses[index].scale, poses[index - 1].scale)
            let (inside, touching) = (abs(size - other) / 2, (size + other) / 2)
            let apart = hypot(into.x - here.x, into.y - here.y)
            poses[index].opacity *= pow(min(1, max(0, (apart - inside) / max(1e-6, touching - inside))), 3)
        }
        return poses
    }

    /// Where the dots stand `spat` seconds after the first spat the second out. The third rides
    /// inside the second until that lets it go.
    private func fanned(_ spat: Double) -> [Link] {
        var links = [Link(), Link(), Link()]
        guard spat > 0 else { return links }
        let springs = [0.8, 1.02, 1.04].map { 2 * .pi / (0.44 * $0) }
        links[0].rising = -0.7
        links[1] = Link(up: -0.14, speed: 8, rising: 2)
        links[2] = links[1]
        let next = Int((0.025 / Self.step).rounded())
        for tick in 0..<Int((spat / Self.step).rounded()) {
            if tick == next {
                links[2] = links[1]
                links[2].up = -0.14
                links[2].speed += 8 * 0.15
                links[2].rising = 2 * 0.7
            }
            for index in 0..<3 {
                if index == 2, tick < next {
                    links[2] = links[1]
                    continue
                }
                let natural = springs[index]
                func pull(_ off: Double, _ speed: Double) -> Double {
                    (-natural * natural * off - 2 * 0.88 * natural * speed) * Self.step
                }
                if index > 0 { links[index].speed += pull(links[index].along - Double(index), links[index].speed) }
                links[index].rising += pull(links[index].up, links[index].rising)
                links[index].along += links[index].speed * Self.step
                links[index].up += links[index].rising * Self.step
            }
        }
        links[1].out = spat
        links[2].out = spat - 0.025
        return links
    }

    /// A dot takes one last breath and breathes out to nothing, the last dot first, rising a little.
    private func exiting(_ index: Int, gone: Double, raised: Double) -> Pose {
        let local = gone - 0.024 * Double(2 - index)
        guard local > 0 else { return Pose(up: raised) }
        let natural = 2 * Double.pi / 0.22
        var (scale, speed) = (1.0, 0.0)
        for tick in 0..<Int((local / Self.step).rounded()) {
            let target = Double(tick) * Self.step < 0.1 ? 1.22 : 0
            speed += (-natural * natural * (scale - target) - 2 * natural * speed) * Self.step
            scale += speed * Self.step
        }
        guard scale > 0.04 else { return .hidden }
        return Pose(
            up: raised + (0.06 - raised) * Self.sprung(0.28, bounce: 0, speed: 0, at: local), scale: scale,
            opacity: Double(KaraokeRenderer.eased((scale - 0.04) / 0.46)))
    }

    /// Where a spring that set out from 0 toward 1 stands. It settles over `span` seconds.
    private static func sprung(_ span: Double, bounce: Double, speed: Double, at time: Double) -> Double {
        let (natural, damping) = (2 * .pi / span, 1 - bounce)
        let fade = exp(-damping * natural * time)
        guard damping < 1 else { return 1 + fade * (-1 + (speed - natural) * time) }
        let turning = natural * (1 - damping * damping).squareRoot()
        return 1 + fade * (-cos(turning * time) + (speed - damping * natural) / turning * sin(turning * time))
    }

    private static func quint(_ progress: Double) -> Double { 1 - pow(1 - min(1, max(0, progress)), 5) }
}
