import Observation
import SwiftUI
import UIKit

/// The theme the listener picked.
enum ThemeChoice: String, CaseIterable {
    case system, dark, light

    var title: String {
        switch self {
        case .system: Words.themeSystem
        case .dark: Words.themeDark
        case .light: Words.themeLight
        }
    }
}

/// How the app is coloured, which the phone remembers. `Theme` reads its colours from here, so every view
/// that draws with one follows a change by itself.
@MainActor
@Observable
final class Appearance {
    static let shared = Appearance()

    var theme = ThemeChoice(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "theme")
            dress()
        }
    }
    /// Whether the playing cover colours the app. The full player wears the cover's colours either way.
    var adaptive = UserDefaults.standard.object(forKey: "adaptive-theme") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(adaptive, forKey: "adaptive-theme")
            dress()
        }
    }
    /// Whether the dark theme lies on pure black. Without it the dark theme is the desktop's, whose ground
    /// takes the tint of the cover as well.
    var amoled = UserDefaults.standard.object(forKey: "amoled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(amoled, forKey: "amoled")
            dress()
        }
    }
    /// What the phone itself is set to.
    var system = UIScreen.main.traitCollection.userInterfaceStyle {
        didSet { if system != oldValue { dress() } }
    }
    /// The hue of the playing cover.
    var tint: Tint? {
        didSet { if tint != oldValue { dress() } }
    }

    /// The colours of the app. They only change when one that shows does, since every view on screen is
    /// drawn anew for it.
    private(set) var tones = Tones(tint: nil, amoled: true)

    /// The same with the light theme's in any case, for a drawing that shows both.
    var samples: Tones { Tones(tint: adaptive ? tint : nil, amoled: amoled) }

    private init() { dress() }

    /// Whether the pages are light or dark.
    var style: UIUserInterfaceStyle {
        switch theme {
        case .system: system == .light ? .light : .dark
        case .dark: .dark
        case .light: .light
        }
    }

    private func dress() {
        let black = amoled && style == .dark
        let next = Tones(tint: adaptive && !black ? tint : nil, amoled: amoled)
        if next != tones { tones = next }
    }
}

/// The colours of the pages, each for a light and a dark surrounding. They are the desktop's neutral themes
/// with its wash of the cover's hue. The black theme has greys of its own and takes no wash.
struct Tones: Equatable {
    private let tint: Tint?
    private let amoled: Bool

    let background: Color
    let surface: Color
    let slab: Color
    let row: Color
    let ink: Color
    let title: Color
    let body: Color
    let muted: Color
    let faint: Color
    let hairline: Color
    let outline: Color

    /// How much of the cover's saturation goes into a ground and into a text.
    private static let ground: CGFloat = 0.5
    private static let text: CGFloat = 0.12

    static func == (one: Tones, other: Tones) -> Bool { one.tint == other.tint && one.amoled == other.amoled }

    init(tint: Tint?, amoled: Bool) {
        (self.tint, self.amoled) = (tint, amoled)
        /// A grey of the desktop's, from 0 to 255, with the hue of the cover washed in.
        func washed(_ grey: CGFloat, _ strength: CGFloat) -> UIColor {
            guard let tint else { return UIColor(white: grey / 255, alpha: 1) }
            return UIColor(
                Color(hue: tint.hue, saturation: min(0.7, tint.saturation * strength), lightness: grey / 255))
        }
        let ink = (
            dark: amoled ? .white : washed(0xfa, Self.text),
            light: washed(0x17, Self.text))
        /// The ink at an opacity, and at another one while the listener asks for more contrast.
        func inked(_ dark: CGFloat, _ light: CGFloat, contrast: CGFloat? = nil) -> Color {
            Color(UIColor { [ink] traits in
                let lit = traits.userInterfaceStyle == .light
                let strong = traits.accessibilityContrast == .high ? contrast : nil
                return (lit ? ink.light : ink.dark).withAlphaComponent(strong ?? (lit ? light : dark))
            })
        }
        if amoled {
            background = Color(dark: .black, light: washed(0xfa, Self.ground))
            surface = Color(dark: UIColor(red: 28 / 255, green: 28 / 255, blue: 31 / 255, alpha: 1), light: washed(0xed, Self.ground))
            slab = Color(dark: UIColor(red: 34 / 255, green: 34 / 255, blue: 37 / 255, alpha: 1), light: washed(0xe5, Self.ground))
            row = Color(dark: UIColor(red: 44 / 255, green: 44 / 255, blue: 46 / 255, alpha: 1), light: washed(0xf6, Self.ground))
        } else {
            background = Color(dark: washed(0x0b, Self.ground), light: washed(0xfa, Self.ground))
            surface = Color(dark: washed(0x17, Self.ground), light: washed(0xed, Self.ground))
            slab = Color(dark: washed(0x26, Self.ground), light: washed(0xe5, Self.ground))
            row = Color(dark: washed(0x26, Self.ground), light: washed(0xf6, Self.ground))
        }
        self.ink = inked(1, 1)
        title = inked(0.96, 1)
        body = inked(0.9, 0.9)
        muted = inked(0.64, 0.66, contrast: 0.84)
        faint = inked(0.45, 0.5, contrast: 0.7)
        hairline = inked(0.09, 0.12, contrast: 0.24)
        outline = inked(0.08, 0.1, contrast: 0.24)
    }
}

extension Color {
    /// A colour that is another one in a light surrounding than in a dark one.
    init(dark: UIColor, light: UIColor) {
        self.init(UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }
}

/// Gives the window its style, which its sheets, its menus and the clock over it take on, and tells
/// `Appearance` what the phone is set to. The clock turns light over the full player, so the window is dark
/// while that is open, and the pages under it say their own style.
struct WindowDress: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> DressView { DressView() }

    func updateUIView(_ view: DressView, context: Context) { view.style = style }

    final class DressView: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { if style != oldValue { window?.overrideUserInterfaceStyle = style } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            window.overrideUserInterfaceStyle = style
            guard let scene = window.windowScene else { return }
            // Much is placed by hand from the left, so a language written from the right turns only its texts.
            scene.traitOverrides.layoutDirection = .leftToRight
            Appearance.shared.system = scene.traitCollection.userInterfaceStyle
            scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (scene: UIWindowScene, _) in
                Appearance.shared.system = scene.traitCollection.userInterfaceStyle
            }
        }
    }
}
