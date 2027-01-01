import SwiftUI
import UIKit

/// An icon of the desktop app's own set, Lucide with Sonora's additions. The drawings are the
/// desktop's SVG files, shipped in the bundle and read once each.
struct Icon: View {
    let name: String
    var size: CGFloat = 20
    /// The width of the lines on Lucide's grid of 24. Nil keeps the drawing's own.
    var weight: CGFloat?
    /// Fills the inside of an outline too, as the skips are drawn.
    var solid = false

    init(_ name: String, size: CGFloat = 20, weight: CGFloat? = nil, solid: Bool = false) {
        self.name = name
        self.size = size
        self.weight = weight
        self.solid = solid
    }

    var body: some View {
        IconShape(path: IconBook.path(name, weight: weight, solid: solid))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The icon as a template picture, which is the only kind a system menu takes.
    @MainActor static func picture(_ name: String, size: CGFloat = 20) -> Image {
        Image(uiImage: IconBook.picture(name, size: size)).renderingMode(.template)
    }
}

/// A path on a grid of 24 stretched to whatever room it gets.
private struct IconShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        path.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 24, y: rect.height / 24))
    }
}

extension Label where Title == Text, Icon == Image {
    /// A menu entry with one of the app's icons.
    @MainActor init(_ title: String, icon: String) {
        self.init { Text(title) } icon: { SonoraIcon.picture(icon) }
    }
}

/// The icon view under a name that `Label`'s own `Icon` does not hide.
typealias SonoraIcon = Icon

/// The icons read so far, each as one outline to fill. Strokes become outlines and are joined, so
/// an icon drawn in a translucent colour shows no seams where its lines cross.
enum IconBook {
    private struct Key: Hashable {
        let name: String
        let weight: CGFloat?
        let solid: Bool
    }

    nonisolated(unsafe) private static var paths: [Key: Path] = [:]
    nonisolated(unsafe) private static var pictures: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func path(_ name: String, weight: CGFloat?, solid: Bool) -> Path {
        let key = Key(name: name, weight: weight, solid: solid)
        lock.lock()
        defer { lock.unlock() }
        if let known = paths[key] { return known }
        let read = read(name, weight: weight, solid: solid)
        paths[key] = read
        return read
    }

    @MainActor static func picture(_ name: String, size: CGFloat) -> UIImage {
        let key = "\(name)@\(size)"
        if let known = pictures[key] { return known }
        let path = path(name, weight: nil, solid: false)
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            context.cgContext.scaleBy(x: size / 24, y: size / 24)
            context.cgContext.addPath(path.cgPath)
            context.cgContext.fillPath()
        }.withRenderingMode(.alwaysTemplate)
        pictures[key] = drawn
        return drawn
    }

    private static func read(_ name: String, weight: CGFloat?, solid: Bool) -> Path {
        let folder = ["Icons", "Marks"].lazy.compactMap {
            Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: $0)
        }
        guard let file = folder.first,
            let data = try? Data(contentsOf: file)
        else {
            NSLog("icon %@ is missing", name)
            return Path()
        }
        let drawing = SVGDrawing(data)
        let stroke = StrokeStyle(lineWidth: weight ?? drawing.strokeWidth, lineCap: .round, lineJoin: .round)
        func outline(_ shapes: [Path]) -> Path {
            var joined = Path()
            for shape in shapes {
                if drawing.stroked {
                    joined = joined.union(shape.strokedPath(stroke))
                }
                if drawing.filled || !drawing.stroked || solid {
                    joined = joined.union(shape)
                }
            }
            return joined
        }
        var joined = outline(drawing.masked)
        for cut in drawing.cuts { joined = joined.subtracting(cut) }
        joined = joined.union(outline(drawing.shapes))
        let scale = 24 / max(drawing.size.width, drawing.size.height)
        return joined.applying(
            CGAffineTransform(
                translationX: (24 - drawing.size.width * scale) / 2, y: (24 - drawing.size.height * scale) / 2
            ).scaledBy(x: scale, y: scale))
    }
}

/// The part of SVG that Lucide's files and the services' marks use: paths, circles, rounded
/// rectangles and lines, and the mask that clears the way for the slash of an "off" icon.
private final class SVGDrawing: NSObject, XMLParserDelegate {
    private(set) var shapes: [Path] = []
    /// The shapes under the mask, and the lines the mask cuts out of them.
    private(set) var masked: [Path] = []
    private(set) var cuts: [Path] = []
    private(set) var size = CGSize(width: 24, height: 24)
    private(set) var strokeWidth: CGFloat = 2
    private(set) var stroked = false
    private(set) var filled = false
    /// Whether the parser is inside the mask itself.
    private var cutting = false
    /// Whether each open group lies under the mask.
    private var groups: [Bool] = []

