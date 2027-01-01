import SwiftUI

/// How the app looks on this phone.
struct AppearanceSettings: View {
    @Environment(Shell.self) private var shell
    @Environment(\.openURL) private var openURL

    /// The language the app is in, by its own name.
    private static let language: String = {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: code).localizedString(forIdentifier: code)?.localizedCapitalized ?? code
    }()

    var body: some View {
        let appearance = Appearance.shared
        StackPage(title: Words.settingsPageAppearance, room: .list) {
            Section {
                Drawings {
                    ForEach(ThemeChoice.allCases, id: \.self) { theme in
                        Choice(title: theme.title, chosen: appearance.theme == theme) {
                            withAnimation(.easeInOut(duration: 0.3)) { appearance.theme = theme }
                        } drawing: {
                            ThemeDrawing(theme: theme, look: shell.look)
                        }
                    }
                }
                SwitchRow(title: Words.settingsAdaptive, on: appearance.adaptive) { appearance.adaptive = $0 }
                // The light theme has nothing black to turn on.
                if appearance.theme != .light {
                    SwitchRow(title: Words.amoled, on: appearance.amoled) { on in
                        withAnimation(.easeInOut(duration: 0.3)) { appearance.amoled = on }
                    }
                }
            } header: {
                ListHead(Words.settingsTheme)
            }
            Section {
                Drawings {
                    ForEach(BarLook.allCases, id: \.self) { look in
                        Choice(title: look.title, chosen: shell.look == look) {
                            shell.look = look
                        } drawing: {
                            BarDrawing(look: look)
                        }
                    }
                }
            } header: {
                ListHead(Words.settingsPagePlayerBar)
            }
            Section {
                // The system keeps the language of an app and asks for it on the app's page in its settings.
                Button {
                    if let page = URL(string: UIApplication.openSettingsURLString) { openURL(page) }
                } label: {
                    LabeledContent(Words.settingsLanguage) {
                        HStack(spacing: 8) {
                            Text(Self.language).foregroundStyle(Theme.muted)
                            Icon("square-arrow-out-up-right", size: 17).foregroundStyle(Theme.faint)
                        }
                    }
                }
                .painted()
                .accessibilityAddTraits(.isLink)
            }
        }
    }
}

/// The drawings to choose from in one row of the list.
private struct Drawings<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 16) { content }
            // The row cuts its content to its own round corners, so the ring keeps clear of them.
            .padding(.vertical, 16)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            // It would begin under the first name otherwise.
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// One look to choose, as the end of a small phone over its name. The corners of the drawing and of the ring
/// around the chosen one share their middle.
private struct Choice<Drawing: View>: View {
    let title: String
    let chosen: Bool
    let choose: () -> Void
    @ViewBuilder let drawing: Drawing

    @Environment(Player.self) private var player

    /// The ring around the chosen one, and how far it reaches past the drawing.
    private static var line: CGFloat { 2 }
    private static var ring: CGFloat { line + 3 }

