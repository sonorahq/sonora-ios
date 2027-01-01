import SwiftUI

extension View {
    /// Keeps a text on one line and lets it fade out where there is no room for its end, in place of the
    /// system's ellipsis. `text` is what it says, since one that reads from the right ends on the left.
    func fadesOut(_ text: String) -> some View {
        let back = text.readsFromRight
        return ViewThatFits(in: .horizontal) {
            // Most texts fit, and those are drawn without a pass of their own.
            lineLimit(1)
            Runout(back: back) {
                lineLimit(1)
                Edge(end: back ? .leading : .trailing)
            }
            .compositingGroup()
            .clipShape(Lane())
        }
    }

    /// Fades out like `fadesOut` and runs past now and then, so that all of it can be read. It is for the
    /// few texts that stand alone, since a list full of them would never be still. Another `text` starts
    /// anew from its first letter. A run that has begun goes to its end even when `runs` turns false.
    ///
    /// A text with no room for its end is drawn for `over` more to the right. Where something around it takes
    /// that part away softly, `fades` is false and the text has no fade of its own on that side.
    func runsPast(_ text: String, while runs: Bool = true, over: CGFloat = 0, fades: Bool = true) -> some View {
        ViewThatFits(in: .horizontal) {
            lineLimit(1)
            Marquee(back: text.readsFromRight, runs: runs, over: over, fades: fades) { lineLimit(1) }.id(text)
        }
    }
}

extension String {
    /// Whether the text reads from right to left, which its first letter tells.
    var readsFromRight: Bool {
        guard let first = unicodeScalars.first(where: \.properties.isAlphabetic)?.value else { return false }
        return switch first {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }
}

/// A text with no room for its end that waits, runs past once with its own beginning behind it, and waits
/// again. Nothing is drawn anew while it waits.
private struct Marquee<Letters: View>: View {
    /// Whether the text reads from the right, and so goes past to the right.
    let back: Bool
    let runs: Bool
    let over: CGFloat
    let fades: Bool
    @ViewBuilder let letters: Letters

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    @Environment(\.unseen) private var unseen
    @State private var width: CGFloat = 0
    @State private var glide = Glide()

    /// In points a second.
    private static var pace: CGFloat { 30 }
    private static var rest: Duration { .seconds(3) }

    private struct Round: Equatable {
        let goes: Bool
        let count: Int
    }

    var body: some View {
        let span = width + Pull.gap
        // A text that is measured late has to set off too.
        let goes = runs && width > 0 && !still && !unseen && phase != .background
        // Something around the text may take the right side away already.
        let right: Double = fades ? 1 : 0
        let (end, start) = back ? (1, right) : (right, 1)
        Runout(back: back, over: over) {
            letters
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
                .overlay(alignment: .leading) {
                    letters.fixedSize().alignmentGuide(.leading) { ($0.width + Pull.gap) * (back ? 1 : -1) }
                        .accessibilityHidden(true)
                }
                .modifier(Pulled(glide: glide, back: back))
            Edge(end: back ? .leading : .trailing)
                .opacity(end).animation(.easeOut(duration: 0.15), value: end)
            Edge(end: back ? .trailing : .leading)
                .opacity(start).animation(.easeOut(duration: 0.15), value: start)
                .modifier(Dusk(glide: glide, span: span))
        }
        .compositingGroup()
        .clipShape(Lane(over: over))
        .task(id: Round(goes: goes, count: glide.rounds)) {
            guard goes else { return }
            try? await Task.sleep(for: Self.rest)
            // A run from before a short break is still on its way and counts the next round itself.
            guard !Task.isCancelled, !glide.runs else { return }
            // `span` here would be the one from before the rest.
            glide.run(for: (width + Pull.gap) / Self.pace)
        }
        .onDisappear { glide.stop() }
    }
}

/// Takes a text past frame by frame and goes on from where it stood after the app was away or busy. An animation of
/// SwiftUI goes by the clock, so the text would jump then, and it ends at once on a page that is kept from moving.
@MainActor
@Observable
private final class Glide {
    /// How much of the way to the next beginning is done, from 0 to 1.
    private(set) var way: CGFloat = 0
    /// How many times the text has gone past.
    private(set) var rounds = 0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var length: CFTimeInterval = 1
    @ObservationIgnored private var last: CFTimeInterval?

    /// The longest step of one frame, in seconds.
    private static let stride: CFTimeInterval = 1 / 20

    var runs: Bool { link != nil }

    func run(for length: CFTimeInterval) {
        self.length = length
        last = nil
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Puts the text back to its beginning. The link keeps this alive until then.
    func stop() {
        link?.invalidate()
        link = nil
        way = 0
    }

    @objc private func step(_ link: CADisplayLink) {
        defer { last = link.targetTimestamp }
        guard let last else { return }
        way += min(Self.stride, link.targetTimestamp - last) / length
        guard way >= 1 else { return }
        stop()
        rounds += 1
    }
}

/// Reads how far a text is apart from it, so that a frame draws nothing else anew.
private struct Pulled: ViewModifier {
    let glide: Glide
    let back: Bool

    func body(content: Content) -> some View { content.modifier(Pull(way: back ? -glide.way : glide.way)) }
}

/// Moves a text until the copy behind it stands in its place, to the left or with a negative `way` to the
/// right. `offset` would round each step to a whole pixel.
private struct Pull: GeometryEffect {
    /// Between the end of the text and the copy.
    static let gap: CGFloat = 44

    let way: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: -(size.width + Self.gap) * way, y: 0))
    }
}

/// Brings the fade at the beginning in as the first letters leave and takes it away as the copy arrives.
private struct Dusk: ViewModifier {
    let glide: Glide
    let span: CGFloat

    func body(content: Content) -> some View {
        content.opacity(min(1, min(glide.way, 1 - glide.way) * span / Runout.soft))
    }
}

/// Takes away what lies under it, all of it at `end`.
private struct Edge: View {
    let end: UnitPoint

    var body: some View {
        LinearGradient(colors: [.clear, .black], startPoint: end == .leading ? .trailing : .leading, endPoint: end)
            .blendMode(.destinationOut)
            .accessibilityHidden(true)
    }
}

/// Lays a text out at its full width, however little room it is given, and lays the second view over the
/// end of what shows. A third one goes over the beginning.
private struct Runout: Layout {
    /// How long the fade at either end is.
    static let soft: CGFloat = 20
    /// Whether the text begins on the right.
    var back = false
    /// How far past its room the text shows.
    var over: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: min(whole.width, max(0, proposal.width ?? whole.width)), height: whole.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (left, right) = (bounds.origin, CGPoint(x: bounds.maxX + over, y: bounds.minY))
        let start = CGPoint(x: bounds.maxX, y: bounds.minY)
        subviews[0].place(at: back ? start : left, anchor: back ? .topTrailing : .topLeading, proposal: .unspecified)
        let edge = ProposedViewSize(width: min(Self.soft, bounds.width / 2), height: bounds.height)
        for (edgeView, onRight) in zip(subviews.dropFirst(), [!back, back]) {
            edgeView.place(at: onRight ? right : left, anchor: onRight ? .topTrailing : .topLeading, proposal: edge)
        }
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        subviews[0].dimensions(in: .unspecified)[explicit: guide].map { bounds.minY + $0 }
    }
}

/// Cuts at the sides only, since some letters reach out of their line.
private struct Lane: Shape {
    /// How far past the end it cuts.
    var over: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - 8, width: rect.width + over, height: rect.height + 16))
    }
}
