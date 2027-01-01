import SwiftUI
import UIKit

/// The fixed looks of the app. Its colours are the ones `Appearance` has on, and those of the music come
/// from `Palette`.
enum Theme {
    @MainActor private static var tones: Tones { Appearance.shared.tones }
    @MainActor static var background: Color { tones.background }
    @MainActor static var surface: Color { tones.surface }
    /// The ground of what a finger lifts off a page.
    @MainActor static var slab: Color { tones.slab }
    /// The ground of a row in a grouped list, which stands out from `surface`.
    @MainActor static var row: Color { tones.row }
    /// White on dark and nearly black on light, for whatever is drawn at an opacity of its own.
    @MainActor static var ink: Color { tones.ink }
    @MainActor static var title: Color { tones.title }
    @MainActor static var body: Color { tones.body }
    @MainActor static var muted: Color { tones.muted }
    @MainActor static var faint: Color { tones.faint }
    @MainActor static var hairline: Color { tones.hairline }
    /// The line along the edge of a cover. A black cover would vanish on a black page without it and a white
    /// one on a light page.
    @MainActor static var outline: Color { tones.outline }

    /// The space between a page's edge and its content.
    static let gutter: CGFloat = 20
    static let cardWidth: CGFloat = 156
    /// The width of an artist's round picture on a shelf.
    static let face: CGFloat = 96
    /// The height of a row with a cover, from one cover to the next.
    static let pitch: CGFloat = 68
    static let art: CGFloat = 52
    /// How thick the outline of a cover is.
    static let rim: CGFloat = 1

    /// Gives UIKit's own bars the app's typeface, since SwiftUI's font does not reach them, and lets
    /// a control inside a list answer at the touch. A list would hold the touch back for a moment to
    /// see whether it scrolls, though it can take it back later as well. Only what lies in a view controller
    /// gets this. The list of a system menu lies in none, and an entry held there would light up twice.
    @MainActor static func install() {
        UIScrollView.appearance(whenContainedInInstancesOf: [UIViewController.self]).delaysContentTouches = false
        titleBars()
        NotificationCenter.default.addObserver(
            forName: UIAccessibility.boldTextStatusDidChangeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { titleBars() } }
    }

    /// Sets the titles of UIKit's bars in the weight `headline` has, Bold Text included. A bar takes this
    /// as it is made, so one already on screen keeps its weight until its sheet opens again.
    @MainActor private static func titleBars() {
        let face = UIAccessibility.isBoldTextEnabled ? "Inter-Bold" : "Inter-SemiBold"
        guard let font = UIFont(name: face, size: 17) else { return }
        UINavigationBar.appearance().titleTextAttributes = [.font: font]
    }
}

/// The height of a row with two lines, which grows once the listener's text size needs more than
/// the usual pitch.
@propertyWrapper
struct RowPitch: DynamicProperty {
    @ScaledMetric(relativeTo: .callout) private var lines: CGFloat = 40

    var wrappedValue: CGFloat { max(Theme.pitch, lines + 14) }
}

/// How round things are, by size. Nested corners are worked out from these.
enum Radius {
    static let hero: CGFloat = 28
    static let card: CGFloat = 18
    static let thumb: CGFloat = 12
}

