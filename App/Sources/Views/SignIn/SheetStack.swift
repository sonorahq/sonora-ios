import SwiftUI
import UIKit

/// How tall a sheet stands for one of its pages.
enum Stature: Equatable {
    case full
    case points(CGFloat)
}

/// A sheet that is a stack of pages. It is as tall as the page on top, and grows or shrinks in one
/// motion with the push or the way back.
struct SheetStack<Root: View, Page: View>: View {
    @Binding var path: [SheetRoute]
    @ViewBuilder var root: Root
    @ViewBuilder var page: (SheetRoute) -> Page

    @Environment(\.dismiss) private var dismiss
    @State private var stand: SheetStand
    /// The path the navigation controller has been given, while a later request may still be waiting.
    @State private var shown: [SheetRoute]

    /// `starts` is how tall it opens, until its first page has told its height.
    init(
        path: Binding<[SheetRoute]>, starts: Stature = .points(320), @ViewBuilder root: () -> Root,
        @ViewBuilder page: @escaping (SheetRoute) -> Page
    ) {
        _path = path
        _shown = State(initialValue: path.wrappedValue)
        _stand = State(initialValue: SheetStand(starts))
        self.root = root()
        self.page = page
    }

    var body: some View {
        let stature = stand.stature(of: shown.last)
        NavigationStack(path: Binding(get: { shown }, set: { next in
            // A system back gesture already owns its transition. A second push has to wait for it.
            if next.count < shown.count || stand.stack?.transitionCoordinator == nil { shown = next }
            path = next
        })) {
            root.navigationDestination(for: SheetRoute.self) { route in
                page(route)
                    .environment(\.sheetRoute, route)
                    .environment(
                        \.page,
                        PagePlace(
                            leave: { if let index = path.firstIndex(of: route) { path.removeSubrange(index...) } },
                            uncover: {
                                if let index = path.firstIndex(of: route) { path.removeSubrange((index + 1)...) }
                            },
                            isOpen: { path.contains(route) }))
            }
            .environment(\.page, PagePlace(leave: { dismiss() }, uncover: { path = [] }, isOpen: { true }))
        }
        .environment(\.closeSheet) { dismiss() }
        .environment(\.openPage) { route in
            guard path.last != route else { return }
            path.append(route)
        }
        .environment(\.sheetStand, stand)
        .foregroundStyle(Theme.body)
        .tint(Theme.title)
        .presentationDetents([stand.settled.detent])
        .onChange(of: stature, initial: true) { _, stature in if let stature { stand.follow(stature) } }
        .onChange(of: path) { syncPath() }
        .onChange(of: shown) { FrameMeter.watch("sheet") }
        .onChange(of: shown.count, initial: true) { _, count in stand.pages = count + 1 }
        .onDisappear { stand.close() }
        .presentationDragIndicator(.hidden)
        // On the glass of a low sheet the pages would change their colour whenever it grows or shrinks.
        .presentationBackground(Theme.surface)
    }

    /// Reusing a destination while its previous controller is sliding away can leave an empty page.
    /// Once the slide ends, only the most recent request matters.
    private func syncPath() {
        guard shown != path else { return }
        if let moving = stand.stack?.transitionCoordinator,
            moving.animate(alongsideTransition: nil, completion: { _ in
                MainActor.assumeIsolated { shown = path }
            }) { return }
        shown = path
    }
}

extension Stature {
    /// The height in points, or nothing for a page that fills the screen.
    fileprivate var points: CGFloat? { if case .points(let height) = self { height } else { nil } }

    fileprivate var detent: PresentationDetent {
        switch self {
        case .full: .large
        case .points(let height): .height(height)
        }
    }
}

extension CGFloat {
    /// The next whole point, for a height that comes out of a layout and goes into the next one. The layout
    /// returns thirds of a point a hair off, and the two would answer each other without end.
    fileprivate var whole: CGFloat { (self - 0.1).rounded(.up) }
}

/// Moves a sheet between heights. SwiftUI jumps from one to the next, so the sheet's own controller
/// does it, and SwiftUI learns of the new height once the sheet stands.
@MainActor
@Observable
final class SheetStand {
    /// The height SwiftUI knows.
    private(set) var settled: Stature
    /// What the pages told of themselves without the bar over them, the first one without a route.
    private var statures: [SheetRoute?: Stature] = [:]
    /// How tall the bar over every page is, or zero until the first one is laid out.
    var bar: CGFloat = 0
    private var target: Stature
    /// The lowest the sheet has been since it last stood, or nothing when it filled the screen all along. One
    /// that is sent elsewhere before it stands is still as low as it was on its way there.
    private var lowest: CGFloat?
    @ObservationIgnored fileprivate weak var stack: UINavigationController?
    /// How many pages the stack is to have. It holds back a page that is opened while another one still slides away.
    @ObservationIgnored fileprivate var pages = 1
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var endings: [() -> Void] = []
    /// How long the sheet takes from one height to another.
    private static let motion = Duration.seconds(0.8)

