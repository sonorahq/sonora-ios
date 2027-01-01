import SwiftUI

/// How the bar is put together. It is a setting of the phone.
enum BarLook: String, CaseIterable {
    /// One slab with the song above the tabs, in a hollow of its own.
    case together
    /// The same slab without the hollow.
    case plain
    /// The song and the tabs in a piece of glass each, one above the other, as in Apple Music. The search
    /// has a round one of its own beside the tabs.
    case separate

    var title: String {
        switch self {
        case .together: Words.barTogether
        case .plain: Words.barPlain
        case .separate: Words.barSeparate
        }
    }

    /// The tabs that share a piece of the bar. A lens goes over these.
    var row: [TabID] { self == .separate ? [.home, .new, .library] : TabID.allCases }

    /// The room pages keep free at their end, up to a little over the bar.
    var room: CGFloat {
        switch self {
        case .together: 132
        case .plain: 128
        case .separate: 137
        }
    }
}

/// Where every part of the bar stands on a screen of `size`, for any point between its poses. The
/// bar and the player read the same numbers, so the player grows out of exactly what is drawn.
struct BarGeometry {
    let size: CGSize
    /// 0 is the open bar, 1 the folded one.
    let fold: CGFloat
    /// Whether the song row is there, from 0 with nothing playing to 1.
    let song: CGFloat
    var look = BarLook.together
    /// How far the lens over the tabs is lifted. The piece with the tabs swells a little along with it.
    var lift: CGFloat = 0
    /// 1 while the search is open, which stands apart from the tabs.
    var apart: CGFloat = 0
    /// How far the names have made room for the button for the devices, from 0 to 1.
    var away: CGFloat = 0

    /// The space between the slab and three edges of the screen.
    private static let edge: CGFloat = 14
    /// The side of the folded slab, and of the drop beside it.
    private static let low: CGFloat = 60
    /// The height of the hollow, and how far it stands from the edges of the slab.
    private static let hollow: CGFloat = 48
    private static let rim: CGFloat = 16

    /// The measures of the system's tab bar and of what lies over it, read off a `UITabBarController` with
    /// a bottom accessory and a search tab on iOS 27. That keeps the search in the open bar, and the round
    /// button for it is as high as the bar. The song and the folded bar are 48 high there, which leaves
    /// too little for the cover, so they are 56 here around the same middle.
    private enum System {
        /// From the edges of the screen to the open bar and to the folded one.
        static let edge: CGFloat = 21
        static let foldedEdge: CGFloat = 24
        static let tabs: CGFloat = 62
        /// The height of the song's piece, and of everything in the folded bar.
        static let song: CGFloat = 56
        static let gap: CGFloat = 8
        /// The middle of the folded tabs, counted from the side of the screen.
        static let middle: CGFloat = foldedEdge + song / 2
        /// Where the song begins beside the folded tabs.
        static let beside: CGFloat = 90
        /// From the edge of the tabs to the pill behind the current one, and the least room between two.
        static let rim: CGFloat = 4
        static let between: CGFloat = 6
        /// From the top of the tabs to the middle of an icon.
        static let icon: CGFloat = 24
        /// How much the lifted lens grows both ways, and the bar with it as a share. The system's bar grows
        /// twice as much, which would run into the search.
        static let lens: CGFloat = 16
        static let swell: CGFloat = 0.02
    }
    /// From the middle of an icon to the middle of its caption.
    static let caption: CGFloat = 21

