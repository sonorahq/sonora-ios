import SwiftUI

/// Picks the first screen: the sign-in page, or the app itself with the accounts kept on the phone.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if app.core == nil {
                Notice(icon: "circle-alert", title: Words.startFailed)
            } else {
                if !app.accounts.isEmpty, app.arrival?.settled != false {
                    Underlay(style: Appearance.shared.style) { Pages() }
                        .ignoresSafeArea()
                        // VoiceOver reads the page before the bar over it.
                        .accessibilitySortPriority(1)
                    Stage()
                }
                // It stays over the app until it has faded by itself.
                if app.accounts.isEmpty || app.arrival != nil {
                    Threshold().transition(.asymmetric(insertion: .opacity, removal: .identity)).zIndex(1)
                }
            }
        }
        .modifier(MenuSheets())
        .overlay(alignment: .top) { ToastHost() }
        .font(.inter(16))
        .foregroundStyle(Theme.body)
        .tint(Theme.title)
        .animation(.easeInOut(duration: 0.6), value: player.palette)
        .animation(.easeOut(duration: 0.3), value: app.accounts.isEmpty)
        .background { Dresser() }
        .onReceive(NotificationCenter.default.publisher(for: ImageStore.hopeful).receive(on: RunLoop.main)) { _ in
            player.missedArtwork()
        }
        // Nothing that was open for an account stays over the welcome.
        .onChange(of: app.accounts.isEmpty) { _, none in if none { app.sheet = nil } }
        .onChange(of: app.library.forgotten) { app.widgets.readRecents() }
        .onChange(of: Appearance.shared.adaptive) { app.widgets.publish() }
        .onChange(of: phase) { _, phase in
            if phase == .active {
                app.checkAccounts()
                NotificationCenter.default.post(name: ImageStore.hopeful, object: nil)
            }
            if phase == .background { app.downloads.leave() }
        }
        // The app is inactive for a moment whenever something of the system's comes over it.
        .onChange(of: phase, initial: true) { _, phase in
            guard phase != .inactive else { return }
            app.own.stands(inFront: phase == .active)
            player.rest(phase == .background)
        }
    }
}

/// Follows the player, so that the root is not drawn anew as it opens.
private struct Dresser: View {
    @Environment(Shell.self) private var shell

    var body: some View { WindowDress(style: shell.covering ? .dark : Appearance.shared.style) }
}

/// Sonora's mark: five bars, drawn rather than shipped as a picture.
struct Waveform: View {
    var body: some View {
        GeometryReader { box in
            let unit = box.size.width / 64
            HStack(spacing: unit * 5.33) {
                ForEach(Array([9.33, 23.33, 37.33, 23.33, 9.33].enumerated()), id: \.offset) { _, height in
                    Capsule().frame(width: unit * 4, height: unit * (height + 4))
                }
            }
            .frame(width: box.size.width, height: box.size.height)
        }
        .foregroundStyle(Theme.ink)
        .accessibilityLabel("Sonora")
    }
}

/// The four tabs, each with a stack of its own that stays as it was left. A tab is built the first
/// time it is opened.
private struct Pages: View {
    @Environment(Shell.self) private var shell
    @State private var visited: Set<TabID> = [.home]

    var body: some View {
        ZStack {
            ForEach(TabID.allCases, id: \.self) { tab in
                let shown = tab == shell.tab
                if shown || visited.contains(tab) {
                    TabStack(tab: tab)
                        .opacity(shown ? 1 : 0)
                        .animation(.easeOut(duration: shown ? 0.22 : 0.12), value: shown)
                        .allowsHitTesting(shown)
                        // An outer view that says it is not hidden would undo this, so it says all of it.
                        .accessibilityHidden(!shown || shell.covering)
                }
            }
        }
        .onChange(of: shell.tab, initial: true) { _, tab in visited.insert(tab) }
    }
}

private struct TabStack: View {
    let tab: TabID

    @Environment(Shell.self) private var shell

    var body: some View {
        CardPile(stack: shell.stack(tab), shown: shell.tab == tab) {
            switch tab {
            case .home: HomePage()
            case .new: NewPage()
            case .search: SearchPage()
            case .library: LibraryPage()
            }
        }
        .environment(\.tab, tab)
    }
}

private struct TabKey: EnvironmentKey {
    static let defaultValue = TabID.home
}

private struct UnseenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a view is kept but lies under another tab, another page or the open player. Whatever
    /// moves by itself rests meanwhile, since a hidden view would still draw every frame.
    var unseen: Bool {
        get { self[UnseenKey.self] }
        set { self[UnseenKey.self] = newValue }
    }

    /// The tab a view belongs to.
    var tab: TabID {
        get { self[TabKey.self] }
        set { self[TabKey.self] = newValue }
    }
}

extension View {
    /// Makes an upright page of the app: it folds the bar as it scrolls and leaves room for it at
    /// the end.
    func page() -> some View { modifier(PageScroll(root: false)).ownEdge() }

    /// The first page of a tab, which also comes back to its top when the tab is tapped again.
    func rootPage() -> some View { modifier(PageScroll(root: true)) }

    /// Takes the system's scroll edge from under the clock of a page whose header draws a shade of its own.
    func ownEdge() -> some View { modifier(OwnEdge()) }
}

private struct OwnEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.scrollEdgeEffectHidden(true, for: .top) } else { content }
    }
}

private struct PageScroll: ViewModifier {
    let root: Bool

    @Environment(Shell.self) private var shell
    @Environment(\.tab) private var tab
    @Environment(\.card) private var card
    @State private var position = ScrollPosition()
    @State private var atTop = true

    /// How far a page is scrolled and how far it goes.
    private struct Place: Equatable {
        let offset: CGFloat
        let end: CGFloat
        /// Whether it is pulled past its end.
        let past: Bool
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .contentMargins(.bottom, shell.look.room, for: .scrollContent)
            // The scroll bar ends over the app's bar and begins under the buttons of a page.
            .contentMargins(.bottom, shell.look.room, for: .scrollIndicators)
            .contentMargins(.top, root ? 0 : 44, for: .scrollIndicators)
            .onScrollGeometryChange(for: Place.self) { page in
                // The bounce past the end is not a scroll back up. The container's size leaves the insets out.
                let end = max(0, page.contentSize.height - page.containerSize.height)
                let offset = page.contentOffset.y + page.contentInsets.top
                return Place(offset: min(offset, end), end: end, past: offset > end)
            } action: { old, new in
                atTop = new.offset < 4
                if tab == shell.tab, old.past, new.end > old.end { shell.swings() }
                // Rows that land move the page as well, which nobody scrolled. So does closing it.
                guard tab == shell.tab, card?.leaving != true, old.end == new.end || atTop else { return }
                shell.scrolled(to: new.offset, by: new.offset - old.offset)
            }
            .onAppear { if atTop, tab == shell.tab { shell.unfold() } }
            .onScrollPhaseChange { _, phase in
                guard tab == shell.tab else { return }
                switch phase {
                case .tracking: shell.held()
                case .interacting: shell.touched()
                case .idle: shell.rested()
                default: shell.lifted()
                }
            }
            .onChange(of: shell.ascents[tab]) {
                if root { withAnimation(.smooth(duration: 0.45)) { position.scrollTo(edge: .top) } }
            }
            .background(Theme.background)
    }
}