    init(_ start: Stature) {
        settled = start
        target = start
        lowest = start.points
    }

    /// How tall a page is, or nothing for one that has yet to be laid out.
    func stature(of route: SheetRoute?) -> Stature? {
        switch statures[route] {
        case .points(let height): bar > 0 ? .points(bar + height) : nil
        case .full: .full
        case nil: route?.fills == true ? .full : nil
        }
    }

    /// Keeps how tall a page is under the bar.
    func note(_ stature: Stature, of route: SheetRoute?) {
        if statures[route] != stature { statures[route] = stature }
    }

    /// How far a page that fills the screen reaches below the sheet, which can be on its way there or back.
    /// A list only makes the rows it has room for, so without it they would come and go as the sheet moves.
    var overhang: CGFloat {
        guard let lowest, let screen = stack?.view.window?.bounds.height else { return 0 }
        return max(0, screen - lowest)
    }

    /// Runs `ending` when the sheet closes, for a page that another one may lie over by then.
    func whenClosed(_ ending: @escaping () -> Void) { endings.append(ending) }

    fileprivate func close() {
        settling?.cancel()
        for ending in endings { ending() }
        endings = []
    }

    private var presented: UIViewController? {
        var top: UIViewController? = stack
        while let parent = top?.parent { top = parent }
        return top
    }

    /// Whether a page slides in or away, or is yet to. It keeps the height the sheet had before until it stands.
    private var turns: Bool {
        guard let stack else { return false }
        return stack.transitionCoordinator != nil || stack.viewControllers.count != pages
    }

    /// Goes to `stature`, after the finger let go when it is still swiping a page away.
    func follow(_ stature: Stature) {
        guard let moving = stack?.transitionCoordinator, moving.isInteractive else { return move(to: stature) }
        moving.notifyWhenInteractionChanges { [weak self] moving in
            MainActor.assumeIsolated { if !moving.isCancelled { self?.move(to: stature) } }
        }
    }

    func move(to stature: Stature) {
        guard stature != target else { return }
        target = stature
        lowest = [lowest, stature.points].compactMap(\.self).min()
        settling?.cancel()
        // Before it is on screen there is nothing to animate.
        guard let presented, let sheet = presented.presentationController as? UISheetPresentationController,
            stack?.view.window != nil
        else { return settle(at: stature) }
        settling = Task {
            // The system would bring the sheet forward, over a browser or a question that lies on it.
            while presented.presentedViewController != nil {
                try? await Task.sleep(for: .seconds(0.1))
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled else { return }
            Self.animate(sheet, to: stature)
            try? await Task.sleep(for: Self.motion)
            // The list is laid out anew once the sheet stands. That would cut it off on a page that still has the old
            // height, which a busy phone or quick taps bring about, and take it from under a finger.
            while !Task.isCancelled, turns || stack?.topViewController?.view.scrolls == true {
                try? await Task.sleep(for: .seconds(0.1))
            }
            if !Task.isCancelled { settle(at: stature) }
        }
    }

    private func settle(at stature: Stature) {
        settled = stature
        lowest = stature.points
    }

    private static func animate(_ sheet: UISheetPresentationController, to stature: Stature) {
        let detent: UISheetPresentationController.Detent = switch stature {
        case .full: .large()
        case .points(let height): .custom(identifier: .init("page-\(height)")) { _ in height }
        }
        sheet.animateChanges {
            sheet.detents = [detent]
            sheet.selectedDetentIdentifier = detent.identifier
        }
    }
}

extension UIView {
    /// Whether a finger moves something in it, or what one let go of still runs on.
    fileprivate var scrolls: Bool {
        if let list = self as? UIScrollView, list.isTracking || list.isDecelerating { return true }
        return subviews.contains(where: \.scrolls)
    }
}

/// One page of a sheet that is a stack, under the system's own bar with the way back, the title and
/// the cross.
///
/// Every page has a ground in the colour of the sheet, so that it hides the one it slides over.
struct StackPage<Content: View>: View {
    enum Room {
        /// The system's grouped list, which takes sections. The sheet fills the screen.
        case list
        /// It scrolls, and has the sheet fill the screen.
        case full
        /// A grouped list as well, in a sheet as tall as what is on it.
        case fitting
        /// What is on it takes the whole page, such as a web page that scrolls by itself.
        case bare
    }

    let title: String
    /// Whether it is the first page, with nothing to go back to.
    var root = false
    var room = Room.full
    /// A second action, across from the cross on a first page and beside it on the others.
    var side: (icon: String, label: String, run: () -> Void)?
    @ViewBuilder var content: Content

