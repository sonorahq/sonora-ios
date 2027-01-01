import SwiftUI

/// How loud a song is along its length, as bars that fill while it plays. A finger that goes sideways over them
/// takes the song along and plays it from where it lifts, whichever song is playing. Under the bars stand the
/// faces of whoever left a comment at a moment, and the comment that is passing or nearest to the finger comes
/// up over them, in a place that is there from the first frame.
struct SongWave: View {
    let track: Track
    /// The width it has, which decides how many bars there are.
    let width: CGFloat
    var height: CGFloat = 64
    /// The comments along the song, or nil for the bars alone.
    var talk: Discussion?
    var accent: Color
    /// Whether a tap on the bars plays from there, where nobody would brush them by accident.
    var taps = true
    /// What a tap on the comment that is up does.
    var open: (SongComment) -> Void = { _ in }
    /// Told that the service has drawn no waveform for this one song.
    var absent: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(\.unseen) private var unseen
    @Environment(\.card) private var card
    @State private var levels: [Float]?
    @State private var missing = false
    /// The place a finger holds in a song that is not the playing one.
    @State private var held: TimeInterval?
    /// Whether the finger came down while this song was the playing one, which a song that ends under it
    /// does not change.
    @State private var grabbed = false
    /// The comment a tap on the faces brought up.
    @State private var picked: SongComment?

    init(
        track: Track, width: CGFloat, height: CGFloat = 64, talk: Discussion? = nil, accent: Color,
        taps: Bool = true, core: Sonora?, open: @escaping (SongComment) -> Void = { _ in }, absent: @escaping () -> Void = {}
    ) {
        (self.track, self.width, self.height, self.talk) = (track, width, height, talk)
        (self.accent, self.taps, self.open, self.absent) = (accent, taps, open, absent)
        _levels = State(
            initialValue: core?.keptWaveform(provider: track.provider, trackId: track.id, bars: UInt32(Self.bars(in: width))))
    }

    /// The space between the bars and what stands under them.
    static let gap: CGFloat = 8

    private static func bars(in width: CGFloat) -> Int { max(1, Int((width + WaveBars.gap) / WaveBars.pitch)) }

    private var own: Bool { Track.same(player.track, track) }
    private var length: TimeInterval { own && player.duration > 0 ? player.duration : TimeInterval(track.durationMs) / 1000 }

    var body: some View {
        if !missing {
            TimelineView(.animation(minimumInterval: 0.1, paused: !own || !player.isPlaying || unseen)) { timeline in
                let place = held ?? (own ? player.place(at: timeline.date) : nil)
                VStack(spacing: Self.gap) {
                    WaveFace(levels: levels, count: Self.bars(in: width), share: share(place), accent: accent)
                        .frame(width: width, height: height)
                        .overlay { touch }
                    if let talk { line(talk, up: up(talk, place)) }
                }
            }
            .frame(width: width)
            .accessibilityElement(children: .contain)
            .task(id: "\(track.key) \(Self.bars(in: width))") { await read() }
            .task(id: track.key) { await talk?.needTimed() }
            .task(id: picked?.id) {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { picked = nil }
            }
        }
    }

    private func share(_ place: TimeInterval?) -> CGFloat {
        guard let place, length > 0 else { return 0 }
        return min(1, max(0, place / length))
    }

    /// The comment that shows: the one nearest to the finger, the one that was picked, or the one that passes.
    private func up(_ talk: Discussion, _ place: TimeInterval?) -> SongComment? {
        if let finger = held ?? (own ? player.scrubbed : nil) { return talk.nearest(to: finger)?.comment }
        return picked ?? place.flatMap { own ? talk.passing(at: $0) : nil }
    }

    private func line(_ talk: Discussion, up: SongComment?) -> some View {
        FaceLine(comments: talk.timed, length: length, width: width, up: up, pick: { picked = $0 }, open: open)
            .frame(width: width, height: PassingFace.height)
    }

    private var touch: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { point in
                guard taps, track.playable else { return }
                Haptic.tap()
                player.play(track, from: place(at: point))
            }
            .gesture(
                AxisPan(
                    way: .sideways, enabled: track.playable && length > 0,
                    began: {
                        Haptic.tick()
                        picked = nil
                        grabbed = own
                        if grabbed { player.grabBar() }
                    },
                    follows: { point in
                        guard grabbed else { return held = place(at: point) }
                        if own { player.scrub(to: place(at: point)) }
                    },
                    moved: { _ in },
                    ended: { _, _ in
                        if grabbed { player.releaseBar() }
                        if let held { player.play(track, from: held) }
                        held = nil
                    },
                    cancelled: {
                        if grabbed { player.releaseBar() }
                        held = nil
                    })
            )
            .accessibilityElement()
            .accessibilityLabel(Words.songWaveform)
            .accessibilityValue(own ? Words.timeOf(time: clock(player.place(at: .now)), length: clock(length)) : clock(length))
            .accessibilityAdjustableAction { direction in
                guard own else { return }
                let step: TimeInterval = direction == .increment ? 10 : -10
                player.seek(to: min(length, max(0, player.position(at: .now) + step)))
            }
    }

    private func place(at point: CGPoint) -> TimeInterval { min(1, max(0, point.x / width)) * length }

    private func read() async {
        guard let core = app.core else { return }
        let bars = UInt32(Self.bars(in: width))
        guard levels?.count != Int(bars) else { return }
        do {
            let found = try await core.songWaveform(provider: track.provider, trackId: track.id, bars: bars)
            await card?.rests()
            withAnimation(.smooth(duration: 0.45)) { levels = found }
            // A service may have drawn none for this one song.
            if found == nil {
                withAnimation(.smooth(duration: 0.3)) { missing = true }
                absent()
            }
        } catch {}
    }
}

