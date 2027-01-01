import SwiftUI
import UIKit

/// The ground of a genre's tile. A picture melts into its own blurred light where the name lies. A genre
/// without a picture has a light of its own behind reeded glass. Each ground is drawn once as a picture,
/// so a grid of them scrolls for free.
enum GenreGround {
    /// The width of one rib.
    private static let rib: CGFloat = 12.5
    /// How many times wider a rib sees than it is.
    private static let sight: CGFloat = 7.4

    nonisolated(unsafe) private static let made: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 << 20
        return cache
    }()

    private static func key(_ genre: Genre, _ size: CGSize) -> NSString {
        "\(genre.cover ?? "")#\(genre.name)#\(Int(size.width))x\(Int(size.height))" as NSString
    }

    /// The ground of a genre if it was drawn already.
    static func ready(_ genre: Genre, _ size: CGSize) -> UIImage? { made.object(forKey: key(genre, size)) }

    /// Draws the ground of a genre away from the main thread. One whose picture does not load gets a light
    /// for now, and another try the next time it is asked for.
    static func draw(_ genre: Genre, _ size: CGSize, scale: CGFloat) async -> UIImage? {
        if let ready = ready(genre, size) { return ready }
        let picture = genre.cover == nil ? nil : await ImageStore.shared.image(for: genre.cover)
        guard !Task.isCancelled, size.width > 1, size.height > 1 else { return nil }
        let name = genre.name
        let drawn = await Task.detached(priority: .userInitiated) {
            picture.flatMap { melted($0, size, scale) } ?? lit(name, size, scale)
        }.value
        if picture != nil || genre.cover == nil {
            made.setObject(drawn, forKey: key(genre, size), cost: Int(size.width * size.height * scale * scale * 4))
        }
        return drawn
    }

    private static func canvas(_ size: CGSize, _ scale: CGFloat, _ draw: (CGContext, CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { made in
            made.cgContext.interpolationQuality = .high
            draw(made.cgContext, CGRect(origin: .zero, size: size))
        }
    }

    private static func melted(_ picture: UIImage, _ size: CGSize, _ scale: CGFloat) -> UIImage? {
        let part = max(size.width / max(1, picture.size.width), size.height / max(1, picture.size.height))
        let whole = CGSize(width: picture.size.width * part, height: picture.size.height * part)
        let middle = CGPoint(x: (size.width - whole.width) / 2, y: (size.height - whole.height) / 2)
        let clear = canvas(size, scale) { _, _ in picture.draw(in: CGRect(origin: middle, size: whole)) }
        // Scaled down and up again, which blurs it a little.
        let hazy = canvas(size, 0.25) { _, area in clear.draw(in: area) }
        guard let soft = clear.softened() else { return nil }
        return canvas(size, scale) { context, area in
            clear.draw(in: area)
            layer(context, area, from: 0.36, to: 0.58) { hazy.draw(in: area) }
            layer(context, area, from: 0.46, to: 0.74) { soft.draw(in: area) }
            // A black picture would vanish on a black page.
            context.setFillColor(UIColor(white: 1, alpha: 0.055).cgColor)
            context.fill(area)
            ramp(context, area, from: 0.38, to: 0.74, dark: 0.42)
        }
    }

    private static func lit(_ name: String, _ size: CGSize, _ scale: CGFloat) -> UIImage {
        let light = GenreLight(name).picture()
        return canvas(size, scale) { context, area in
            ribs(context, area, of: light)
            shade(context, area)
            ramp(context, area, from: 0.45, to: 1, dark: 0.34)
        }
    }

    /// What `picture` looks like through the ribs. Each one is a lens that turns what it sees round.
    private static func ribs(_ context: CGContext, _ area: CGRect, of picture: UIImage) {
        each(area) { slot in
            context.saveGState()
            context.clip(to: slot)
            context.translateBy(x: slot.midX, y: 0)
            context.scaleBy(x: -1 / sight, y: 1)
            context.translateBy(x: -slot.midX, y: 0)
            // The outer ribs look past the picture, where its own edge goes on.
            picture.draw(in: area.insetBy(dx: -slot.width * sight / 2, dy: 0))
            context.restoreGState()
        }
    }

    /// The light and the dark side of every rib.
    private static func shade(_ context: CGContext, _ area: CGRect) {
        let tones: [(CGFloat, CGFloat, CGFloat)] = [
            (0, 0, 0.08), (0.08, 1, 0.07), (0.5, 1, 0), (0.5, 0, 0), (0.92, 0, 0.13), (1, 0, 0.2),
        ]
        let colors = tones.map { UIColor(white: $0.1, alpha: $0.2).cgColor } as CFArray
        guard let blend = CGGradient(colorsSpace: nil, colors: colors, locations: tones.map(\.0)) else { return }
        each(area) { slot in
            context.saveGState()
            context.clip(to: slot)
            context.drawLinearGradient(
                blend, start: CGPoint(x: slot.minX, y: 0), end: CGPoint(x: slot.maxX, y: 0), options: [])
            context.restoreGState()
        }
    }

    private static func each(_ area: CGRect, _ act: (CGRect) -> Void) {
        let count = max(1, (area.width / rib).rounded())
        let width = area.width / count
        for index in 0..<Int(count) {
            act(CGRect(x: CGFloat(index) * width, y: 0, width: width, height: area.height))
        }
    }

    /// Draws something that comes in from nothing between two heights, given as shares of the area.
    private static func layer(
        _ context: CGContext, _ area: CGRect, from top: CGFloat, to bottom: CGFloat, _ draw: () -> Void
    ) {
        context.saveGState()
        context.beginTransparencyLayer(in: area, auxiliaryInfo: nil)
        draw()
        context.setBlendMode(.destinationIn)
        ramp(context, area, from: top, to: bottom, dark: 1)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Lays black over the area that comes in between two heights and stays as dark below them.
    private static func ramp(_ context: CGContext, _ area: CGRect, from top: CGFloat, to bottom: CGFloat, dark: CGFloat) {
        let steps = (0...8).map { CGFloat($0) / 8 }
        let colors = steps.map { UIColor(white: 0, alpha: segment($0, 0, 1) * dark).cgColor } as CFArray
        guard let blend = CGGradient(colorsSpace: nil, colors: colors, locations: steps) else { return }
        context.drawLinearGradient(
            blend, start: CGPoint(x: 0, y: area.height * top), end: CGPoint(x: 0, y: area.height * bottom),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

/// The light behind the glass of a genre that has no picture. It comes from the name alone, so a genre
/// looks the same everywhere, and its hue from the name's place in the alphabet, so a sorted list runs
/// through the colours in order.
struct GenreLight {
    /// In degrees.
    private let hue: CGFloat
    private let near: CGPoint
    private let far: CGPoint

    init(_ name: String) {
        // The hash of the standard library is another one at every start.
        let sum = name.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let chance = CGFloat(sum % 9973) / 9973
        let letters = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).unicodeScalars
            .prefix(2).map { Int($0.value) - 97 }
        var place = chance
        if let first = letters.first, (0..<26).contains(first) {
            let next = letters.count > 1 ? min(25, max(0, letters[1])) : 0
            place = CGFloat(first * 26 + next) / 676
        }
        hue = 20 + place * 320
        let turn = chance * 2 * .pi
        near = CGPoint(x: 0.5 + 0.42 * cos(turn), y: 0.42 + 0.4 * sin(turn))
        far = CGPoint(x: 0.5 - 0.45 * cos(turn + 0.6), y: 0.5 - 0.4 * sin(turn + 0.6))
    }

    /// Two soft lights on a dark ground, small enough to be drawn in no time. The screen scales it smoothly.
    func picture() -> UIImage {
        let (width, height) = (44, 28)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let u = (CGFloat(x) + 0.5) / CGFloat(width)
                let v = (CGFloat(y) + 0.5) / CGFloat(height)
                let p = exp(-((u - near.x) * (u - near.x) * 3.4 + (v - near.y) * (v - near.y) * 3))
                let q = exp(-((u - far.x) * (u - far.x) * 4 + (v - far.y) * (v - far.y) * 4))
                let color = Self.oklch(0.2 + 0.5 * p + 0.14 * q, 0.06 + 0.1 * p + 0.07 * q, hue + 34 * q - 22 * p)
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = color[channel] }
            }
        }
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .makeImage()
        }
        return drawn.map { UIImage(cgImage: $0) } ?? UIImage()
    }

    /// A colour from OKLCH, where equal lightness looks equally light in every hue.
    private static func oklch(_ light: CGFloat, _ chroma: CGFloat, _ degrees: CGFloat) -> [UInt8] {
        let angle = degrees * .pi / 180
        let (a, b) = (chroma * cos(angle), chroma * sin(angle))
        let l = pow(light + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(light - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(light - 0.0894841775 * a - 1.291485548 * b, 3)
        let red = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let green = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let blue = -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
        return [red, green, blue].map { value in
            let curved = value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
            return UInt8(min(255, max(0, curved * 255)))
        }
    }
}