    @Environment(\.closeSheet) private var close
    @Environment(\.sheetStand) private var stand
    @Environment(\.sheetRoute) private var route
    @State private var list: CGFloat = 0

    var body: some View {
        let overhang = stand?.overhang ?? 0
        Group {
            switch room {
            case .list, .fitting:
                List { content.listRowBackground(Theme.row) }
                    .contentMargins(.top, room == .fitting ? 8 : nil, for: .scrollContent)
                    // A margin counts as content, so a page that tells its height has none.
                    .contentMargins(.bottom, room == .fitting ? nil : overhang, for: .scrollContent)
                    .padding(.bottom, -overhang)
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .scrollBounceBehavior(room == .fitting ? .basedOnSize : .automatic)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height.whole } action: { list = $1 }
                    .font(.inter(17))
            case .bare:
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .bottom)
            case .full: scrolling
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top.whole } action: { if $0 > 0 { stand?.bar = $0 } }
        .onChange(of: stature, initial: true) { _, stature in
            if let stature { stand?.note(stature, of: route) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buttons }
        .containerBackground(Theme.surface, for: .navigation)
        // The ground of the system ends where the sheet did when the page came.
        .background { Theme.surface.ignoresSafeArea().padding(.bottom, -overhang) }
        .background { StackHook(stand: stand, route: route) }
    }

    private var scrolling: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 4)
                .padding(.bottom, 32)
        }
        .scrollClipDisabled()
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        if let side {
            ToolbarItem(placement: root ? .topBarLeading : .topBarTrailing) {
                Button(action: side.run) {
                    if root { Text(side.label) } else { Icon.picture(side.icon) }
                }
                .accessibilityLabel(side.label)
            }
        }
        if #available(iOS 26, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { Button(role: .close, action: close) }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: close) { Icon.picture("x") }.accessibilityLabel(Words.devicesJamCodeClose)
            }
        }
    }

    /// How tall the page is under the bar, once it is laid out.
    private var stature: Stature? {
        guard room == .fitting else { return .full }
        return list > 0 ? .points(list) : nil
    }
}

extension View {
    /// Colours the ground of a list row that answers a finger. The system's own ground alone lights up under
    /// one and rounds as the row is swiped aside, so it is painted and not replaced.
    func painted() -> some View { modifier(PaintedRow()) }
}

private struct PaintedRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowBackground(Color?.none)
            .background { RowPaint(colour: UIColor(Theme.row), pressed: UIColor(Theme.ink.opacity(0.12))) }
    }
}

/// Finds the cell it lies in and paints its ground after every change the list makes to it.
private struct RowPaint: UIViewRepresentable {
    let colour: UIColor
    /// What lies over the colour under a finger.
    let pressed: UIColor

    func makeUIView(context: Context) -> Finder { Finder() }

    func updateUIView(_ view: Finder, context: Context) { view.paints = (colour, pressed) }

    final class Finder: UIView {
        var paints = (colour: UIColor.clear, pressed: UIColor.clear) {
            didSet { if paints != oldValue { found?.setNeedsUpdateConfiguration() } }
        }
        private weak var found: UICollectionViewCell?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            find()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            find()
        }

        /// A list hands its cells from row to row, so this one may lie in another by now.
        private func find() {
            var next = superview
            while let here = next, !(here is UICollectionViewCell) { next = here.superview }
            guard window != nil, let cell = next as? UICollectionViewCell, cell !== found else { return }
            found = cell
            cell.configurationUpdateHandler = { [weak self] cell, state in
                guard let self, isDescendant(of: cell), var ground = cell.backgroundConfiguration else { return }
                let (colour, pressed) = paints
                ground.backgroundColor = state.isHighlighted || state.isSelected ? pressed.over(colour) : colour
                cell.backgroundConfiguration = ground
            }
            cell.setNeedsUpdateConfiguration()
        }
    }
}

extension UIColor {
    /// The colour laid over an opaque one, by the opacity it has.
    fileprivate func over(_ ground: UIColor) -> UIColor {
        UIColor { [self] traits in
            var top = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(0))
            var low = top
            resolvedColor(with: traits).getRed(&top.r, green: &top.g, blue: &top.b, alpha: &top.a)
            ground.resolvedColor(with: traits).getRed(&low.r, green: &low.g, blue: &low.b, alpha: &low.a)
            return UIColor(
                red: mix(low.r, top.r, top.a), green: mix(low.g, top.g, top.a), blue: mix(low.b, top.b, top.a), alpha: 1)
        }
    }
}

private struct CloseSheetKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct OpenPageKey: EnvironmentKey {
    static let defaultValue: (SheetRoute) -> Void = { _ in }
}

