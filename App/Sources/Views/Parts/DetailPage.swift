import SwiftUI

/// How far a page has scrolled, kept apart from the page so only its header redraws with it.
@MainActor
@Observable
final class PageOffset {
    var y: CGFloat = 0
}

/// The frame that an album, a playlist, an artist and a song share: the picture with its light behind it,
/// what the page is and the three round-ended buttons, and a header that folds out of them once
/// they scroll away. The name of the page and of who made it go up into the header themselves and
/// stay there. The title and the picture come from the link that opened the page, so they
/// are there before anything has loaded.
struct DetailPage<Content: View>: View {
    let title: String
    let cover: String?
    /// The cover the page was opened with, which stands in while a larger one loads.
    var opened: String?
    /// Draws the picture as an artist's: round, smaller, with the larger title.
    var artist = false
    /// Whether the songs follow as numbered lines, which stand closer to the buttons than rows
    /// with covers do.
    var numbered = false
    /// Whether the page is still on its way, and what is empty of its head stands there as a ghost.
    var waits = false
    /// Who made it, on the line under the title. An empty text keeps the place, and nil has no line.
    var who: String?
    /// Where a tap on that line goes. It asks which one when several made it.
    var makers: [(name: String, route: Route)] = []
    /// The quiet line over the buttons, which is a ghost while it is empty. Nil has no line.
    var facts: [String]?
    let tracks: [Track]
    var origin: Origin?
    /// Which heart the page has, if any. A page without one has a download in its place, or its radio
    /// where nothing can be downloaded.
    var saved: (kind: SavedKind, id: String, provider: String)?
    /// The orders and filters of the page's songs, which its menu offers.
    var arrange: (arranging: Arranging, choices: Choices)?
    /// Whether everything is in and there is nothing to play, which dims the buttons. While the page
    /// loads they look as they will.
    var hollow = false
    /// The account the page belongs to, for a page without a heart.
    var provider: String?
    /// The account the page is about. Such a page has a line, buttons and a menu of its own.
    var profile: ProfileModel?
    /// The song the page is about. Its buttons are the song's own, which play that song alone.
    var song: SongModel?
    /// The same line in fewer words, for when the whole of it has no room.
    var brief: [String]?
    @ViewBuilder var content: Content

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var offset = PageOffset()
    /// Whether the page has opened. Its list shows ghosts until then, even if the songs are in.
    @State private var arrived = false
    @State private var light: PageLight?
    /// Whether the page has come to rest once, after which it takes its large cover and its light.
    @State private var rested = false
    /// Whether the picture has scrolled away under the header, which keeps its frames still.
    @State private var heroGone = false

    /// The account the page belongs to, which says whether its cover may move.
    private var account: String? { provider ?? saved?.provider ?? tracks.first?.provider }

    /// The page as its menu takes it.
    private var page: PageRef? {
        guard let kind = origin?.kind.item, let origin else { return nil }
        guard let provider = account else { return nil }
        return PageRef(kind: kind, provider: provider, id: origin.id, name: origin.name, cover: cover)
    }

    private var side: CGFloat { artist ? 176 : 244 }
    /// The space over the title and over the buttons, and the space under them.
    private var gaps: (title: CGFloat, buttons: CGFloat, list: CGFloat) {
        artist ? (16, 16, 32) : numbered ? (18, 17, 10) : (22, 22, 25)
    }
    /// How far the page scrolls before its title is in the header.
    private var folds: CGFloat { side + 28 }
    /// The cover at the size the top of the page wants.
    private var large: String? {
        cover.map { app.core?.coverLarge(provider: account ?? "", cover: $0) ?? $0 }
    }

    /// The cover at the size a list shows it, which the light is taken from. It is in memory when the
    /// page opens from it.
    private var small: String? { opened ?? (origin?.kind == .album ? tracks.first?.cover : nil) ?? cover }

