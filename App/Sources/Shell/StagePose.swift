import UIKit

/// Where everything on the stage stands for one set of numbers. It is only sums, so a whole spring
/// is worked out in one go before it starts.
struct StagePose {
    /// How far the player has to be open before its own background hides the bar's glass.
    static let solid: CGFloat = 0.15
    /// How far the player has to be open before it hides the shadow of the bar's glass too.
    static let sunk: CGFloat = 0.35
    /// How far the glass shrinks from each edge until then. The system's shadow reaches about 24 points.
    static let shrink: CGFloat = 44

    /// The bar, which grows into the player.
    let slab: CGRect
    let radius: CGFloat
    /// The mask of the blur on systems without Liquid Glass.
    let outline: CGPath?
    let glassLight: CGFloat
    /// The glass of the bar. The system draws its shadow, which disappears in one frame when the glass is hidden.
    /// The glass therefore shrinks under the opaque player first, until the player covers the shadow.
    let glass: CGRect
    let glassRadius: CGFloat
    /// The frame of the drop. Glass is drawn almost whole however faint it is told to be, so the drop comes
    /// out from under the player and never fades.
    let bead: CGRect
    let beadLight: CGFloat
    /// The round button of the search where it has one.
    let searchBead: CGRect
    /// The hollow of the song in a slab.
    let field: CGRect
    let fieldLight: CGFloat
    /// What the song stays inside of while it turns. It is the hollow, or the whole piece where there is none.
    let well: CGRect
    let sink: CGFloat
    /// How far the pages have stepped back, from 0 to 1.
    let depth: CGFloat

    let row: CGPoint
    /// Where the song begins, and how far it is pulled from there.
    let names: CGFloat
    let turn: CGFloat
    /// The middle of the two buttons that are always beside the song, and where the names have to end.
    let play: CGFloat
    let heart: CGFloat
    let heartLight: CGFloat
    /// The button for the devices before them.
    let devices: CGFloat
    let devicesLight: CGFloat
    let tail: CGFloat
    let rowLight: CGFloat
    let tabs: [(centre: CGPoint, scale: CGFloat, light: CGFloat)]
    let captions: CGFloat
    /// The pill behind the current tab, and how far it is lifted as a lens. `hole` is everything around it.
    let pill: CGRect
    let pillLight: CGFloat
    let lift: CGFloat
    let swell: CGFloat
    let lens: CGPath
    let hole: CGPath
    /// Whether the lens bends the tabs, which it does only in a bar that lies open.
    let bends: Bool

    let cover: CGRect
    let coverRadius: CGFloat
    let shadow: (light: CGFloat, radius: CGFloat, drop: CGFloat)
    let coverLight: CGFloat
    let slide: CGFloat

    let backdrop: CGFloat
    /// How much of the player's words and buttons shows. They are there early, since words that fade
    /// halfway up the screen look like ghosts.
    let content: CGFloat
    let source: CGFloat
    /// The handle, which waits until the cover has passed it.
    let grabber: CGFloat
    /// The shift of the title under the large cover and of the one beside the small cover from
    /// where each of them rests.
    let large: (shift: CGPoint, light: CGFloat)
    let small: (shift: CGPoint, light: CGFloat)
    /// How far the heart makes room for the menu beside it, and the middle of both.
    let aids: CGPoint
    /// How much of that menu shows.
    let menu: CGFloat
    /// Each can be read before the cover is in its corner, and one fades into the other in about 0.1 s.
    let lyrics: (light: CGFloat, y: CGFloat)
    let queue: (light: CGFloat, y: CGFloat)
    let comments: (light: CGFloat, y: CGFloat)

    let controls: (light: CGFloat, y: CGFloat)
    /// Where the lyrics fade out at either end, in shares of the page.
    let fade: [CGFloat]

