import SwiftUI

/// A text of a few lines with "Read more" under it when it goes on. Whether it does is known as it is laid
/// out, so nothing moves in the frame after. The caller sets its type and colour.
struct FoldedText: View {
    let text: Text
    /// How many lines show until the listener asks for the rest.
    let lines: Int
    let style: TypeStyle

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var whole = false

    init(_ text: Text, lines: Int, style: TypeStyle) {
        (self.text, self.lines, self.style) = (text, lines, style)
    }

    var body: some View {
        // A line with an emoji is a little higher than the others, which takes less than half of one.
        let line = style.line(at: typeSize).height
        let room = (CGFloat(lines) + 0.6) * line
        AtMost(height: whole ? .infinity : room) {
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    text.type(style)
                    if whole { toggle }
                }
                VStack(alignment: .leading, spacing: 0) {
                    text.type(style).lineLimit(lines).fixedSize(horizontal: false, vertical: true).mask { RunsOut(line: line) }
                    toggle
                }
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var toggle: some View {
        Button {
            withAnimation(.smooth(duration: 0.3)) { whole.toggle() }
        } label: {
            Text(whole ? Words.commonShowLess : Words.commentsReadMore)
                .type(.footnoteMedium)
                .foregroundStyle(Theme.muted)
                .padding(.vertical, 4)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }
}

/// Lets the end of the last line of a text go out, with the system's ellipsis in it.
struct RunsOut: View {
    let line: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.8, y: 0.5)).frame(width: 90)
            }
            .frame(height: line)
        }
    }
}

/// Offers what is in it no more than a height, and is as tall as that turns out.
struct AtMost: Layout {
    let height: CGFloat

    private func offer(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width, height: height == .infinity ? nil : height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(offer(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: offer(ProposedViewSize(width: bounds.width, height: nil)))
    }
}