    var body: some View {
        let light = light ?? PageLight.now(small)
        let own = Appearance.shared.adaptive ? light?.palette : .neutral
        let palette = own ?? .neutral
        ScrollView {
            VStack(spacing: 0) {
                // Over the list, since the title and its shade stay on screen while the list goes under.
                hero(palette).zIndex(1)
                content
                    .environment(\.pageAccent, origin?.kind == .album || song != nil ? own?.accent : nil)
                    .environment(\.holdsContent, !arrived)
            }
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                if let banner = profile?.detail?.banner { ProfileBanner(address: banner).offset(y: -Wash.rise) }
            }
            .background(alignment: .top) { Wash(glow: light?.glow) }
            .closedByEscape(card)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            offset.y = y
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > folds + 22 } action: { _, gone in
            heroGone = gone
        }
        .page()
        .environment(\.growsRows, true)
        .overlay(alignment: .top) {
            PageHeader(
                folds: folds, tracks: tracks, origin: origin, page: page, song: song?.track, profile: profile, palette: palette,
                offset: offset, arrange: arrange)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .headroom()
        .onChange(of: app.library.change) { _, change in
            guard let page, change?.kind == .deleted, page.kind == .playlist else { return }
            if change?.id == page.id, change?.provider == page.provider { card?.close() }
        }
        .task {
            guard !arrived else { return }
            await card?.rests()
            if !Task.isCancelled, card?.leaving != true { arrived = true }
        }
        .task(id: cover) {
            if self.light == nil {
                self.light = PageLight.now(small)
                if self.light == nil, let found = await PageLight.of(small), !Task.isCancelled {
                    withAnimation(.easeOut(duration: 0.15)) { self.light = found }
                }
            }
            await card?.rests()
            // The list goes first, for whoever scrolls at once.
            if card != nil, !rested { try? await Task.sleep(for: .milliseconds(90)) }
            rested = true
            // The large cover is the same picture as a rule, and then the page keeps its light.
            guard let found = await PageLight.of(large, unlike: self.light), !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.45)) { self.light = found }
        }
    }

    private func hero(_ palette: Palette) -> some View {
        let playable = tracks.contains(where: \.playable)
        // A large picture that lands during the motion would cost it frames.
        let ready = rested || card == nil || ImageStore.shared.ready(large) != nil
        let maker = who.flatMap { $0.isEmpty ? nil : $0 }
        let style: TypeStyle = artist ? .title1 : .title2
        let places = Fold.places(from: style, credited: maker != nil, at: typeSize)
        return VStack(spacing: 0) {
            Cover(
                address: ready ? large : opened ?? cover, stand: opened ?? cover, radius: Radius.hero, icon: artist ? "user-round" : origin?.kind == .playlist ? "list-music" : "music", round: artist,
                // Only a Subsonic account's cover moves, and only while it is in sight on a page at rest.
                moves: rested && !heroGone && CoverMotion.isSubsonic(account)
            )
                .frame(width: side, height: side)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardSpace.page)) } action: { place in
                    card?.hero = place
                }
                .background { CoverShadow(radius: artist ? side / 2 : Radius.hero) }
            FoldingShade(folds: folds, side: side).zIndex(1)
            // A page opened without a name keeps the line for it.
            FoldingTitle(title: title.isEmpty ? " " : title, style: style, fold: places.title)
                .ghosted(waits && title.isEmpty, as: style, width: 190)
                .padding(.top, gaps.title)
                .zIndex(2)
            if who != nil {
                Credit(who: maker ?? " ", makers: makers, waits: waits && maker == nil, fold: places.who)
                    .padding(.top, 2)
                    .zIndex(2)
            }
            if let profile { ProfileFacts(profile: profile).padding(.top, 2) }
            if let facts {
                FactLine(facts: facts, brief: brief)
                    .type(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
                    .ghosted(waits && facts.isEmpty, as: .footnote, width: artist ? 150 : 186)
                    .accessibilityHidden(facts.isEmpty)
                    .padding(.horizontal, 32)
                    .padding(.top, who == nil ? 2 : 3)
            }
            let presses = profile.map(ProfileButtons.has) ?? true
            HStack(spacing: 14) {
                if let profile {
                    ProfileButtons(profile: profile, palette: palette)
                } else if let song {
                    SongButtons(song: song, palette: palette)
                } else {
                    RoundButton(icon: "shuffle", label: Words.playerShuffle) {
                        app.player.shuffle(tracks.filter(\.playable), from: origin)
                    }
                    .disabled(!playable)
                    .opacity(hollow ? 0.4 : 1)
                    PlayCapsule(tracks: tracks, origin: origin, palette: palette)
                        .disabled(!playable)
                        .opacity(hollow ? 0.4 : 1)
                    if saved != nil, let page, app.canLike, page.provider == app.library.slug {
                        HeartButton(
                            on: app.library.isSaved(page.kind, id: page.id, in: page.provider),
                            library: page.kind == .playlist
                        ) {
                            app.library.toggleSaved(page)
                        }
                        .frame(width: 44, height: 44)
                        .ground(in: Circle())
                    } else if let page {
                        OtherButton(page: page, accent: palette.accent, hollow: hollow)
                    }
                }
            }
            .animation(.smooth(duration: 0.3), value: saved == nil)
            .padding(.top, presses ? gaps.buttons : 0)
            .padding(.bottom, gaps.list)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The quiet line of a page's facts, in fewer words where the whole of it has no room.
private struct FactLine: View {
    let facts: [String]
    let brief: [String]?

    var body: some View {
        if let brief {
            ViewThatFits(in: .horizontal) {
                line(facts)
                line(brief)
            }
        } else {
            line(facts).minimumScaleFactor(0.7)
        }
    }

    private func line(_ facts: [String]) -> some View {
        Text(facts.isEmpty ? " " : facts.joined(separator: " · ")).lineLimit(1)
    }
}

/// The way of a line of text from the top of a page to its place in the header, by how far the page
/// has carried it.
struct Fold: Sendable {
    /// The middle of the line's place in the header, counted from the header's top.
    let slot: CGFloat
    /// The middle of the text's first line, counted from the top of the text.
    let middle: CGFloat
    /// The size in the header as a share of the size on the page.
    let scale: CGFloat

    /// How far from its place a line starts to shrink.
    private static let reach: CGFloat = 64
    /// How far before and after its place a line slows down to a stop.
    private static let soft: CGFloat = 16

    /// How far the page still has to carry the text to its place, or how far past it the page is.
    /// `above` is how far the text begins over the view that `proxy` belongs to.
    func away(_ proxy: GeometryProxy, above: CGFloat = 0) -> CGFloat {
        proxy.frame(in: .scrollView).minY - above + middle - slot
    }

    /// What holds the text back from scrolling on with the page.
    func hold(_ away: CGFloat) -> CGFloat {
        if away >= Self.soft { return 0 }
        if away <= -Self.soft { return -away }
        return (away + Self.soft) * (away + Self.soft) / (4 * Self.soft) - away
    }

    /// From 0 on the page to 1 in the header.
    func progress(_ away: CGFloat) -> CGFloat { 1 - segment(away, -Self.soft, Self.reach) }

    /// The share of its own size that the text is drawn at.
    func size(_ away: CGFloat) -> CGFloat { mix(1, scale, progress(away)) }

    /// The ways of a page's title and of the line under it, which share the header when the page
    /// says who made it. The header's text grows with Dynamic Type only as far as its buttons allow.
    static func places(from style: TypeStyle, credited: Bool, at type: DynamicTypeSize) -> (title: Fold, who: Fold) {
        let held = min(type, .xxLarge)
        let (title, who) = (style.line(at: type), TypeStyle.callout.line(at: type))
        let name = (credited ? TypeStyle.subheadSemi : .headline).line(at: held)
        let maker = TypeStyle.caption1.line(at: held)
        let top = (PageHeader.height - name.height - (credited ? maker.height : 0)) / 2
        return (
            Fold(slot: top + name.height / 2, middle: title.height / 2, scale: name.size / title.size),
            Fold(slot: top + name.height + maker.height / 2, middle: who.height / 2, scale: maker.size / who.size)
        )
    }
}

/// The title of a page, which goes up into the header and stays there. SwiftUI lays the text out,
/// and `FoldingLines` shows it and says it, since VoiceOver has to find it where it stands.
private struct FoldingTitle: View {
    let title: String
    let style: TypeStyle
    let fold: Fold

    var body: some View {
        Text(title)
            .type(style)
            .foregroundStyle(Theme.title)
            .multilineTextAlignment(.center)
            .textRenderer(Undrawn())
            .accessibilityHidden(true)
            .overlayPreferenceValue(Text.LayoutKey.self) { found in
                GeometryReader { box in
                    if let text = found.first, !text.layout.isEmpty {
                        FoldingLines(
                            title: title, lines: Array(text.layout), origin: box[text.origin], box: box.size,
                            room: UIScreen.main.bounds.width - 2 * 68, fold: fold)
                    }
                }
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 44)
    }
}

/// Leaves a text to somebody else to draw.
private struct Undrawn: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {}
}