    init(_ data: Data) {
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        func number(_ key: String) -> CGFloat { attributes[key].flatMap(Double.init).map { CGFloat($0) } ?? 0 }
        if name == "mask" { cutting = true }
        if cutting {
            // White keeps the drawing as it is, so only the black lines matter.
            if name == "path", attributes["stroke"] == "black" {
                let line = StrokeStyle(lineWidth: number("stroke-width"), lineCap: .round, lineJoin: .round)
                cuts.append(SVGPath(attributes["d"] ?? "").path.strokedPath(line))
            }
            return
        }
        if name == "g" { groups.append(attributes["mask"] != nil || groups.last == true) }
        func add(_ shape: Path) {
            if groups.last == true { masked.append(shape) } else { shapes.append(shape) }
        }
        if attributes["fill"] == "currentColor" { filled = true }
        if attributes["stroke"] == "currentColor" { stroked = true }
        if let width = attributes["stroke-width"].flatMap(Double.init) { strokeWidth = CGFloat(width) }
        switch name {
        case "svg":
            let box = attributes["viewBox"]?.split(separator: " ").compactMap { Double($0) } ?? []
            if box.count == 4 {
                size = CGSize(width: box[2], height: box[3])
            } else if number("width") > 0, number("height") > 0 {
                size = CGSize(width: number("width"), height: number("height"))
            }
        case "path":
            add(SVGPath(attributes["d"] ?? "").path.applying(Self.shift(attributes["transform"])))
        case "circle":
            let r = number("r")
            add(Path(ellipseIn: CGRect(x: number("cx") - r, y: number("cy") - r, width: r * 2, height: r * 2)))
        case "rect":
            let box = CGRect(x: number("x"), y: number("y"), width: number("width"), height: number("height"))
            add(Path(roundedRect: box, cornerRadius: number("rx"), style: .circular))
        case "line":
            add(
                Path {
                    $0.move(to: CGPoint(x: number("x1"), y: number("y1")))
                    $0.addLine(to: CGPoint(x: number("x2"), y: number("y2")))
                })
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "mask" { cutting = false } else if name == "g", !cutting { _ = groups.popLast() }
    }

    /// The move a `translate(x,y)` asks for, the only transform the marks carry.
    private static func shift(_ transform: String?) -> CGAffineTransform {
        guard let transform, transform.hasPrefix("translate("), let end = transform.firstIndex(of: ")") else {
            return .identity
        }
        let numbers = transform[..<end].dropFirst(10).split { $0 == "," || $0 == " " }.compactMap { Double($0) }
        return CGAffineTransform(translationX: numbers.first ?? 0, y: numbers.count > 1 ? numbers[1] : 0)
    }
}

/// Reads the `d` of an SVG path.
private struct SVGPath {
    private(set) var path = Path()
    private var text: [Character]
    private var at = 0

    init(_ data: String) {
        text = Array(data)
        read()
    }

    private mutating func skipSeparators() {
        while at < text.count, text[at] == " " || text[at] == "," || text[at].isNewline { at += 1 }
    }

    /// The next number, or nil when a command or the end comes first. SVG lets numbers run
    /// together, so a second point or a sign starts another one.
    private mutating func number() -> CGFloat? {
        skipSeparators()
        var digits = ""
        var pointed = false
        while at < text.count {
            let letter = text[at]
            if letter.isNumber {
                digits.append(letter)
            } else if letter == "-", digits.isEmpty {
                digits.append(letter)
            } else if letter == ".", !pointed {
                pointed = true
                digits.append(letter)
            } else {
                break
            }
            at += 1
        }
        return Double(digits).map { CGFloat($0) }
    }

    /// One of an arc's two flags, which may stand right against the number after it.
    private mutating func flag() -> Bool {
        skipSeparators()
        guard at < text.count else { return false }
        defer { at += 1 }
        return text[at] == "1"
    }