    /// The cover of the song and how round it is. The song in a hollow or a piece of its own has less room.
    var art: CGFloat {
        switch look {
        case .together: 36
        case .plain, .separate: 40
        }
    }
    var artRadius: CGFloat {
        switch look {
        case .together: 10
        case .plain, .separate: Radius.thumb
        }
    }
    /// From the cover to the names.
    var artGap: CGFloat { look == .separate ? 10 : 12 }
    /// The width of a button beside the song.
    var button: CGFloat { look == .separate ? 44 : 46 }
    /// How much of the heart shows. Between the tabs and the search there is no room for it.
    var heartLight: CGFloat { look == .separate ? 1 - segment(fold, 0, 0.3) : 1 }
    /// The middle of the button for playing, and of the heart before it. The heart of a bar in two pieces
    /// draws in to that button as it folds and leaves its room to the names.
    var play: CGFloat { row.maxX - button / 2 }
    var heart: CGFloat { play - stride }
    /// The same of the button for the devices before the heart. It comes once the names are out of its way.
    var devices: CGFloat { heart - stride }
    var devicesLight: CGFloat { heartLight * segment(away, 0.7, 1) }
    /// From one button to the next, which the folded bar in two pieces takes back.
    private var stride: CGFloat { button * (look == .separate ? 1 - aside : 1) }
    /// Where the names have to end.
    var tail: CGFloat { mix(heart, devices, away) - button / 2 }
    /// From the end of a piece that is round all the way, with this radius, to the cover in it. The gap
    /// at the cover's corners is then the one above and below it.
    private func inset(in round: CGFloat) -> CGFloat { round - artRadius }
    /// How far a song in a piece of its own comes up while it fades in.
    private static let rise: CGFloat = 10

    /// How far the bar has moved aside, which leads, and how far it has come down, which follows. A
    /// song in a piece of its own waits until the tabs have made room, so the two never touch.
    private var aside: CGFloat { segment(fold, 0, look == .separate ? 0.55 : 0.7) }
    private var down: CGFloat { segment(fold, look == .separate ? 0.42 : 0.22, 1) }

    /// How much of the song shows. Together it waits until the bar has grown around it.
    var light: CGFloat { segment(song, look == .separate ? 0 : 0.5, 1) }
    /// The same of the glass it lies on. A song that arrives brings a piece of its own along.
    var ground: CGFloat { look == .separate ? light : 1 }

    /// The piece with the song in it, which the player grows out of. Together it has the tabs too, and
    /// without a song it is all there is.
    var main: CGRect {
        if look == .separate {
            let left = mix(System.edge, System.beside, aside)
            let right = size.width - mix(System.edge, System.beside, aside)
            let below = mix(System.edge + System.tabs + System.gap, System.foldedEdge, down)
            let top = size.height - below - System.song + Self.rise * (1 - song)
            return CGRect(x: left, y: top, width: right - left, height: System.song)
        }
        let height = mix(mix(Self.low, look == .together ? 128 : 124, song), Self.low, down)
        let left = mix(Self.edge, mix(Self.edge, 84, song), aside)
        let right = mix(size.width - Self.edge, mix(Self.edge + Self.low, size.width - Self.edge, song), aside)
        return CGRect(x: left, y: size.height - Self.edge - height, width: right - left, height: height)
    }

    /// The bar on its way to the player, which fills the screen. Over the tabs in a piece of their own it
    /// comes down to the end of the screen early, while they fade.
    func slab(open: CGFloat) -> CGRect {
        let grown = mix(main, CGRect(origin: .zero, size: size), open)
        let floor = look == .separate ? mix(main.maxY, size.height, 1 - pow(1 - open, 5)) : grown.maxY
        return CGRect(x: grown.minX, y: grown.minY, width: grown.width, height: floor - grown.minY)
    }

    var radius: CGFloat { look == .separate ? System.song / 2 : mix(mix(30, 40, song), 30, down) }

    /// The drop with the current tab in it. Together it comes off the bar and hides inside the open
    /// one, and separate it is what the piece with the tabs draws together into.
    var drop: CGRect {
        if look == .separate {
            let edge = mix(System.edge, System.foldedEdge, aside)
            let height = mix(System.tabs, System.song, aside)
            let width = mix(tabsWidth, System.song, aside)
            return CGRect(x: edge, y: size.height - edge - height, width: width, height: height)
                .insetBy(dx: width * (1 - swell) / 2, dy: height * (1 - swell) / 2)
        }
        let side = mix(46, Self.low, segment(fold, 0.1, 0.8))
        return CGRect(x: 44 - side / 2, y: size.height - 44 - side / 2, width: side, height: side)
    }

    /// The width of the open piece with the tabs, which ends short of the search.
    private var tabsWidth: CGFloat { size.width - System.edge * 2 - System.tabs - System.gap }

    /// The round button for the search, or nothing where that is one of the tabs in the slab.
    var search: CGRect? {
        guard look == .separate else { return nil }
        let edge = mix(System.edge, System.foldedEdge, aside)
        let side = mix(System.tabs, System.song, aside)
        return CGRect(x: size.width - edge - side, y: size.height - edge - side, width: side, height: side)
    }