/// The lines of a title on their way into the header. They go aside if they have to stand in one line
/// there. The first one goes into its place, and the others fade out under it and then in behind its
/// end, where they run out softly if the header has no more room.
///
/// The lines are drawn once, and what moves them is worked out from where the page stands in the very
/// frame it is for. Anything kept in a state would come a frame late and make the title tremble.
private struct FoldingLines: View {
    let title: String
    let lines: [Text.Layout.Line]
    /// Where the text begins in the box that SwiftUI gave it.
    let origin: CGPoint
    let box: CGSize
    /// The room between the header's buttons.
    let room: CGFloat
    let fold: Fold

    /// How far letters may reach out of their line.
    private static let spill: CGFloat = 8
    /// How long the soft end of a line without enough room is.
    private static let soft: CGFloat = 20

    var body: some View {
        let first = lines[0].typographicBounds.rect
        let last = lines[lines.count - 1].typographicBounds.rect
        let whole = lines.reduce(0) { $0 + $1.typographicBounds.width }
        let depth = max(1, last.midY - first.midY)
        // Where the line that comes up under the title would run into it.
        let gone = depth * (1 - fold.scale) + 5
        let middle = box.width / 2 - origin.x
        let aside = max(0, min(whole * fold.scale, room) / 2 - (middle - first.minX) * fold.scale)
        let row = CGRect(x: first.minX, y: first.minY, width: whole, height: first.height)
        ZStack(alignment: .topLeading) {
            FoldingLayer(place: row, origin: origin, middle: middle, pivot: first.midY, fold: fold) { away in
                (-aside * Self.joined(away, gone), 1)
            } draw: { context in
                context.draw(lines[0])
            }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            if lines.count > 1 {
                FoldingLayer(place: row, origin: origin, middle: middle, pivot: first.midY, fold: fold) { away in
                    (-aside * Self.joined(away, gone), segment(-away, gone, gone + 14))
                } draw: { context in
                    if whole * fold.scale > room { soften(&context, end: first.minX + room / fold.scale, in: row) }
                    var x = first.maxX
                    for line in lines.dropFirst() {
                        let place = line.typographicBounds.rect
                        var part = context
                        part.translateBy(x: x - place.minX, y: first.midY - place.midY)
                        part.draw(line)
                        // The space a line was broken at counts into its width.
                        x += place.width
                    }
                }
                .accessibilityHidden(true)
                // A line wider than the first goes less far, or it would run into the way back.
                let widest = lines.dropFirst().map(\.typographicBounds.width).max() ?? 0
                let near = min(aside, max(0, (room - widest * fold.scale) / 2))
                let under = CGRect(x: 0, y: first.maxY, width: box.width, height: last.maxY - first.maxY)
                FoldingLayer(place: under, origin: origin, middle: middle, pivot: first.midY, fold: fold) { away in
                    (-near * Self.joined(away, gone), 1 - segment(-away, 0, gone))
                } draw: { context in
                    for line in lines.dropFirst() { context.draw(line) }
                }
                .accessibilityHidden(true)
            }
        }
        .frame(width: box.width, height: box.height, alignment: .topLeading)
    }

