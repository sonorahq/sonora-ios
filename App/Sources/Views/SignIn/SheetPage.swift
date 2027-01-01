import SwiftUI

/// A sheet of the app: a title with a cross beside it over the content. It stands as tall as its
/// content, scrolls when that is taller than the screen, and fills the screen when `tall`.
struct SheetPage<Content: View>: View {
    let title: String
    var tall = false
    /// A second action, across from the cross.
    var side: (label: String, run: () -> Void)?
    let close: () -> Void
    @ViewBuilder var content: Content

    @State private var height: CGFloat = 320

    var body: some View {
        Group {
            if tall {
                VStack(spacing: 0) {
                    header
                    content.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .ignoresSafeArea(.container, edges: .bottom)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        content.padding(.horizontal, Theme.gutter).padding(.bottom, 16)
                    }
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .foregroundStyle(Theme.body)
        .multilineTextAlignment(.leading)
        .presentationDetents(tall ? [.large] : [.height(height)])
        .presentationDragIndicator(.hidden)
        .modifier(SheetGround())
    }

    private var header: some View {
        SheetHead(title: title, side: side, close: close)
    }
}

/// The top of a sheet of one page: its title between another action and the cross.
struct SheetHead: View {
    /// How far the buttons stand from the top and the sides of the sheet, the same on both so that
    /// they share the middle of its corner.
    static let inset: CGFloat = 24

    let title: String
    var side: (label: String, run: () -> Void)?
    let close: () -> Void

    var body: some View {
        ZStack {
            Text(title)
                .type(.headline)
                .foregroundStyle(Theme.title)
                .multilineTextAlignment(.center)
                .padding(.horizontal, side != nil ? 84 : 48)
                .accessibilityAddTraits(.isHeader)
            HStack {
                if let side {
                    Button(action: side.run) {
                        Text(side.label)
                            .type(.subheadMedium)
                            .foregroundStyle(Theme.title)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .ground(in: Capsule(), fill: Theme.ink.opacity(0.11))
                            .contentShape(Capsule().inset(by: -4))
                    }
                    .buttonStyle(GroundPress())
                }
                Spacer()
                Button(action: close) {
                    Icon("x", size: 18)
                        .foregroundStyle(Theme.title)
                        .frame(width: 36, height: 36)
                        .ground(in: Circle(), fill: Theme.ink.opacity(0.11))
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GroundPress())
                .padding(-4)
                .accessibilityLabel(Words.devicesJamCodeClose)
            }
        }
        .frame(minHeight: 36)
        .padding(.horizontal, Self.inset)
        .padding(.top, Self.inset)
        .padding(.bottom, 14)
        // A second action leaves the title too little room at the accessibility sizes.
        .dynamicTypeSize(...(side != nil ? DynamicTypeSize.xxxLarge : .accessibility5))
    }
}

/// What a sheet is made of. The system draws its glass, clear while the sheet is lower than the screen and
/// solid once it fills it, and `fill` shades it so that its texts read over any cover.
struct SheetGround: ViewModifier {
    var fill = Theme.surface

    /// It reaches far below the content, which is lower than its sheet for a moment when the keyboard
    /// comes. The sheet cuts it to shape.
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.background { fill.opacity(0.7).padding(.bottom, -1000).ignoresSafeArea() }
        } else {
            content.presentationBackground(fill).presentationCornerRadius(Radius.hero)
        }
    }
}

/// Rows or fields that belong together, on one quiet panel.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .environment(\.isPaneled, true)
            .background(Theme.ink.opacity(0.06), in: .smooth(Radius.card))
            .clipShape(.smooth(Radius.card))
    }
}

/// A line between two rows of a panel.
struct PanelLine: View {
    var lead: CGFloat = 16

    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, lead)
    }
}
