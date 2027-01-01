import SwiftUI

/// The way into the app: the welcome with the services, the moment after the first sign-in, which has the
/// whole screen, and once the invitation to a Sonora account. Then it fades over Home.
struct Threshold: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var chosen: Service?
    /// The sign-in the page was shown for, which it keeps while it goes, so the welcome is not back
    /// for its last moment.
    @State private var kept: Arrival?
    /// Whether the tick and its words are out.
    @State private var spoken = false
    /// Whether the page of the Sonora account has taken the place of the tick.
    @State private var inviting = false
    @State private var leaving = false

    private var arrival: Arrival? { app.arrival ?? kept }

    var body: some View {
        GeometryReader { box in
            let small = box.size.height + box.safeAreaInsets.top + box.safeAreaInsets.bottom < 780
            ZStack {
                if inviting {
                    AccountStep(small: small, room: box.size.height, done: pass).transition(.opacity)
                } else if let arrival {
                    Success(arrival: arrival, shown: spoken)
                        // The words are gone before the page behind them shows.
                        .opacity(leaving ? 0 : 1)
                        .animation(.easeOut(duration: 0.2), value: leaving)
                        .transition(.opacity)
                } else {
                    welcome(small: small, room: box.size.height).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.3), value: arrival?.id)
            .animation(.easeOut(duration: 0.3), value: inviting)
        }
        // The sheets over it take the keyboard.
        .ignoresSafeArea(.keyboard)
        .background(Theme.background.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { if !inviting { leave() } }
        .opacity(leaving ? 0 : 1)
        .animation(.easeInOut(duration: 0.45).delay(0.15), value: leaving)
        .sheet(item: $chosen) { service in
            SignInSheet(service: service, kept: app.fallen.first { $0.kind == service.kind })
        }
        // VoiceOver would read the page behind it too.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .task(id: app.arrival?.id) { if app.arrival != nil { await arrive() } }
        .onChange(of: app.accounts.isEmpty) { _, none in if none { restart() } }
    }

    /// Says who signed in once the sheet is out of the way, and holds that until Home has something
    /// to show, though never for long.
    private func arrive() async {
        kept = app.arrival
        try? await Task.sleep(for: .seconds(still ? 0.1 : 0.45))
        guard !Task.isCancelled, let arrival = app.arrival else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AccessibilityNotification.Announcement(arrival.title).post()
        spoken = true
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled else { return }
        if arrival.invites {
            inviting = true
            // The pages are built once this one is there, since that would hold up its fade.
            try? await Task.sleep(for: .seconds(0.6))
            app.arrival?.settled = true
            return
        }
        app.arrival?.settled = true
        try? await Task.sleep(for: .seconds(0.4))
        for _ in 0..<20 where app.arrival?.ready == false && !Task.isCancelled {
            try? await Task.sleep(for: .seconds(0.1))
        }
        leave()
    }

    /// Goes on from the page of the Sonora account.
    private func pass() {
        Task {
            if app.arrival?.settled == false {
                app.arrival?.settled = true
                try? await Task.sleep(for: .seconds(0.3))
            }
            leave()
        }
    }

    /// Goes back to the welcome after the service has thrown the listener out again.
    private func restart() {
        app.arrival = nil
        kept = nil
        (spoken, inviting, leaving) = (false, false, false)
    }

    private func leave() {
        guard app.arrival?.settled == true, !leaving, let id = app.arrival?.id else { return }
        leaving = true
        Task {
            try? await Task.sleep(for: .seconds(0.65))
            if app.arrival?.id == id { app.arrived() }
        }
    }

    private func welcome(small: Bool, room: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                WelcomeMark(small: small, color: chosen.map { ServiceLook.of($0.slug).brand } ?? DotField.violet)
                Text(Words.loginWelcomeTitle)
                    .type(.title1)
                    .foregroundStyle(Theme.title)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, small ? 16 : 24)
                    .accessibilityAddTraits(.isHeader)
                ServiceRows(held: chosen) { chosen = $0 }
                    .padding(.vertical, 6)
                    .background(Theme.ink.opacity(0.07), in: .smooth(Radius.hero))
                    .clipShape(.smooth(Radius.hero))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, small ? 12 : 4)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity, minHeight: room)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Larger text makes the page scroll, and nothing may run into the clock.
        .overlay(alignment: .top) {
            Color.clear.frame(height: 0).background { Theme.background.ignoresSafeArea(edges: .top) }
        }
    }
}

/// Sonora's mark with its lights, over the pages of the way in.
struct WelcomeMark: View {
    let small: Bool
    var color = DotField.violet

    var body: some View {
        Waveform()
            .frame(width: small ? 72 : 104, height: small ? 72 : 104)
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, minHeight: small ? 96 : 150, maxHeight: 260)
            .background { DotField(color: color) }
    }
}