    /// How far the lines have gone aside. They are there once those under the first are `gone`, and set
    /// off early enough to go about as fast as the page scrolls.
    private nonisolated static func joined(_ away: CGFloat, _ gone: CGFloat) -> CGFloat { segment(-away, -48, gone) }

    /// Lets what is drawn next run out before `end`.
    private func soften(_ context: inout GraphicsContext, end: CGFloat, in row: CGRect) {
        context.clipToLayer { mask in
            mask.fill(
                Path(row.insetBy(dx: -Self.spill, dy: -Self.spill)),
                with: .linearGradient(
                    Gradient(colors: [.black, .clear]), startPoint: CGPoint(x: end - Self.soft / fold.scale, y: 0),
                    endPoint: CGPoint(x: end, y: 0)))
        }
    }

    /// One drawing of a part of the title, which shrinks around the middle of the first line.
    private struct FoldingLayer: View {
        /// The part's place in the text.
        let place: CGRect
        let origin: CGPoint
        /// The point of the text that stays where it is as the title shrinks.
        let middle: CGFloat
        let pivot: CGFloat
        let fold: Fold
        /// How far aside the part goes and how much of it shows, by how far the title is from its place.
        let motion: @Sendable (CGFloat) -> (x: CGFloat, opacity: CGFloat)
        let draw: (inout GraphicsContext) -> Void

        var body: some View {
            let frame = place.insetBy(dx: -FoldingLines.spill, dy: -FoldingLines.spill)
            let anchor = UnitPoint(x: (middle - frame.minX) / frame.width, y: (pivot - frame.minY) / frame.height)
            let above = origin.y + frame.minY
            Canvas { context, _ in
                context.translateBy(x: -frame.minX, y: -frame.minY)
                draw(&context)
            }
            .frame(width: frame.width, height: frame.height)
            .visualEffect { [fold, motion] part, proxy in
                let away = fold.away(proxy, above: above)
                let (x, opacity) = motion(away)
                return part
                    .scaleEffect(fold.size(away), anchor: anchor)
                    .opacity(opacity)
                    .offset(x: x, y: fold.hold(away))
            }
            .offset(x: origin.x + frame.minX, y: above)
        }
    }
}

/// Who made what the page shows, which goes up into the header under the title. A tap goes to them,
/// and asks to whom when they are several.
private struct Credit: View {
    let who: String
    let makers: [(name: String, route: Route)]
    let waits: Bool
    let fold: Fold

    @Environment(Shell.self) private var shell