    /// How large the piece with the tabs is under a lifted lens.
    var swell: CGFloat { look == .separate ? 1 + System.swell * lift : 1 }

    /// The hollow the song lies in, in the bar as it is drawn at `slab`. It grows into the whole of a
    /// folding bar while it fades, so the glass itself has one colour throughout.
    func field(in slab: CGRect) -> CGRect {
        let open = CGRect(
            x: slab.minX + Self.rim, y: slab.minY + Self.rim, width: slab.width - Self.rim * 2, height: Self.hollow)
        return mix(open, slab, down)
    }
    var fieldLight: CGFloat { look == .together ? light * (1 - down) : 0 }

    /// The pill behind the current tab, which lifts as a lens. `place` counts tabs from the left and may
    /// lie between two. In the folded bar it is as large as the drop, and there is none while the search is open.
    func pill(at place: CGFloat) -> CGRect {
        let open = CGSize(width: pillWidth, height: System.tabs - System.rim * 2)
        let (width, height) = (mix(open.width, drop.width, aside), mix(open.height, drop.height, aside))
        let x = mix(spread(inset + step * place), System.middle, aside)
        let there = 1 - min(1, max(0, apart))
        let grown = CGSize(width: (width + System.lens * lift) * there, height: (height + System.lens * lift) * there)
        return CGRect(x: x - grown.width / 2, y: drop.midY - grown.height / 2, width: grown.width, height: grown.height)
    }
    /// How much of the pill and of the captions shows.
    var pillLight: CGFloat { look == .separate ? (1 - segment(fold, 0, 0.35)) * (1 - apart) : 0 }
    var captionLight: CGFloat { look == .separate ? 1 - segment(fold, 0, 0.22) : 0 }
    private var pillWidth: CGFloat {
        (tabsWidth - System.rim * 2 + System.between) / CGFloat(look.row.count) - System.between
    }
    /// Where something at `x` in the piece with the tabs is once that has swollen.
    private func spread(_ x: CGFloat) -> CGFloat {
        let middle = System.edge + tabsWidth / 2
        return middle + (x - middle) * swell
    }

    /// How much of a drop made of glass shows. It goes as soon as the bar covers it, since the end of a
    /// spring would leave its rim there for a while.
    var bead: CGFloat { look == .separate ? 1 : segment(fold, 0.09, 0.16) }

    /// The drop or the search beside a bar that is drawn at `slab` on its way to the player. With `out` at
    /// 0 it is wholly under the bar, and with 1 it is in its own place.
    func bead(_ piece: CGRect, beside slab: CGRect, out: CGFloat) -> CGRect {
        let rim: CGFloat = 3
        let across = max(slab.minX + rim, min(piece.minX, slab.maxX - rim - piece.width))
        let under = CGPoint(x: across, y: min(piece.minY, slab.maxY - rim - piece.height))
        return CGRect(origin: CGPoint(x: mix(under.x, piece.minX, out), y: mix(under.y, piece.minY, out)), size: piece.size)
    }

    /// The line of the song, from the left of its cover to the end of the last button.
    var row: CGRect {
        if look == .separate {
            let left = main.minX + inset(in: System.song / 2)
            return CGRect(x: left, y: main.midY - art / 2, width: main.maxX - 8 - left, height: art)
        }
        let left = mix(column - art / 2, 84 + inset(in: Self.low / 2), aside)
        let middle = mix(look == .together ? 102 : 100, 44, down)
        let end = size.width - mix(look == .together ? 32 : column - button / 2, 20, down)
        return CGRect(x: left, y: size.height - middle - art / 2, width: end - left, height: art)
    }

    /// From the side of the screen to the middle of the cover in the open slab.
    private var column: CGFloat {
        look == .together ? Self.edge + Self.rim + inset(in: Self.hollow / 2) + art / 2 : Self.edge + 20 + art / 2
    }

    /// From the side of the screen to the middle of the first tab. In a slab the tabs at the ends line up
    /// with the cover and the last button.
    private var inset: CGFloat {
        switch look {
        case .together: 57
        case .plain: column
        case .separate: System.edge + System.rim + pillWidth / 2
        }
    }
    /// From the middle of one tab to the middle of the next in the open bar.
    var step: CGFloat {
        look == .separate ? pillWidth + System.between : (size.width - inset * 2) / CGFloat(look.row.count - 1)
    }