    var body: some View {
        Button {
            Haptic.tick()
            choose()
        } label: {
            VStack(spacing: 12) {
                drawing
                    .overlay {
                        GeometryReader { box in
                            RoundedRectangle.smooth(BarDrawing.corner(in: box.size.width) + Self.ring)
                                .strokeBorder(player.palette.accent, lineWidth: Self.line)
                                .padding(-Self.ring)
                                .opacity(chosen ? 1 : 0)
                                .animation(.easeOut(duration: 0.2), value: chosen)
                        }
                    }
                    .accessibilityHidden(true)
                Text(title)
                    .type(.subhead)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(chosen ? Theme.title : Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The app in a theme. The one that follows the phone is half light and half dark.
private struct ThemeDrawing: View {
    let theme: ThemeChoice
    let look: BarLook

    var body: some View {
        ZStack {
            if theme != .light { BarDrawing(look: look, paged: true).environment(\.colorScheme, .dark) }
            if theme != .dark {
                BarDrawing(look: look, paged: true).environment(\.colorScheme, .light)
                    .mask(alignment: .leading) {
                        GeometryReader { box in
                            Rectangle().frame(width: theme == .system ? box.size.width / 2 : nil)
                        }
                    }
            }
        }
    }
}

/// The end of a page with the open bar on it, made smaller from the bar's own measures. Its corners and the ones of the
/// bar in it share their middles.
private struct BarDrawing: View {
    let look: BarLook
    /// Whether something is on the page.
    var paged = false

    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme

    private var tones: Tones { Appearance.shared.samples }

    private static let width: CGFloat = 402
    /// The part of a screen that is drawn, which ends right over the bar where the page does not matter.
    private var part: CGSize { CGSize(width: Self.width, height: paged ? 410 : 236) }
    /// How round the screen is around the slab, which is 40 round and 14 from its edges.
    private static let corner: CGFloat = 54

    /// The corner of a drawing that is `width` wide.
    static func corner(in width: CGFloat) -> CGFloat { corner * width / Self.width }

    var body: some View {
        GeometryReader { box in
            let scale = box.size.width / part.width
            ZStack(alignment: .topLeading) {
                if paged { page }
                bar
            }
            .frame(width: part.width, height: part.height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            // The page itself would be lost on a white row.
            .background(scheme == .light ? tones.surface : tones.background)
            .clipShape(.smooth(Self.corner(in: box.size.width)))
        }
        .aspectRatio(part.width / part.height, contentMode: .fit)
    }

    /// A title over a row of covers.
    private var page: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().frame(width: 150, height: 24).padding(.bottom, 14)
            HStack(spacing: 14) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle.smooth(Radius.card).aspectRatio(1, contentMode: .fit)
                }
            }
        }
        .foregroundStyle(tones.ink.opacity(0.09))
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 44)
    }

    @ViewBuilder private var bar: some View {
        let bar = BarGeometry(size: part, fold: 0, song: 1, look: look)
        Path { path in
            path.addPath(Path(CGPath.slab(bar.main, radius: bar.radius)))
            for piece in [look == .separate ? bar.drop : nil, bar.search].compactMap(\.self) {
                path.addPath(Path(CGPath.slab(piece, radius: piece.height / 2)))
            }
        }
        .fill(tones.row)
        hollow(bar.field(in: bar.main), light: bar.fieldLight)
        hollow(bar.pill(at: 0), light: bar.pillLight)
        RoundedRectangle.smooth(bar.artRadius).fill(player.palette.accent)
            .frame(width: bar.art, height: bar.art)
            .offset(x: bar.row.minX, y: bar.row.minY)
        let names = bar.row.minX + bar.art + bar.artGap
        Capsule().fill(tones.ink.opacity(0.8)).frame(width: 118, height: 9).offset(x: names, y: bar.row.midY - 12)
        Capsule().fill(tones.ink.opacity(0.4)).frame(width: 76, height: 9).offset(x: names, y: bar.row.midY + 4)
        Icon("play-filled", size: 28).foregroundStyle(tones.ink).position(x: bar.play, y: bar.row.midY)
        Icon("heart", size: 25, weight: 2.2).foregroundStyle(tones.ink)
            .position(x: bar.heart, y: bar.row.midY)
        ForEach(TabID.allCases, id: \.self) { tab in
            let place = bar.icon(tab, selected: false).centre
            Icon(tab.icon, size: 27, weight: 2.4)
                .foregroundStyle(tab == .home ? player.palette.accent : tones.ink.opacity(0.7))
                .position(place)
            if look.row.contains(tab) {
                Capsule().fill(tab == .home ? player.palette.accent : tones.ink.opacity(0.4))
                    .frame(width: 30, height: 6)
                    .position(place)
                    .offset(y: BarGeometry.caption)
                    .opacity(bar.captionLight)
            }
        }
    }

    private func hollow(_ place: CGRect, light: CGFloat) -> some View {
        Capsule().fill(Color(dark: .black.withAlphaComponent(0.4), light: .black.withAlphaComponent(0.1)).opacity(light))
            .frame(width: place.width, height: place.height)
            .offset(x: place.minX, y: place.minY)
    }
}