    var body: some View {
        let line = Text(who).type(.callout).foregroundStyle(Theme.body).runsPast(who)
        Group {
            if makers.count > 1 {
                Menu {
                    ForEach(Array(makers.enumerated()), id: \.offset) { _, maker in
                        Button(maker.name) { shell.go(maker.route) }
                    }
                } label: {
                    line
                }
                .buttonStyle(PressStyle(scale: 0.98))
            } else {
                Button {
                    if let maker = makers.first { shell.go(maker.route) }
                } label: {
                    line
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .disabled(makers.isEmpty)
                .accessibilityHidden(who == " ")
            }
        }
        .ghosted(waits, as: .callout, width: 128)
        .visualEffect { [fold] text, proxy in
            let away = fold.away(proxy)
            return text
                .scaleEffect(fold.size(away)).opacity(mix(1, 0.75, fold.progress(away))).offset(y: fold.hold(away))
        }
        .padding(.horizontal, 32)
    }
}

/// The shade behind the folded header, which is part of the page so that it lies over the list and
/// under the title.
private struct FoldingShade: View {
    let folds: CGFloat
    /// How far down the page it stands, which is as far as the page scrolls to bring it to the top.
    let side: CGFloat

    /// Enough to reach from the header over the highest status bar.
    private nonisolated static let height: CGFloat = 110

    var body: some View {
        HeaderShade()
            .frame(height: Self.height)
            .visualEffect { [folds, side] shade, proxy in
                let top = proxy.frame(in: .scrollView).minY
                return shade
                    .opacity(PageHeader.progress(side - top, folds: folds))
                    .offset(y: PageHeader.height - Self.height - top)
            }
            .frame(height: 0, alignment: .top)
            .accessibilityHidden(true)
    }
}

/// The shadow under a page's cover, drawn from its outline alone.
private struct CoverShadow: UIViewRepresentable {
    let radius: CGFloat

    final class Shade: UIView {
        var radius: CGFloat = 0

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        }
    }

    func makeUIView(context: Context) -> Shade {
        let view = Shade()
        view.radius = radius
        view.isUserInteractionEnabled = false
        view.layer.shadowOpacity = 0.45
        view.layer.shadowRadius = 24
        view.layer.shadowOffset = CGSize(width: 0, height: 20)
        return view
    }

    func updateUIView(_ view: Shade, context: Context) {}
}

/// The colours a page takes from its cover and the light over its top. The light is so soft that a
/// cover of any size gives the same one.
final class PageLight: Sendable {
    let palette: Palette
    let glow: UIImage?
    /// The cover in a few pixels, to tell another picture from another size of the same one.
    private let gist: [UInt8]

    /// Safe to use from anywhere, as every such cache is.
    nonisolated(unsafe) private static let cache: NSCache<NSString, PageLight> = {
        let cache = NSCache<NSString, PageLight>()
        cache.countLimit = 24
        return cache
    }()

    private init(_ image: UIImage, width: Int) {
        palette = .of(image)
        glow = image.softened()?.spilled(width: width, height: Int(Wash.height))
        gist = Self.gist(of: image)
    }

    private static func gist(of image: UIImage) -> [UInt8] { image.sampledPixels(side: 8) ?? [] }

    /// The first frame only takes light that is ready. A quick tap can beat the work started
    /// on touch down, in which case the page joins it instead of drawing the glow twice.
    @MainActor private static var preparing: [String: Task<PageLight, Never>] = [:]

    static func now(_ address: String?) -> PageLight? {
        address.flatMap { cache.object(forKey: $0 as NSString) }
    }

    @MainActor
    static func prepare(_ address: String?) {
        guard let address, now(address) == nil, preparing[address] == nil,
            let image = ImageStore.shared.ready(address)
        else { return }
        let width = width
        preparing[address] = Task {
            let made = await Task.detached(priority: .userInitiated) { PageLight(image, width: width) }.value
            cache.setObject(made, forKey: address as NSString)
            preparing[address] = nil
            return made
        }
    }

    /// The light of a cover that may have to be loaded first. With `other` it is nil when the cover
    /// shows the same picture as the one `other` came from.
    @MainActor
    static func of(_ address: String?, unlike other: PageLight? = nil) async -> PageLight? {
        guard let address else { return nil }
        if other == nil, let task = preparing[address] { return await task.value }
        guard let image = await ImageStore.shared.image(for: address) else { return nil }
        let width = width
        return await Task.detached(priority: .userInitiated) {
            if let other, other.resembles(image) { return nil }
            if let known = cache.object(forKey: address as NSString) { return known }
            let made = PageLight(image, width: width)
            cache.setObject(made, forKey: address as NSString)
            return made
        }.value
    }

    private func resembles(_ image: UIImage) -> Bool {
        let next = Self.gist(of: image)
        guard next.count == gist.count, !gist.isEmpty else { return false }
        let apart = zip(next, gist).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return apart < gist.count * 12
    }

    @MainActor private static var width: Int { Int(UIScreen.main.bounds.width.rounded(.up)) }
}

/// Reads the light of a cover as soon as a finger is on its link, so the page has it as it opens.
struct LitPress<Style: ButtonStyle>: ButtonStyle {
    let style: Style
    let cover: String?