    @MainActor init(_ numbers: StageNumbers, layout: PlayerLayout, selected: TabID) {
        let size = layout.size
        let open = min(1, max(0, numbers[.open]))
        let (song, corner) = (numbers[.song], numbers[.corner])
        lift = Glazing.liquid && !UIAccessibility.isReduceMotionEnabled ? numbers[.lift] : 0
        let bar = layout.bar(fold: numbers[.fold], song: song, lift: lift, apart: numbers[.apart], away: numbers[.away])
        slab = bar.slab(open: open)
        radius = mix(bar.radius, layout.safeTop > 30 ? 52 : 12, open)
        outline = Glazing.liquid || open >= Self.solid
            ? nil : bar.outline(slab: slab, radius: radius, parting: open <= 0)
        glassLight = open < (Glazing.liquid ? Self.sunk : Self.solid) ? bar.ground : 0
        let drawn = Self.shrink * segment(open, Self.solid, Self.sunk)
        glass = slab.insetBy(dx: drawn, dy: drawn)
        glassRadius = max(0, radius - drawn)
        let out = 1 - segment(open, 0, Self.solid)
        bead = bar.bead(bar.drop, beside: slab, out: out)
        if let round = bar.search { searchBead = bar.bead(round, beside: slab, out: out) } else { searchBead = .zero }
        beadLight = open < Self.solid ? bar.bead : 0
        sink = 1 - open
        depth = open

        // Everything of the bar rides on the slab's top edge as it rises.
        let rise = slab.minY - bar.main.minY
        row = CGPoint(x: size.width / 2, y: bar.row.midY + rise)
        names = bar.row.minX
        turn = numbers[.turn]
        (play, heart, heartLight) = (bar.play, bar.heart, bar.heartLight)
        (devices, devicesLight) = (bar.devices, bar.devicesLight)
        tail = bar.tail
        rowLight = bar.light * (1 - segment(open, 0, 0.1))
        field = bar.field(in: slab)
        fieldLight = bar.fieldLight * (1 - segment(open, 0, 0.1))
        well = layout.look == .together ? field : slab
        // The icons ride on the drop, and show as far as it has come out. Without a
        // song the bar folds into the drop's own place, so there is nothing for it to come out of.
        let ride = layout.look == .separate ? 1 : bar.fold
        let (dx, dy) = ((bead.midX - bar.drop.midX) * ride, (bead.midY - bar.drop.midY) * ride)
        let bare = segment(slab.minX - bead.midX, -8, 20)
        let round = bar.search ?? .zero
        let away = CGPoint(x: searchBead.midX - round.midX, y: searchBead.midY - round.midY)
        let iconLight = mix(1 - segment(open, 0, 0.14), bare, bar.fold * song)
        tabs = TabID.allCases.map { tab in
            let place = bar.icon(tab, selected: tab == selected)
            if tab == .search, bar.search != nil {
                let light = 1 - segment(open, 0, 0.14)
                return (CGPoint(x: place.centre.x + away.x, y: place.centre.y + away.y), place.scale, light)
            }
            return (CGPoint(x: place.centre.x + dx, y: place.centre.y + dy), place.scale, place.opacity * iconLight)
        }
        captions = bar.captionLight
        swell = bar.swell
        pill = bar.pill(at: numbers[.lens]).offsetBy(dx: dx, dy: dy)
        pillLight = bar.pillLight * iconLight * (1 - min(1, max(0, lift)))
        lens = CGPath.slab(pill, radius: pill.height / 2)
        let around = CGMutablePath()
        around.addRect(CGRect(origin: .zero, size: size))
        around.addPath(lens)
        hole = around
        bends = layout.look == .separate && lift > 0.001 && bar.apart < 0.5 && bar.fold <= 0 && open <= 0

        let little = CGRect(origin: bar.row.origin, size: CGSize(width: bar.art, height: bar.art))
            .offsetBy(dx: 0, dy: rise)
        let big = mix(layout.cover, layout.cornerCover, corner).offsetBy(dx: 0, dy: slab.minY)
        // The cover keeps its size for most of a pull and goes into the bar at the end of it.
        let grown = 1 - (1 - open) * (1 - open)
        cover = mix(little, big, grown)
        coverRadius = mix(bar.artRadius, mix(Radius.hero, 16, corner), grown)
        // The shadow is part of the cover and shrinks with it, so what it is told here is for a
        // cover as large as it gets in this mode.
        let strength = mix(0.36, 0.26, corner)
        let shrunk = layout.cover.width / max(1, mix(layout.cover.width, layout.cornerCover.width, corner))
        shadow = (segment(open, 0.2, 1) * strength, 27 * strength / 0.36 * shrunk, 22 * strength / 0.36 * shrunk)
        coverLight = bar.light
        slide = numbers[.slide]

        backdrop = song > 0 ? segment(open, 0, Self.solid) : 0
        content = song > 0 ? segment(open, 0.08, 0.42) : 0
        grabber = segment(open, 0.35, 0.6)
        source = (1 - segment(corner, 0, 0.5)) * segment(open, 0.72, 0.95)
        let half = PlayerLayout.lines.large / 2
        let middle = mix(layout.title + half, layout.cornerCover.midY, corner)
        let across = PlayerLayout.cornerArt + 13
        large = (CGPoint(x: across * corner, y: middle - layout.title - half), 1 - segment(corner, 0, 0.3))
        small = (CGPoint(x: across * (corner - 1), y: middle - layout.cornerCover.midY), segment(corner, 0.65, 1))
        aids = CGPoint(x: -PlayerLayout.aid * (layout.paired ? 1 : corner), y: middle)
        menu = layout.paired ? 1 : small.light
        lyrics = (Self.light(numbers[.lyrics]), 18 * (1 - numbers[.lyrics]))
        queue = (Self.light(numbers[.queue]), 18 * (1 - numbers[.queue]))
        comments = (Self.light(numbers[.comments]), 18 * (1 - numbers[.comments]))
        controls = Self.controls(aside: numbers[.aside])
        fade = Self.fade(aside: numbers[.aside], layout)
    }