/// A tick over who signed in. The tick draws itself once `shown`, with one ring of lights.
struct Success: View {
    let arrival: Arrival
    /// Whether it has the whole screen rather than a sheet.
    var large = true
    let shown: Bool

    var body: some View {
        VStack(spacing: 4) {
            Icon("check", size: large ? 88 : 64, weight: 2)
                .foregroundStyle(Theme.title)
                .mask(alignment: .leading) {
                    Rectangle().scaleEffect(x: shown ? 1 : 0, anchor: .leading)
                }
                .animation(.easeOut(duration: 0.45), value: shown)
                .frame(maxWidth: .infinity)
                .frame(height: large ? 240 : 150)
                .background {
                    DotField(color: ServiceLook.of(arrival.slug).brand, beat: shown ? 1 : 0)
                        .opacity(shown ? 1 : 0)
                        .animation(.easeOut(duration: 0.4), value: shown)
                }
            Group {
                Text(arrival.title).type(large ? .title2 : .title3).foregroundStyle(Theme.title)
                Text(arrival.service).type(large ? .callout : .subhead).foregroundStyle(Theme.muted)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .animation(.easeOut(duration: 0.4).delay(0.12), value: shown)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, large ? 32 : 0)
        .padding(.bottom, large ? 60 : 32)
        // The announcement says it, and VoiceOver would read it a second time.
        .accessibilityHidden(true)
    }
}

/// The first account that signed in, for as long as the app says so.
struct Arrival: Equatable {
    let id = UUID()
    let slug: String
    let service: String
    let title: String
    /// Whether the page of the Sonora account comes next.
    let invites: Bool
    /// Whether the picture has been drawn. The pages are built after that, since building them
    /// would hold it up.
    var settled = false
    /// Whether Home has something to show.
    var ready = false

    init(_ account: Account, invites: Bool = false) {
        self.invites = invites
        (slug, service) = (account.slug, account.service)
        title = account.authenticated ? Words.loginSignedIn(name: account.name) : Words.loginGuestTitle
    }
}

/// How a service looks: its mark, its colour and what its name alone does not say. A service the
/// app has no mark for gets a plain note without a colour.
struct ServiceLook {
    let mark: String
    let brand: Color
    var aside: String?
    /// What to paste for a sign-in by hand. Most services need every cookie of a request.
    var pasting = Words.loginCookieHint

    /// The look of the service a slug belongs to. A second account's slug has its number after a
    /// dash.
    static func of(_ slug: String) -> ServiceLook {
        switch slug.split(separator: "-").first {
        case "spotify": ServiceLook(mark: "spotify", brand: Color(rgb: 0x1ed760))
        case "youtube": ServiceLook(mark: "youtubemusic", brand: Color(rgb: 0xff0033))
        case "deezer": 
            ServiceLook(mark: "deezer", brand: Color(rgb: 0xa238ff), pasting: Words.loginCookieNamedHint)
        case "apple": ServiceLook(mark: "applemusic", brand: Color(rgb: 0xfa2d48))
        case "subsonic": ServiceLook(mark: "subsonic", brand: Color(rgb: 0xffa31a), aside: "Navidrome")
        case "jellyfin": ServiceLook(mark: "jellyfin", brand: Color(rgb: 0x00a4dc))
        case "plex": ServiceLook(mark: "plex", brand: Color(rgb: 0xe5a00d))
        case "soundcloud": ServiceLook(mark: "soundcloud", brand: Color(rgb: 0xff5500))
        case "tidal": ServiceLook(mark: "tidal", brand: Color(.label))
        default: ServiceLook(mark: "music", brand: Color(.label))
        }
    }
}

extension Color {
    fileprivate init(rgb: UInt32) {
        self.init(
            red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255, blue: Double(rgb & 0xff) / 255)
    }
}

/// The services left to add, a page in the sheet of accounts. A guest's service stays among them, since an
/// account can take the guest's place.
struct ServicesPage: View {
    static let title = Words.addService

    @Environment(AppModel.self) private var app

    var body: some View {
        StackPage(title: Self.title, room: .fitting) {
            Section {
                ForEach(app.offered) { service in
                    let guest = app.isGuest(of: service)
                    NavigationLink(value: SheetRoute.signIn(service, guest: guest, kept: nil)) {
                        LabeledContent {
                            if let ways = service.ways(guest: guest) {
                                Text(ways).font(.inter(13)).foregroundStyle(Theme.muted)
                            }
                        } label: {
                            Label {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(service.name).foregroundStyle(Theme.title)
                                    if let aside = ServiceLook.of(service.slug).aside {
                                        Text(aside).font(.inter(13)).foregroundStyle(Theme.muted)
                                    }
                                }
                            } icon: {
                                SonoraIcon(ServiceLook.of(service.slug).mark, size: 22).foregroundStyle(Theme.body)
                            }
                        }
                    }
                    .painted()
                }
            }
        }
    }
}