    func makeBody(configuration: Configuration) -> some View {
        style.makeBody(configuration: configuration)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { PageLight.prepare(cover) } }
    }
}

extension UIImage {
    /// A small soft picture spread over the top of a page and faded out towards its bottom, a
    /// pixel for every point. A fade this dark and this long has too few shades of eight bits to look
    /// smooth, so every pixel is rounded up or down at random and no step has an edge.
    fileprivate func spilled(width: Int, height: Int) -> UIImage? {
        let side = 40
        guard width > 0, height > 0, let source = sampledPixels(side: side) else { return nil }
        /// The four pixels of the small picture around each place along a line of `count`, and how
        /// much each of them counts. The picture fills the larger side and is cut on the other.
        func weights(_ count: Int) -> [(at: SIMD4<Int32>, share: SIMD4<Float>)] {
            let full = Float(max(width, height))
            return (0..<count).map { index in
                let place = (Float(index) + 0.5 + (full - Float(count)) / 2) / full * Float(side) - 0.5
                let first = place.rounded(.down)
                let t = place - first
                let share = SIMD4<Float>(
                    (1 - t) * (1 - t) * (1 - t), 3 * t * t * t - 6 * t * t + 4,
                    -3 * t * t * t + 3 * t * t + 3 * t + 1, t * t * t) / 6
                let start = Int32(first) - 1
                let at = SIMD4<Int32>(start, start + 1, start + 2, start + 3)
                return (at.clamped(lowerBound: .zero, upperBound: SIMD4(repeating: Int32(side - 1))), share)
            }
        }
        let small = (0..<side * side).map {
            SIMD4<Float>(Float(source[$0 * 4]), Float(source[$0 * 4 + 1]), Float(source[$0 * 4 + 2]), 0)
        }
        let (across, down) = (weights(width), weights(height))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 0x9E37_79B9
        func chance() -> Float {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return Float(seed >> 8) / Float(1 << 24)
        }
        var line = [SIMD4<Float>](repeating: .zero, count: side)
        for y in 0..<height {
            let (rows, shares) = down[y]
            for x in 0..<side {
                var sum = SIMD4<Float>.zero
                for part in 0..<4 { sum += small[Int(rows[part]) * side + x] * shares[part] }
                line[x] = sum
            }
            let t = max(0, (Float(y) / Float(height) - 0.08) / 0.92)
            let fade = 0.78 * (1 - t * t * (3 - 2 * t))
            // Without the checks of an array this takes a fraction of the time.
            pixels.withUnsafeMutableBufferPointer { pixels in
                line.withUnsafeBufferPointer { line in
                    across.withUnsafeBufferPointer { across in
                        var place = y * width * 4
                        for x in 0..<width {
                            let (columns, shares) = across[x]
                            var sum = line[Int(columns.x)] * shares.x
                            sum += line[Int(columns.y)] * shares.y
                            sum += line[Int(columns.z)] * shares.z
                            sum += line[Int(columns.w)] * shares.w
                            sum = (sum * fade).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: fade * 254))
                            // What it covers of the page. The colour in a pixel may not be more than that.
                            let cover = UInt8(fade * 254 + chance())
                            pixels[place] = min(cover, UInt8(sum.x + chance()))
                            pixels[place + 1] = min(cover, UInt8(sum.y + chance()))
                            pixels[place + 2] = min(cover, UInt8(sum.z + chance()))
                            pixels[place + 3] = cover
                            place += 4
                        }
                    }
                }
            }
        }
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .makeImage()
        }
        return drawn.map { UIImage(cgImage: $0) }
    }
}

/// The light of a page's picture, spilled over its top and gone where the list begins. It grows
/// with a pull past the top, so no edge of it ever shows.
private struct Wash: View {
    let glow: UIImage?

    /// Enough to reach from the highest status bar to the list.
    nonisolated static let height: CGFloat = 486
    /// How far over the page's own top the edge of the screen may be.
    static let rise = 70 + Headroom.usual

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The ground has its size before the light, which would slide into its place as it fades in otherwise.
        Color.clear
            .overlay {
                if let glow { Image(uiImage: glow).resizable().transition(.opacity) }
            }
            .frame(height: Self.height)
            // On a light page the whole of it would be a dark patch.
            .opacity(scheme == .light ? 0.5 : 1)
            .visualEffect { wash, proxy in
                // Counted from the edge of the screen. The space of the scroll view begins under the clock.
                let over = max(0, proxy.frame(in: .named(CardSpace.page)).minY)
                return wash.scaleEffect(1 + over / Self.height, anchor: .top).offset(y: -over)
            }
            .offset(y: -Self.rise)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The buttons over a page. Scrolled down they become a header: the page's title comes up between
/// them, the menu on the right turns into Play and the page sinks into its own colour behind it.
private struct PageHeader: View {
    /// How far the page scrolls before its title is in the header.
    let folds: CGFloat
    let tracks: [Track]
    let origin: Origin?
    let page: PageRef?
    /// The song of a song's page, whose menu it then has.
    let song: Track?
    /// The account the page is about, which has nothing to play. Its menu stays in the folded header.
    let profile: ProfileModel?
    let palette: Palette
    let offset: PageOffset
    let arrange: (arranging: Arranging, choices: Choices)?