    private mutating func read() {
        var command: Character = "M"
        var here = CGPoint.zero
        var start = CGPoint.zero
        /// The second handle of the curve just drawn, which a smooth curve mirrors.
        var handle: CGPoint?
        while true {
            skipSeparators()
            guard at < text.count else { return }
            if text[at].isLetter {
                command = text[at]
                at += 1
            }
            let relative = command.isLowercase
            let base = relative ? here : .zero
            let mirrored = handle.map { CGPoint(x: 2 * here.x - $0.x, y: 2 * here.y - $0.y) } ?? here
            handle = nil
            switch command.uppercased() {
            case "M":
                guard let x = number(), let y = number() else { return }
                here = CGPoint(x: base.x + x, y: base.y + y)
                start = here
                path.move(to: here)
                command = relative ? "l" : "L"
            case "L":
                guard let x = number(), let y = number() else { return }
                here = CGPoint(x: base.x + x, y: base.y + y)
                path.addLine(to: here)
            case "H":
                guard let x = number() else { return }
                here.x = base.x + x
                path.addLine(to: here)
            case "V":
                guard let y = number() else { return }
                here.y = base.y + y
                path.addLine(to: here)
            case "C":
                guard let x1 = number(), let y1 = number(), let x2 = number(), let y2 = number(), let x = number(),
                    let y = number()
                else { return }
                here = CGPoint(x: base.x + x, y: base.y + y)
                let second = CGPoint(x: base.x + x2, y: base.y + y2)
                path.addCurve(to: here, control1: CGPoint(x: base.x + x1, y: base.y + y1), control2: second)
                handle = second
            case "S":
                guard let x2 = number(), let y2 = number(), let x = number(), let y = number() else { return }
                here = CGPoint(x: base.x + x, y: base.y + y)
                let second = CGPoint(x: base.x + x2, y: base.y + y2)
                path.addCurve(to: here, control1: mirrored, control2: second)
                handle = second
            case "A":
                guard let rx = number(), let ry = number(), let turn = number() else { return }
                let (large, sweep) = (flag(), flag())
                guard let x = number(), let y = number() else { return }
                let end = CGPoint(x: base.x + x, y: base.y + y)
                arc(from: here, to: end, rx: rx, ry: ry, turn: turn, large: large, sweep: sweep)
                here = end
            case "Z":
                path.closeSubpath()
                here = start
            default:
                return
            }
        }
    }

    /// An SVG arc as cubic curves, by the endpoint formulas of the SVG specification.
    private mutating func arc(
        from: CGPoint, to: CGPoint, rx: CGFloat, ry: CGFloat, turn: CGFloat, large: Bool, sweep: Bool
    ) {
        guard rx > 0, ry > 0, from != to else {
            path.addLine(to: to)
            return
        }
        let phi = turn * .pi / 180
        let (cosine, sine) = (cos(phi), sin(phi))
        let (dx, dy) = ((from.x - to.x) / 2, (from.y - to.y) / 2)
        let (x, y) = (cosine * dx + sine * dy, -sine * dx + cosine * dy)
        let stretch = max(1, sqrt(x * x / (rx * rx) + y * y / (ry * ry)))
        let (rx, ry) = (rx * stretch, ry * stretch)
        let top = rx * rx * ry * ry - rx * rx * y * y - ry * ry * x * x
        let factor = sqrt(max(0, top / (rx * rx * y * y + ry * ry * x * x))) * (large == sweep ? -1 : 1)
        let (cx, cy) = (factor * rx * y / ry, -factor * ry * x / rx)
        let centre = CGPoint(
            x: cosine * cx - sine * cy + (from.x + to.x) / 2, y: sine * cx + cosine * cy + (from.y + to.y) / 2)
        let first = atan2((y - cy) / ry, (x - cx) / rx)
        var spread = atan2((-y - cy) / ry, (-x - cx) / rx) - first
        if sweep, spread < 0 { spread += 2 * .pi }
        if !sweep, spread > 0 { spread -= 2 * .pi }

        func point(_ angle: CGFloat) -> CGPoint {
            CGPoint(
                x: centre.x + rx * cos(angle) * cosine - ry * sin(angle) * sine,
                y: centre.y + rx * cos(angle) * sine + ry * sin(angle) * cosine)
        }
        func slope(_ angle: CGFloat) -> CGPoint {
            CGPoint(
                x: -rx * sin(angle) * cosine - ry * cos(angle) * sine,
                y: -rx * sin(angle) * sine + ry * cos(angle) * cosine)
        }
        let pieces = max(1, Int((abs(spread) / (.pi / 2)).rounded(.up)))
        let step = spread / CGFloat(pieces)
        let reach = 4 / 3 * tan(step / 4)
        for piece in 0..<pieces {
            let (a, b) = (first + step * CGFloat(piece), first + step * CGFloat(piece + 1))
            let (p1, p2, s1, s2) = (point(a), point(b), slope(a), slope(b))
            path.addCurve(
                to: piece == pieces - 1 ? to : p2, control1: CGPoint(x: p1.x + s1.x * reach, y: p1.y + s1.y * reach),
                control2: CGPoint(x: p2.x - s2.x * reach, y: p2.y - s2.y * reach))
        }
    }
}