/// The bars, the played ones in the accent. Until the levels are known they all stand low and grow from there.
private struct WaveFace: View {
    let levels: [Float]?
    let count: Int
    let share: CGFloat
    let accent: Color

    var body: some View {
        let bars = WaveBars(levels: levels ?? [], count: count, risen: levels == nil ? 0 : 1)
        ZStack(alignment: .leading) {
            bars.fill(Theme.ink.opacity(levels == nil ? 0.14 : 0.26))
            // Only the width of the mask changes while the song plays, and the bars are not drawn again.
            bars.fill(accent).mask(alignment: .leading) {
                GeometryReader { box in Rectangle().frame(width: box.size.width * share) }
            }
        }
    }
}

/// Bars of a fixed width that share the middle line of the shape's height.
private struct WaveBars: Shape {
    let levels: [Float]
    let count: Int
    /// 0 while the levels are not known and 1 once the bars have grown to them.
    var risen: CGFloat

    static let bar: CGFloat = 2
    static let gap: CGFloat = 2
    static let pitch = bar + gap
    /// How high they stand while they wait, and how much the quietest one keeps.
    private static let waiting: CGFloat = 0.3
    private static let least: CGFloat = 0.06

    var animatableData: CGFloat {
        get { risen }
        set { risen = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 0..<count {
            let level = index < levels.count ? max(Self.least, CGFloat(levels[index])) : Self.waiting
            let height = max(Self.bar, rect.height * mix(Self.waiting, level, min(1, max(0, risen))))
            let bar = CGRect(x: CGFloat(index) * Self.pitch, y: rect.midY - height / 2, width: Self.bar, height: height)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: Self.bar / 2, height: Self.bar / 2))
        }
        return path
    }
}

/// The faces of the listeners who commented along a song, each at its moment, and one of their comments over
/// them. Where they crowd only the first of a few shows. The whole line takes a tap and finds the nearest one.
private struct FaceLine: View {
    let comments: [TimedComment]
    let length: TimeInterval
    let width: CGFloat
    let up: SongComment?
    let pick: (SongComment) -> Void
    let open: (SongComment) -> Void

    private static let face: CGFloat = 20
    private static let apart: CGFloat = 5
    /// How wide a comment that is up may get, and how much it wants before it leaves its face for more.
    private static let widest: CGFloat = 300
    private static let least: CGFloat = 210

    private struct Place: Identifiable {
        let comment: SongComment
        /// The middle of the face, from the left.
        let x: CGFloat
        var id: String { comment.id }
    }

    var body: some View {
        let places = places
        ZStack(alignment: .leading) {
            Color.clear.contentShape(Rectangle())
            ForEach(places) { place in
                Face(person: place.comment.author, size: Self.face).offset(x: place.x - Self.face / 2)
            }
            .opacity(up == nil ? 1 : 0.35)
            if let up {
                let ahead = width - middle(of: up) + PassingFace.height / 2
                let wide = min(Self.widest, max(Self.least, ahead))
                Button { open(up) } label: { PassingFace(comment: up) }
                    .buttonStyle(PressStyle(scale: 0.98))
                    .visualEffect { [x = middle(of: up), width] pop, proxy in
                        // Its face stands where the one under it does, as far as the comment fits in.
                        pop.offset(x: min(max(0, x - PassingFace.height / 2), max(0, width - proxy.size.width)))
                    }
                    .frame(maxWidth: wide, alignment: .leading)
                    .id(up.id)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: up?.id)
        .animation(.easeOut(duration: 0.3), value: comments.count)
        .onTapGesture { point in
            let near = comments.min { abs(x(of: $0) - point.x) < abs(x(of: $1) - point.x) }
            guard let near else { return }
            Haptic.tick()
            pick(near.comment)
        }
    }

    private func x(of comment: TimedComment) -> CGFloat {
        length > 0 ? min(1, CGFloat(Double(comment.atMs) / 1000 / length)) * width : 0
    }

    private func middle(of comment: SongComment) -> CGFloat {
        length > 0 ? min(1, CGFloat(Double(comment.atMs ?? 0) / 1000 / length)) * width : 0
    }

    private var places: [Place] {
        guard length > 0 else { return [] }
        var last = -CGFloat.infinity
        return comments.compactMap { timed in
            let at = min(width - Self.face / 2, max(Self.face / 2, x(of: timed)))
            guard at - last >= Self.face + Self.apart else { return nil }
            last = at
            return Place(comment: timed.comment, x: at)
        }
    }
}