extension Shape where Self == RoundedRectangle {
    /// A rectangle with the smooth corners the system draws.
    static func smooth(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

/// Apple's text styles set in Inter. Nothing else in the app picks a size.
///
/// The weight follows from what a text is. The name of a page, an album, an artist or the song in the full
/// player is bold. The heading of a section, the song in the bar and a large button are semibold. The name of
/// an item in a list or on a card and a small button are medium. Second lines, running text and the system's
/// list rows are regular.
enum TypeStyle {
    case largeTitle, title1, title2, title3, headline, body, callout, calloutMedium, calloutSemi
    case subhead, subheadMedium, subheadSemi, footnote, footnoteMedium, footnoteSemi
    case caption1, caption1Medium, caption2

    /// The face, the size, the line height, the tracking as a share of the size, and the system
    /// style whose Dynamic Type curve it follows.
    fileprivate var spec: (face: String, size: CGFloat, line: CGFloat, tracking: CGFloat, follows: Font.TextStyle) {
        switch self {
        case .largeTitle: ("Inter-Bold", 34, 41, -0.022, .largeTitle)
        case .title1: ("Inter-Bold", 28, 34, -0.020, .title)
        case .title2: ("Inter-Bold", 22, 28, -0.018, .title2)
        case .title3: ("Inter-SemiBold", 20, 25, -0.017, .title3)
        case .headline: ("Inter-SemiBold", 17, 22, -0.014, .headline)
        case .body: ("Inter-Regular", 17, 22, -0.014, .body)
        case .callout: ("Inter-Regular", 16, 21, -0.011, .callout)
        case .calloutMedium: ("Inter-Medium", 16, 21, -0.011, .callout)
        case .calloutSemi: ("Inter-SemiBold", 16, 21, -0.011, .callout)
        case .subhead: ("Inter-Regular", 15, 20, -0.008, .subheadline)
        case .subheadMedium: ("Inter-Medium", 15, 20, -0.008, .subheadline)
        case .subheadSemi: ("Inter-SemiBold", 15, 20, -0.008, .subheadline)
        case .footnote: ("Inter-Regular", 13, 18, -0.003, .footnote)
        case .footnoteMedium: ("Inter-Medium", 13, 18, -0.003, .footnote)
        case .footnoteSemi: ("Inter-SemiBold", 13, 18, -0.003, .footnote)
        case .caption1: ("Inter-Regular", 12, 16, 0, .caption)
        case .caption1Medium: ("Inter-Medium", 12, 16, 0, .caption)
        case .caption2: ("Inter-Regular", 11, 13, 0.006, .caption2)
        }
    }

    /// The size of the letters and the height of a line with the listener's text size at `type`.
    func line(at type: DynamicTypeSize) -> (size: CGFloat, height: CGFloat) {
        let spec = spec
        let follows: UIFont.TextStyle = switch spec.follows {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type))
        let size = UIFontMetrics(forTextStyle: follows).scaledValue(for: spec.size, compatibleWith: traits)
        return (size, size * 1.21 + max(0, spec.line - spec.size * 1.21))
    }
}

extension View {
    /// Sets text in one of the app's styles, with the line height and tracking that belong to it.
    func type(_ style: TypeStyle) -> some View { modifier(Typeset(style: style)) }
}

private struct Typeset: ViewModifier {
    let style: TypeStyle

    @Environment(\.legibilityWeight) private var legibility

    func body(content: Content) -> some View {
        let spec = style.spec
        // Inter's own line is 1.21 of its size. The rest of the style's line height goes between
        // the lines and around them.
        let rest = max(0, spec.line - spec.size * 1.21)
        content
            .font(.custom(legibility == .bold ? bolder(spec.face) : spec.face, size: spec.size, relativeTo: spec.follows))
            .tracking(spec.size * spec.tracking)
            .lineSpacing(rest)
            .padding(.vertical, rest / 2)
    }

    /// The face Bold Text asks for, which the system only finds by itself for its own typeface.
    private func bolder(_ face: String) -> String {
        face == "Inter-SemiBold" || face == "Inter-Bold" ? "Inter-Bold" : "Inter-SemiBold"
    }
}

extension Font {
    /// Inter at a size that still follows Dynamic Type, for the sign-in pages and the lyrics.
    static func inter(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face = switch weight {
        case .bold, .heavy, .black: "Inter-Bold"
        case .semibold: "Inter-SemiBold"
        case .medium: "Inter-Medium"
        default: "Inter-Regular"
        }
        return .custom(face, size: size, relativeTo: .body)
    }
}

/// The hue that leads in a cover, with its saturation there. Both go from 0 to 1.
struct Tint: Equatable {
    let hue: CGFloat
    let saturation: CGFloat
}

/// The colours one cover gives the app, light ones on dark and dark ones on light.
struct Palette: Equatable {
    /// The hue they come from, or nil for the neutral ones.
    let tint: Tint?
    /// What Play, the selected tab and the playing title are drawn in.
    let accent: Color
    /// The text on top of the accent.
    let ink: Color

    /// What a cover with no hue of its own gives, and what shows before any cover loaded.
    static let neutral = Palette(nil)