    /// Which place in the row of tabs is under `x`, for a lens that follows a finger.
    func place(at x: CGFloat) -> CGFloat {
        min(CGFloat(look.row.count - 1), max(0, (x - inset) / step))
    }

    func icon(_ tab: TabID, selected: Bool) -> (centre: CGPoint, scale: CGFloat, opacity: CGFloat) {
        let home = inset + step * CGFloat(tab.rawValue)
        let gone = segment(fold, 0, 0.34)
        if tab == .search, let search { return (CGPoint(x: search.midX, y: search.midY), 1, 1) }
        if look == .separate {
            // They draw together with their piece, and its end passes the last ones before they are gone.
            let x = mix(spread(home), System.middle, aside)
            let y = drop.minY + mix(System.icon * swell, drop.height / 2, aside)
            let light = selected ? 1 : (1 - gone) * segment(drop.maxX - x, 14, 40)
            return (CGPoint(x: x, y: y), swell * (selected ? 1 : mix(1, 0.6, gone)), light)
        }
        // The end of a bar without a song passes the icons before the fold has taken them.
        let covered = segment(main.maxX - home, 14, 40)
        let level = look == .together ? mix(44, 50, song) : 44
        let y = size.height - level
        let turned = segment(fold, 0, 0.6)
        return selected
            ? (CGPoint(x: mix(home, 44, turned), y: size.height - mix(level, 44, turned)), 1, 1)
            : (CGPoint(x: home, y: y), mix(1, 0.6, gone), (1 - gone) * covered)
    }

    /// The tab whose icon is nearest to `x`.
    func tab(at x: CGFloat) -> TabID { look.row[Int(place(at: x).rounded())] }
}

/// Where the parts of the full player stand. The margins and the distances are Apple Music's, read
/// off a screen of 402 by 874. The line above the cover pushes everything down and takes up most of
/// the room Apple gives the volume, and the gaps share the rest. Vertical places are middles unless
/// they say otherwise.
struct PlayerLayout: Equatable {
    let size: CGSize
    let safeTop: CGFloat
    let safeBottom: CGFloat
    /// The bar the player grows out of.
    var look = BarLook.together
    /// Whether the menu stands beside the heart under the large cover too. It does without Sonora Remote,
    /// whose button stands in the other corner over the cover.
    var paired = false

    /// From the edge of the screen to everything but the large cover.
    static let margin: CGFloat = 32
    /// From the edge of the screen to the large cover, whose round corners make it look narrower.
    static let coverMargin: CGFloat = 24
    static let cornerArt: CGFloat = 72
    /// The side of a button beside the name or over the cover, and from the edge of the screen to the last one.
    static let aid: CGFloat = 48
    static let aidMargin: CGFloat = 23
    static let grabberSize = CGSize(width: 60, height: 4)
    /// From the title to the artist, in the middle of the player and beside the small cover.
    static let lines: (large: CGFloat, corner: CGFloat) = (24, 19)

    /// The gaps under the cover: to the title, from the artist to the bar, on to the buttons and on
    /// to the capsule.
    private static let gaps: (title: CGFloat, bar: CGFloat, transport: CGFloat, modes: CGFloat) = (59, 51, 95, 99)
    private static let gapSum = gaps.title + gaps.bar + gaps.transport + gaps.modes
    /// How far the gaps shrink on a low screen before the cover has to.
    private static let tightest: CGFloat = 0.78

    /// The bar in this pose.
    func bar(fold: CGFloat, song: CGFloat, lift: CGFloat = 0, apart: CGFloat = 0, away: CGFloat = 0) -> BarGeometry {
        BarGeometry(size: size, fold: fold, song: song, look: look, lift: lift, apart: apart, away: away)
    }

    var grabber: CGFloat { safeTop + 9 }
    /// The top of the line that says where the song plays from.
    var source: CGFloat { grabber + 11 }
    /// The top of the small cover.
    var corner: CGFloat { grabber + 24 }

    var cover: CGRect {
        let top = source + 44
        let room = modes - top - Self.lines.large - Self.gapSum * Self.tightest
        let side = min(size.width - Self.coverMargin * 2, room)
        return CGRect(x: (size.width - side) / 2, y: top, width: side, height: side)
    }

