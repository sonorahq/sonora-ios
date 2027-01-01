import SwiftUI

/// The coordinate spaces a page names for what is inside.
enum PageSpace {
    /// The whole length of a tab's first page, which does not move as it scrolls.
    static let content = "content"
}

/// The first page of a tab: a large title with the account beside it, over whatever the tab has.
struct TabPage<Content: View>: View {
    let title: String
    var refresh: (() async -> Void)?
    /// A round button beside the account.
    var tool: AnyView?
    /// How far everything on the page stands above its place.
    var lift: @MainActor () -> CGFloat = { 0 }
    @ViewBuilder var content: Content

    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text(title).type(.largeTitle).foregroundStyle(Theme.title).accessibilityAddTraits(.isHeader)
                    Spacer()
                    tool
                    Button {
                        app.sheet = .accounts
                    } label: {
                        AccountBadge(account: app.active, size: 36).contentShape(Circle().inset(by: -4))
                    }
                    .buttonStyle(PressStyle(scale: 0.9))
                    .accessibilityLabel(Words.settingsProviderAccounts)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, -6)
                .padding(.bottom, 22)
                content
            }
            .frame(maxWidth: .infinity)
            .coordinateSpace(.named(PageSpace.content))
            .modifier(Lifted(by: lift))
        }
        .rootPage()
        .environment(\.growsRows, true)
        .modifier(Refreshing(run: refresh))
        .modifier(StatusShade())
        .headroom()
    }
}

/// Moves something up by a distance that may change with every frame, and draws only that anew.
struct Lifted: ViewModifier {
    let by: @MainActor () -> CGFloat

    func body(content: Content) -> some View { content.offset(y: -by()) }
}

private struct Refreshing: ViewModifier {
    let run: (() async -> Void)?

    func body(content: Content) -> some View {
        if let run { content.refreshable { await run() } } else { content }
    }
}

/// The space every page keeps between the status bar and its title or its buttons.
enum Headroom {
    static let usual: CGFloat = 8
    /// On a phone with a low status bar, where the clock stands right over the page.
    static let low: CGFloat = 16
}

extension View {
    /// Moves a page's top down from the status bar.
    func headroom() -> some View {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        return safeAreaPadding(.top, (window?.safeAreaInsets.top ?? 59) < 30 ? Headroom.low : Headroom.usual)
    }
}

/// Builds a list over a few frames, so that a finger that scrolls the page as its data comes feels
/// nothing of it. `content` gets how many steps are in, and `.max` once all of them are.
struct Gradual<Content: View>: View {
    let steps: Int
    @ViewBuilder let content: (Int) -> Content

    @Environment(\.card) private var card
    @State private var step = 1

    var body: some View {
        content(step >= steps ? .max : step)
            .task {
                while step < steps, !Task.isCancelled {
                    await card?.rests()
                    try? await Task.sleep(for: .milliseconds(12))
                    step += 1
                }
            }
    }
}

/// Lets what scrolls up behind the clock blur into the system's soft scroll edge. The page sinks into its own
/// colour instead before iOS 26, and with Reduce Transparency, where the system draws a solid strip that cuts it.
private struct StatusShade: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(solid, for: .top)
                .overlay(alignment: .top) { if solid { sinking } }
        } else {
            content.overlay(alignment: .top) { sinking }
        }
    }

    private var sinking: some View {
        Color.clear
            .frame(height: 0)
            .background {
                LinearGradient(
                    stops: (0...12).map { step in
                        let t = CGFloat(step) / 12
                        return .init(color: Theme.background.opacity(1 - segment(t, 0.3, 1)), location: t)
                    }, startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()
            }
            .allowsHitTesting(false)
    }
}

/// A plain page inside a tab: a way back, a large title and a list. The title moves up beside the
/// way back once the list scrolls.
struct SubPage<Content: View>: View {
    let title: String
    var under = ""
    /// The search in the page's list, for a page that has one.
    var finding: Finding?
    /// A round button across from the way back.
    var tool: AnyView?
    @ViewBuilder var content: Content

    @Environment(\.card) private var card
    @State private var offset = PageOffset()

    var body: some View {
        FindScroll(finding: finding) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).type(.largeTitle).foregroundStyle(Theme.title).accessibilityAddTraits(.isHeader)
                        .accessibilityActions {
                            if let finding { Button(Words.commonSearch) { finding.open() } }
                        }
                    if !under.isEmpty { Text(under).type(.callout).foregroundStyle(Theme.muted) }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 52)
                .padding(.bottom, 12)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .closedByEscape(card)
            // A list has its search only once it is read.
            .onChange(of: finding != nil, initial: true) { card?.tidies = { [finding] in finding?.close() } }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            offset.y = y
        }
        .page()
        .environment(\.growsRows, true)
        .overlay(alignment: .top) {
            SubHeader(title: title, offset: offset, finding: finding, tool: tool) { card?.close() }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .headroom()
    }
}

private struct SubHeader: View {
    let title: String
    let offset: PageOffset
    let finding: Finding?
    let tool: AnyView?
    let back: () -> Void

    var body: some View {
        let finds = finding?.isOpen == true
        let p = finds ? 0 : segment(offset.y, 44, 84)
        ZStack {
            Text(title)
                .type(.headline)
                .foregroundStyle(Theme.title)
                .fadesOut(title)
                .padding(.horizontal, finding != nil && tool != nil ? 118 : 68)
                .offset(y: mix(10, 0, p))
                .opacity(p)
                .accessibilityHidden(true)
            HStack {
                Button(action: back) {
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
                HStack(spacing: 10) {
                    if let finding, !finds {
                        FindButton(finding: finding).transition(.opacity)
                    }
                    tool
                }
            }
            .padding(.horizontal, 16)
            if let finding, finds {
                FindField(finding: finding, prompt: Words.commonSearch, trailing: tool == nil ? 0 : 40)
                    .padding(.horizontal, 16)
                    .transition(.scale(scale: 0.92, anchor: .trailing).combined(with: .opacity))
            }
        }
        .frame(height: 40)
        .background(alignment: .top) {
            HeaderShade().ignoresSafeArea().opacity(segment(offset.y, 4, 40))
        }
    }
}

/// The account's picture, or the first letters of its name.
struct AccountBadge: View {
    let name: String
    let avatar: String?
    var size: CGFloat = 36

    init(name: String, avatar: String?, size: CGFloat = 36) {
        (self.name, self.avatar, self.size) = (name, avatar, size)
    }

    init(account: Account?, size: CGFloat = 36) {
        self.init(name: account?.name ?? "", avatar: account?.avatar, size: size)
    }

    var body: some View {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init)
        ZStack {
            Circle().fill(Theme.surface)
            if let avatar {
                Cover(address: avatar, icon: "user-round", round: true)
            } else if !letters.isEmpty {
                Text(letters.joined().uppercased()).type(.footnoteMedium).foregroundStyle(Theme.body)
                    // The circle does not grow with the text.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
            } else {
                Icon("user-round", size: size * 0.45).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size, height: size)
    }
}