    init(_ tint: Tint?) {
        self.tint = tint
        guard let tint else {
            accent = Color(dark: UIColor(white: 0.95, alpha: 1), light: UIColor(white: 0.09, alpha: 1))
            ink = Color(dark: UIColor(white: 0.04, alpha: 1), light: UIColor(white: 0.98, alpha: 1))
            return
        }
        func shade(_ saturation: CGFloat, _ lightness: CGFloat) -> UIColor {
            UIColor(Color(hue: tint.hue, saturation: saturation, lightness: lightness))
        }
        let vivid = min(max(tint.saturation, 0.6), 0.86)
        accent = Color(dark: shade(vivid, 0.72), light: shade(vivid, 0.42))
        ink = Color(dark: shade(0.42, 0.055), light: shade(min(tint.saturation, 0.25), 0.98))
    }

    static func == (one: Palette, other: Palette) -> Bool { one.tint == other.tint }
}

extension Color {
    /// A colour from its hue, saturation and lightness, each from 0 to 1.
    init(hue: CGFloat, saturation: CGFloat, lightness: CGFloat) {
        let brightness = lightness + saturation * min(lightness, 1 - lightness)
        let chroma = brightness > 0 ? 2 * (1 - lightness / brightness) : 0
        self.init(hue: hue, saturation: chroma, brightness: brightness)
    }
}

extension Palette {
    private static let bins = 24
    private static let samples = 6000
    private static let minSaturation: CGFloat = 0.14
    private static let minLightness: CGFloat = 0.10
    private static let maxLightness: CGFloat = 0.94

    /// Reads the leading hue of a cover the way the desktop app does: pixels vote for one of 24
    /// hue bins, weighted by saturation and lifted by lightness, so the little light colour on a
    /// dark cover wins over the black around it.
    static func of(_ image: UIImage) -> Palette {
        guard let pixels = image.sampledPixels(side: 80) else { return .neutral }
        var weight = [CGFloat](repeating: 0, count: bins)
        var x = [CGFloat](repeating: 0, count: bins)
        var y = [CGFloat](repeating: 0, count: bins)
        var saturation = [CGFloat](repeating: 0, count: bins)
        var sampled: CGFloat = 0

        let count = pixels.count / 4
        let stride = max(1, count / samples)
        var index = 0
        while index < count {
            let offset = index * 4
            index += stride
            guard pixels[offset + 3] >= 128 else { continue }
            sampled += 1
            let (h, s, l) = hsl(
                CGFloat(pixels[offset]) / 255, CGFloat(pixels[offset + 1]) / 255, CGFloat(pixels[offset + 2]) / 255)
            guard s >= minSaturation, l >= minLightness, l <= maxLightness else { continue }
            let bin = min(bins - 1, Int(h * CGFloat(bins)))
            let vote = s * (0.3 + 0.7 * l)
            weight[bin] += vote
            x[bin] += cos(h * 2 * .pi) * vote
            y[bin] += sin(h * 2 * .pi) * vote
            saturation[bin] += s * vote
        }

        func score(_ bin: Int) -> CGFloat {
            weight[bin] + (weight[(bin + bins - 1) % bins] + weight[(bin + 1) % bins]) * 0.5
        }
        guard let peak = (0..<bins).max(by: { score($0) < score($1) }),
            score(peak) >= max(sampled * 0.01, 25)
        else { return .neutral }

        let cluster = [peak, (peak + bins - 1) % bins, (peak + 1) % bins]
        let total = cluster.reduce(0) { $0 + weight[$1] }
        guard total > 0 else { return .neutral }
        let angle = atan2(cluster.reduce(0) { $0 + y[$1] }, cluster.reduce(0) { $0 + x[$1] })
        let hue = (angle < 0 ? angle + 2 * .pi : angle) / (2 * .pi)
        let vivid = cluster.reduce(0) { $0 + saturation[$1] } / total

        return Palette(Tint(hue: hue, saturation: vivid))
    }