    /// How much the gaps stretch to fill this screen.
    private var stretch: CGFloat { (modes - cover.maxY - Self.lines.large) / Self.gapSum }

    var title: CGFloat { cover.maxY + Self.gaps.title * stretch }
    var bar: CGFloat { title + Self.lines.large + Self.gaps.bar * stretch }
    var transport: CGFloat { bar + Self.gaps.transport * stretch }
    var modes: CGFloat { size.height - max(safeBottom, 8) - 32 }

    var cornerCover: CGRect {
        CGRect(x: Self.margin, y: corner, width: Self.cornerArt, height: Self.cornerArt)
    }

    /// The room between the header and the seek bar, where the lyrics and the queue scroll.
    var pane: CGRect {
        let top = corner + Self.cornerArt + 8
        return CGRect(x: 0, y: top, width: size.width, height: bar - 18 - top)
    }

    /// The same down to the end of the screen, for lyrics that are read while the controls are away.
    var page: CGRect { CGRect(x: 0, y: pane.minY, width: size.width, height: size.height - pane.minY) }
}

func mix(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(
        x: mix(a.minX, b.minX, t), y: mix(a.minY, b.minY, t), width: mix(a.width, b.width, t),
        height: mix(a.height, b.height, t))
}

/// A rounded rectangle somewhere on the screen.
struct SlabShape: Shape {
    var rect: CGRect
    var radius: CGFloat

    func path(in _: CGRect) -> Path {
        Path(CGPath.slab(rect, radius: radius))
    }
}

extension CGPath {
    /// A rounded rectangle with the system's smooth corners, made of the same pieces whatever its size
    /// and radius. The system's own paths change to another construction, in one step, as soon as the
    /// smooth corners no longer fit into the sides. Here their smoothness runs out little by little
    /// until a corner is a plain quarter of a circle.
    static func slab(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let half = min(rect.width, rect.height) / 2
        guard half > 0 else { return path }
        let round = max(0.01, min(radius, half))
        // How far a corner reaches along its sides, beyond its radius and in shares of it.
        let smooth = min(0.6, half / round - 1)
        let turn = CGFloat.pi / 4 * smooth
        let long = round * (1 + smooth)
        // Each corner is an arc between two curves that lead into the sides. The first control points
        // are counted along the side, the last one also into the corner.
        let chord = sin(.pi / 4 * (1 - smooth)) * round * 2.squareRoot()
        let near = round * tan(turn / 2) * cos(turn)
        let deep = near * tan(turn)
        let part = (long - chord - near - deep) / 3
        let bend = CGFloat.pi / 2 * (1 - smooth)
        let handle = round * 4 / 3 * tan(bend / 4)

        /// Draws the corner at `tip`, coming along `way` and leaving along `next`.
        func corner(_ tip: CGPoint, _ way: CGVector, _ next: CGVector) {
            func at(_ along: CGFloat, _ into: CGFloat) -> CGPoint {
                CGPoint(
                    x: tip.x + way.dx * along + next.dx * into, y: tip.y + way.dy * along + next.dy * into)
            }
            path.addLine(to: at(-long, 0))
            let start = (along: -long + part * 3 + near, into: deep)
            path.addCurve(
                to: at(start.along, start.into), control1: at(-long + part * 2, 0), control2: at(-long + part * 3, 0))
            path.addCurve(
                to: at(-start.into, -start.along),
                control1: at(start.along + cos(turn) * handle, start.into + sin(turn) * handle),
                control2: at(-start.into - sin(turn) * handle, -start.along - cos(turn) * handle))
            path.addCurve(to: at(0, long), control1: at(0, long - part * 3), control2: at(0, long - part * 2))
        }
        let (right, down) = (CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1))
        let (left, up) = (CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: -1))
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        corner(CGPoint(x: rect.maxX, y: rect.minY), right, down)
        corner(CGPoint(x: rect.maxX, y: rect.maxY), down, left)
        corner(CGPoint(x: rect.minX, y: rect.maxY), left, up)
        corner(CGPoint(x: rect.minX, y: rect.minY), up, right)
        path.closeSubpath()
        return path
    }
}