/// What a page can do about its own place in the stack.
struct PagePlace {
    /// Goes back to the page before this one, whatever lies over it. The first page closes the sheet.
    var leave: () -> Void = {}
    /// Goes back to this page from those over it.
    var uncover: () -> Void = {}
    /// Whether the page is still in the stack. One that another page hides is, and so is one the
    /// finger is only half done with swiping away.
    var isOpen: () -> Bool = { true }
}

private struct PagePlaceKey: EnvironmentKey {
    static var defaultValue: PagePlace { PagePlace() }
}

private struct SheetRouteKey: EnvironmentKey {
    static let defaultValue: SheetRoute? = nil
}

private struct SheetStandKey: EnvironmentKey {
    static let defaultValue: SheetStand? = nil
}

extension EnvironmentValues {
    /// Closes the whole sheet from any of its pages.
    var closeSheet: () -> Void {
        get { self[CloseSheetKey.self] }
        set { self[CloseSheetKey.self] = newValue }
    }

    /// Opens another page of the sheet over the one on top.
    var openPage: (SheetRoute) -> Void {
        get { self[OpenPageKey.self] }
        set { self[OpenPageKey.self] = newValue }
    }

    var page: PagePlace {
        get { self[PagePlaceKey.self] }
        set { self[PagePlaceKey.self] = newValue }
    }

    /// The page of a sheet a view is on, or nothing on the first one.
    var sheetRoute: SheetRoute? {
        get { self[SheetRouteKey.self] }
        set { self[SheetRouteKey.self] = newValue }
    }

    var sheetStand: SheetStand? {
        get { self[SheetStandKey.self] }
        set { self[SheetStandKey.self] = newValue }
    }
}

/// Has the sheet take the height of a page the listener swipes back to, keeps a page that slides away
/// whole while the sheet shrinks around it, and lets the swipe back start beside a sheet that floats.
private struct StackHook: UIViewControllerRepresentable {
    let stand: SheetStand?
    /// The page it lies in, or nothing for the first one.
    let route: SheetRoute?

    func makeUIViewController(context: Context) -> Hook { Hook() }

    func updateUIViewController(_ hook: Hook, context: Context) {
        hook.stand = stand
        hook.route = route
    }

    final class Hook: UIViewController, UIGestureRecognizerDelegate {
        weak var stand: SheetStand?
        var route: SheetRoute?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            stand?.stack = navigationController
            unclip()
            transitionCoordinator?.animate { [weak self] _ in self?.unclip() }
            guard let stack = navigationController, let moving = stack.transitionCoordinator else { return }
            if moving.isInteractive {
                if let stature = stand?.stature(of: route) { stand?.follow(stature) }
            } else if moving.presentationStyle == .none, stack.view.isUserInteractionEnabled {
                // A tap on the outgoing bar can otherwise pop the next page before its list arrives.
                // Keep the system's interactive swipe untouched.
                if moving.animate(alongsideTransition: nil, completion: { [weak stack] _ in
                    stack?.viewIfLoaded?.isUserInteractionEnabled = true
                }) {
                    stack.view.isUserInteractionEnabled = false
                }
            }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            stand?.stack = navigationController
            reachEdge()
            unclip()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            unclip()
            transitionCoordinator?.animate { [weak self] _ in self?.unclip() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            unclip()
        }

        /// Keeps the layers that hold the page while it moves from cutting off what is below the new height, which
        /// the stack has at once.
        private func unclip() {
            guard let root = navigationController?.view else { return }
            var next = view.superview
            while let here = next {
                here.clipsToBounds = false
                if here === root { break }
                next = here.superview
            }
        }

        /// A sheet lower than the screen floats a little in from its sides, so a finger that comes
        /// from the edge lands beside it. The swipe is heard wherever the sheet could be.
        private func reachEdge() {
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            guard let swipe = navigationController?.interactivePopGestureRecognizer,
                let room = top.presentationController?.containerView
            else { return }
            // The hook of a page that is gone hears nothing, so the page on top takes over.
            swipe.delegate = self
            swipe.isEnabled = true
            if #available(iOS 26, *) {
                // Only the edge goes back, as on every other page of the app. The swipe from anywhere on
                // the page would also keep the one from beside the sheet from starting.
                navigationController?.interactiveContentPopGestureRecognizer?.isEnabled = false
            }
            if swipe.view !== room { room.addGestureRecognizer(swipe) }
        }

        /// Beside the sheet is as good as on it. Over it is not.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let sheet = navigationController?.view else { return false }
            return touch.location(in: sheet).y >= 0
        }

        /// A stack that starts a way back while a page is still moving would lose count of them.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let stack = navigationController else { return false }
            return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
        }

        /// The edge goes before every drag of what is on the page.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}