/// Every service the core can sign in to, on the first screen. A sign-in that did not come back shows on
/// its service's row.
struct ServiceRows: View {
    /// The service whose sheet is open, which keeps its row lit.
    let held: Service?
    let choose: (Service) -> Void

    @Environment(AppModel.self) private var app
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(app.addable.enumerated()), id: \.element.slug) { index, service in
                if index > 0 { PanelLine(lead: 52) }
                ServiceRow(
                    service: service, guest: app.isGuest(of: service),
                    lapsed: app.lapsed[fallen(of: service)?.slug ?? service.slug], held: held?.slug == service.slug
                ) { choose(service) }
            }
            if !app.fallen.isEmpty {
                CapsuleButton(title: Words.troubleRetry, filled: false, busy: retrying) {
                    retrying = true
                    Task {
                        await app.restoreLapsed()
                        retrying = false
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
    }

    private func fallen(of service: Service) -> KeptAccount? { app.fallen.first { $0.kind == service.kind } }
}

extension Service: Identifiable {
    public var id: String { slug }

    /// What only some services offer. That a row signs in goes without saying.
    fileprivate func ways(guest: Bool) -> String? {
        methods.contains(.anonymous) && !guest ? Words.settingsProviderGuestSignIn : nil
    }
}

private struct ServiceRow: View {
    let service: Service
    let guest: Bool
    /// Why a kept sign-in to this service did not come back.
    let lapsed: String?
    let held: Bool
    let open: () -> Void

    var body: some View {
        let look = ServiceLook.of(service.slug)
        Button(action: open) {
            Face(service: service, look: look, detail: service.ways(guest: guest), lapsed: lapsed, held: held)
        }
        .buttonStyle(LitRow(held: held))
    }

    private struct Face: View {
        let service: Service
        let look: ServiceLook
        let detail: String?
        let lapsed: String?
        let held: Bool

        @Environment(\.rowPressed) private var pressed
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            HStack(spacing: 8) {
                Icon(look.mark, size: 22)
                    .foregroundStyle(pressed || held ? look.brand : Theme.body)
                    .padding(.trailing, 6)
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            name
                            if let aside = look.aside { Text(aside).type(.footnote).foregroundStyle(Theme.muted) }
                        }
                        .fixedSize()
                        name
                    }
                    if let lapsed { Text(lapsed).type(.footnote).foregroundStyle(Theme.muted) }
                }
                .multilineTextAlignment(.leading)
                .layoutPriority(1)
                Spacer(minLength: 0)
                if let detail, !typeSize.isAccessibilitySize {
                    Text(detail).type(.footnote).foregroundStyle(Theme.muted).fixedSize().layoutPriority(2)
                }
                Icon("chevron-right", size: 16).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 50)
        }

        private var name: some View {
            Text(service.name).type(.calloutMedium).foregroundStyle(Theme.title)
        }
    }
}

private struct RowPressedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the row a view is part of is under a finger.
    fileprivate var rowPressed: Bool {
        get { self[RowPressedKey.self] }
        set { self[RowPressedKey.self] = newValue }
    }
}

/// A row that lights up under the finger and tells its content so.
private struct LitRow: ButtonStyle {
    let held: Bool

    func makeBody(configuration: Configuration) -> some View {
        let lit = configuration.isPressed || held
        configuration.label
            .environment(\.rowPressed, configuration.isPressed)
            .background(Theme.ink.opacity(lit ? 0.07 : 0))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: lit ? 0.05 : 0.35), value: lit)
    }
}

/// A capsule across the width: in the accent for the main choice, dim for another. While `busy`
/// it breathes in place of its title and takes no taps. One that cannot be used yet is dim.
struct CapsuleButton: View {
    let title: String
    var filled = true
    var busy = false
    let action: () -> Void

    @Environment(Player.self) private var player
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let lit = filled && (enabled || busy)
        Button(action: action) {
            Text(title)
                .type(.calloutSemi)
                .multilineTextAlignment(.center)
                .foregroundStyle(lit ? player.palette.ink : enabled || busy ? Theme.title : Theme.muted)
                .opacity(busy ? 0 : 1)
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 50)
                .ground(tint: lit ? player.palette.accent : nil, in: Capsule(), fill: Theme.ink.opacity(0.11))
                .overlay {
                    if busy { Waiting(color: filled ? player.palette.ink : Theme.ink) }
                }
        }
        .buttonStyle(GroundPress())
        .animation(.easeOut(duration: 0.2), value: lit)
        .allowsHitTesting(!busy)
        .accessibilityLabel(busy ? "\(title), \(Words.settingsTypefaceLoading)" : title)
    }
}