    nonisolated static let height: CGFloat = 40

    @Environment(\.card) private var card
    @State private var narrows = false

    /// How far the page has turned into its header, from 0 to 1.
    nonisolated static func progress(_ scrolled: CGFloat, folds: CGFloat) -> CGFloat { segment(scrolled, folds - 34, folds + 22) }

    var body: some View {
        let filtered = arrange.map { $0.arranging.sieve != .open } ?? false
        let p = profile == nil ? Self.progress(offset.y, folds: folds) : 0
        HStack {
            Button { card?.close() } label: {
                Icon("chevron-left", size: 21)
                    .foregroundStyle(Theme.title)
                    .offset(x: -1)
                    .frame(width: 40, height: 40)
                    .ground(in: Circle())
                    .contentShape(Circle().inset(by: -2))
            }
            .buttonStyle(GroundPress())
            .accessibilityLabel(Words.navBack)
            Spacer()
            if profile.map(ProfileActions.has) ?? true { menu(filtered: filtered, p) }
        }
        .padding(.horizontal, 16)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $narrows) {
            if let arrange { NarrowSheet(arranging: arrange.arranging, choices: arrange.choices) }
        }
    }

    /// The menu of the page, which turns into Play by `p` as the page folds.
    private func menu(filtered: Bool, _ p: CGFloat) -> some View {
        ZStack {
            Menu {
                if let arrange {
                    Section {
                        Menu {
                            ArrangeItems(arranging: arrange.arranging, choices: arrange.choices) { narrows = true }
                        } label: {
                            Label(Words.sortAndFilter, icon: "arrow-up-down")
                        }
                    }
                }
                if let page { PageActions(page: page) }
                if let song { TrackActions(track: song, paged: true) }
                if let profile { ProfileActions(profile: profile) }
            } label: {
                Icon("ellipsis", size: 20)
                    .foregroundStyle(filtered ? palette.ink : Theme.title)
                    .frame(width: 40, height: 40)
                    .ground(tint: filtered ? palette.accent : nil, in: Circle())
                    .contentShape(Circle().inset(by: -2))
            }
            .opacity(1 - segment(p, 0, 0.6))
            .scaleEffect(mix(1, 0.7, p))
            .allowsHitTesting(p < 0.5)
            .accessibilityLabel(Words.commonMore)
            .accessibilityHidden(p > 0.5)
            if profile == nil {
                PlayRound(tracks: tracks, origin: origin, song: song, palette: palette)
                    .opacity(segment(p, 0.35, 1))
                    .scaleEffect(mix(0.6, 1, p))
                    .allowsHitTesting(p > 0.5)
                    .accessibilityHidden(p < 0.5)
            }
        }
    }
}

/// The colour of the page behind a folded header. It holds under the whole header and then runs out softly, so
/// no row shows through the title.
struct HeaderShade: View {
    var body: some View {
        LinearGradient(
            stops: (0...8).map { step in
                let t = CGFloat(step) / 8
                return .init(color: Theme.background.opacity(1 - t * t * (3 - 2 * t)), location: 0.82 + t * 0.18)
            }, startPoint: .top, endPoint: .bottom
        )
        .padding(.bottom, -18)
        .allowsHitTesting(false)
    }
}

struct RoundButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    static let size: CGFloat = 44

    var body: some View {
        Button {
            Haptic.tap()
            action()
        } label: {
            Icon(icon, size: 19, weight: 1.9)
                .foregroundStyle(Theme.title)
                .frame(width: Self.size, height: Self.size)
                .ground(in: Circle())
        }
        .buttonStyle(GroundPress())
        .accessibilityLabel(label)
    }
}

/// What has the place of the heart on a page without one: the download, or the radio of a page that
/// cannot be downloaded. It is a view of its own, so the page does not draw again with every step.
private struct OtherButton: View {
    let page: PageRef
    let accent: Color
    let hollow: Bool

    @Environment(AppModel.self) private var app

    var body: some View {
        if let whole = page.downloadable, app.downloads.state(of: whole) != nil || app.downloads.offers(whole.provider) {
            DownloadButton(whole: whole, accent: accent, hollow: hollow)
        } else if app.core?.abilities(provider: page.provider).radio == true {
            RoundButton(icon: "radio", label: Words.menuStartRadio) { app.radio(page) }
                .disabled(hollow)
                .opacity(hollow ? 0.4 : 1)
        }
    }
}