    /// How much of a pane shows on its way in or out.
    static func light(_ way: CGFloat) -> CGFloat { segment(way, 0.2, 0.9) }

    /// How much of the controls shows and how far they sink, as the desktop's do.
    @MainActor static func controls(aside: CGFloat) -> (light: CGFloat, y: CGFloat) {
        (min(1, max(0, 1 - aside)), UIAccessibility.isReduceMotionEnabled ? 0 : 24 * aside)
    }

    static func fade(aside: CGFloat, _ layout: PlayerLayout) -> [CGFloat] {
        let (pane, page) = (layout.pane.height, layout.page.height)
        return [0, 0.06 * pane, mix(0.82 * pane, page - 0.45 * pane, aside), mix(pane, page - 20, aside)].map { $0 / page }
    }
}

private extension BarGeometry {
    /// The outline of the bar. While the drop parts from it, hollows on both sides of the gap join them
    /// by a neck, the way liquid does.
    func outline(slab: CGRect, radius: CGFloat, parting: Bool) -> CGPath {
        let round = min(radius, slab.height / 2, slab.width / 2)
        let path = CGPath.slab(slab, radius: round)
        guard parting, fold > 0, let neck = neck(slab, round: round) else { return path }
        let whole = CGMutablePath()
        whole.addPath(path)
        whole.addPath(neck.cgPath)
        return whole
    }

    /// The neck, or nil where the drop still hides in the bar or has already come off it. Each side
    /// of it is an arc that touches the drop and the bar's left end.
    private func neck(_ slab: CGRect, round: CGFloat) -> UIBezierPath? {
        guard look != .separate else { return nil }
        let hollow = 8.5 * sin(.pi * min(1, max(0, fold))) * 0.9
        let reach = drop.width / 2 + hollow
        guard hollow > 0.5, drop.minX < slab.minX else { return nil }

        /// The middle of the arc above the drop, or below it with `way` 1.
        func arc(_ way: CGFloat) -> CGPoint? {
            let x = slab.minX - hollow
            let square = reach * reach - (drop.midX - x) * (drop.midX - x)
            let end = way < 0 ? slab.minY + round : slab.maxY - round
            if square > 0 {
                let y = drop.midY + way * square.squareRoot()
                if (end - y) * way >= 0 { return CGPoint(x: x, y: y) }
            }
            // It lies beside the bar's round corner instead of its straight end.
            let corner = CGPoint(x: slab.minX + round, y: end)
            let (dx, dy) = (corner.x - drop.midX, corner.y - drop.midY)
            let apart = max(0.01, hypot(dx, dy))
            let along = (apart * apart + reach * reach - (round + hollow) * (round + hollow)) / (2 * apart)
            guard along < reach else { return nil }
            let off = (reach * reach - along * along).squareRoot() * way
            return CGPoint(
                x: drop.midX + dx / apart * along - dy / apart * off, y: drop.midY + dy / apart * along + dx / apart * off)
        }
        guard let top = arc(-1), let low = arc(1), low.y - top.y > hollow * 2 else { return nil }

        /// Where an arc touches the drop and where it touches the bar, as angles from its middle.
        func touches(_ at: CGPoint) -> (drop: CGFloat, bar: CGFloat) {
            let near = CGPoint(x: slab.minX + round, y: min(slab.maxY - round, max(slab.minY + round, at.y)))
            return (atan2(drop.midY - at.y, drop.midX - at.x), atan2(near.y - at.y, near.x - at.x))
        }
        let (above, below) = (touches(top), touches(low))
        let neck = UIBezierPath()
        neck.addArc(withCenter: top, radius: hollow, startAngle: above.drop, endAngle: above.bar, clockwise: false)
        neck.addArc(withCenter: low, radius: hollow, startAngle: below.bar, endAngle: below.drop, clockwise: false)
        neck.close()
        return neck
    }
}