    private static func hsl(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let high = max(r, g, b)
        let low = min(r, g, b)
        let l = (high + low) / 2
        guard high > low else { return (0, 0, l) }
        let spread = high - low
        let s = l > 0.5 ? spread / (2 - high - low) : spread / (high + low)
        var h: CGFloat
        switch high {
        case r: h = (g - b) / spread + (g < b ? 6 : 0)
        case g: h = (b - r) / spread + 2
        default: h = (r - g) / spread + 4
        }
        h /= 6
        return (h, s, l)
    }
}

extension UIImage {
    /// The picture drawn small as RGBA bytes, which is all a palette needs.
    func sampledPixels(side: Int) -> [UInt8]? {
        guard let source = cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}

extension UIImage {
    /// The picture blurred until only its light is left, with its colours lifted by `vivid`. It is
    /// small, and the screen's own smooth scaling does the rest of the blur for free. Bright light is
    /// held back, so white words read over a white cover's too.
    func softened(vivid: CGFloat = 1.5) -> UIImage? {
        let side = 40
        guard let source = sampledPixels(side: side) else { return nil }
        var plane = source.map { CGFloat($0) }
        let reach = 5
        /// One pass of a box blur along a line of pixels, with the ends held.
        func pass(_ from: [CGFloat], step: Int, across: Int) -> [CGFloat] {
            var into = from
            for line in 0..<side {
                for at in 0..<side {
                    for channel in 0..<3 {
                        var sum: CGFloat = 0
                        for shift in -reach...reach {
                            let near = min(side - 1, max(0, at + shift))
                            sum += from[(line * across + near * step) * 4 + channel]
                        }
                        into[(line * across + at * step) * 4 + channel] = sum / CGFloat(reach * 2 + 1)
                    }
                }
            }
            return into
        }
        for _ in 0..<3 {
            plane = pass(plane, step: 1, across: side)
            plane = pass(plane, step: side, across: 1)
        }
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for index in 0..<side * side {
            let (r, g, b) = (plane[index * 4], plane[index * 4 + 1], plane[index * 4 + 2])
            let grey = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let held = grey > 100 ? (100 + (grey - 100) * 0.34) / grey : 1
            for (channel, value) in [r, g, b].enumerated() {
                pixels[index * 4 + channel] = UInt8(min(255, max(0, (grey + (value - grey) * vivid) * held)))
            }
        }
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .makeImage()
        }
        return drawn.map { UIImage(cgImage: $0) }
    }
}

/// A number moved from `a` to `b` by `t`.
func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// How far `p` is through the stretch from `a` to `b`, from 0 to 1 and eased at both ends.
func segment(_ p: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    let t = min(1, max(0, (p - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

/// A length of time as a player shows it, `3:07` or `1:02:45`.
func clock(_ seconds: TimeInterval) -> String {
    let total = Int(max(0, seconds.rounded(.down)))
    let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, rest)
        : String(format: "%d:%02d", minutes, rest)
}

extension UInt64 {
    /// `seconds` in whole milliseconds, held to what fits. A plain conversion of a number that does not ends the app.
    init(milliseconds seconds: TimeInterval) {
        let exact = seconds * 1000
        self = exact >= 0x1p64 ? .max : exact > 0 ? UInt64(exact) : 0
    }
}

/// A total running time as a page's meta line shows it, `43m` or `1h 08m`.
func runtime(_ milliseconds: UInt64) -> String {
    let minutes = Int(milliseconds / 60000)
    return minutes >= 60 ? Words.runtimeHours(hours: minutes / 60, minutes: String(format: "%02d", minutes % 60))
        : Words.runtimeShort(minutes: max(1, minutes))
}

/// A count as short as it can be, `812`, `1.2K` or `34M`. A server can name any count, and ten times the largest does
/// not fit.
func short(_ count: UInt64) -> String {
    func scaled(_ unit: UInt64) -> String {
        let tenths = count / (unit / 10)
        return tenths % 10 == 0 || tenths >= 100 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }
    if count < 1000 { return "\(count)" }
    return count < 1_000_000
        ? Words.commentsCountThousands(value: scaled(1000)) : Words.commentsCountMillions(value: scaled(1_000_000))
}

/// How long ago something was written, given in seconds since 1970, no closer than the services tell it.
func age(of written: Int64, at now: Date = .now) -> String {
    let minutes = max(0, Int64(now.timeIntervalSince1970) - written) / 60
    let (hours, days) = (minutes / 60, minutes / (60 * 24))
    if minutes == 0 { return Words.dateJustNow }
    if hours == 0 { return Words.commentsAgeMinutes(minutes) }
    if days == 0 { return Words.commentsAgeHours(hours) }
    if days < 7 { return Words.commentsAgeDays(days) }
    if days < 30 { return Words.commentsAgeWeeks(days / 7) }
    if days < 365 { return Words.commentsAgeMonths(days / 30) }
    return Words.commentsAgeYears(days / 365)
}