/// Downloads a collection, shows how far that is and takes the download away. It is empty where
/// nothing can be downloaded.
struct DownloadButton: View {
    let whole: Downloadable
    let accent: Color
    /// Whether there are no songs to download.
    var hollow = false

    @Environment(AppModel.self) private var app
    @State private var asks = false

    var body: some View {
        let download = app.downloads.state(of: whole)
        if download != nil || app.downloads.offers(whole.provider) {
            let state = download?.state
            let underway = state == .waiting || state == .running
            Button { tap(state) } label: {
                ZStack {
                    Ring(share: Double(download?.share ?? 0), accent: accent).opacity(underway ? 1 : 0)
                    Icon(icon(state), size: underway ? 12 : 19, weight: 1.9)
                        .foregroundStyle(Theme.title)
                        .id(icon(state))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                .animation(.smooth(duration: 0.25), value: state)
                .frame(width: 44, height: 44)
                .ground(in: Circle())
            }
            .buttonStyle(GroundPress())
            .disabled(hollow && state == nil)
            .opacity(hollow && state == nil ? 0.4 : 1)
            .accessibilityLabel(label(state))
            .confirmationDialog(Words.menuRemoveDownload, isPresented: $asks, titleVisibility: .visible) {
                Button(Words.settingsSoloistRemove, role: .destructive) { app.downloads.remove(whole) }
            }
        }
    }

    private func tap(_ state: DownloadState?) {
        switch state {
        case .done:
            Haptic.tap()
            asks = true
        case .waiting, .running:
            Haptic.tap()
            app.downloads.remove(whole)
        case .failed, nil: app.downloads.download(whole)
        }
    }

    private func icon(_ state: DownloadState?) -> String {
        switch state {
        case .done: "check"
        case .waiting, .running: "x"
        case .failed: "refresh-cw"
        case nil: "download"
        }
    }

    private func label(_ state: DownloadState?) -> String {
        switch state {
        case .done: Words.menuRemoveDownload
        case .waiting, .running: Words.downloadsCancel
        case .failed: Words.troubleRetry
        case nil: Words.menuDownload
        }
    }
}

/// The one filled button of a page.
struct PlayCapsule: View {
    let tracks: [Track]
    var origin: Origin?
    /// The one song it is about, wherever that was started from.
    var song: Track?
    /// Whether it plays `tracks` as they are and not all that `origin` names.
    var listed = false
    let palette: Palette

    static let size = CGSize(width: 142, height: 44)

    @Environment(Player.self) private var player

    var body: some View {
        let own = song.map(player.plays) ?? (player.plays(origin) && (!listed || tracks.contains(where: player.plays)))
        let pauses = own && player.wantsPlay
        Button {
            Haptic.tap()
            if own {
                player.toggle()
            } else {
                player.playAll(tracks, from: origin, listed: listed)
            }
        } label: {
            HStack(spacing: 7) {
                if player.opening == origin, origin != nil {
                    ProgressView().controlSize(.small).tint(palette.ink).frame(width: 16, height: 16)
                } else {
                    Icon(pauses ? "pause-filled" : "play-filled", size: 16)
                }
                Text(pauses ? Words.playPause : Words.commonPlay).type(.calloutSemi).contentTransition(.opacity)
            }
            .foregroundStyle(palette.ink)
            .frame(width: Self.size.width, height: Self.size.height)
            .ground(tint: palette.accent, in: Capsule())
            .animation(.easeOut(duration: 0.18), value: pauses)
        }
        .buttonStyle(GroundPress())
    }
}

/// The same button as a disc, for a header.
private struct PlayRound: View {
    let tracks: [Track]
    var origin: Origin?
    var song: Track?
    let palette: Palette

    @Environment(Player.self) private var player

    var body: some View {
        let own = song.map(player.plays) ?? player.plays(origin)
        let pauses = own && player.wantsPlay
        Button {
            Haptic.tap()
            if own {
                player.toggle()
            } else {
                player.playAll(tracks, from: origin)
            }
        } label: {
            Group {
                if player.opening == origin, origin != nil {
                    ProgressView().controlSize(.small).tint(palette.ink)
                } else {
                    Icon(pauses ? "pause-filled" : "play-filled", size: 18).offset(x: pauses ? 0 : 1)
                }
            }
                .foregroundStyle(palette.ink)
                .frame(width: 40, height: 40)
                .ground(tint: palette.accent, in: Circle())
        }
        .buttonStyle(GroundPress())
        .disabled(!tracks.contains(where: \.playable))
        .accessibilityLabel(pauses ? Words.playPause : Words.commonPlay)
    }
}
