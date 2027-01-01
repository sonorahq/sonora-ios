import SwiftUI

/// Hands the core's sign-in prompts, which arrive on its own thread, to the sheet.
final class PromptRelay: SignInPrompts, @unchecked Sendable {
    private let deliver: @MainActor (SignInPrompt) -> Void

    init(_ deliver: @escaping @MainActor (SignInPrompt) -> Void) {
        self.deliver = deliver
    }

    func prompt(prompt: SignInPrompt) {
        Task { @MainActor in deliver(prompt) }
    }
}

/// One service's sign-in from its first choice to the account. The core runs the flow and asks
/// through prompts. This shows each prompt and sends the answers back. Going back or closing the
/// sheet in any way gives the sign-in up.
struct SignInPage: View {
    let service: Service
    /// Whether a guest of this service is signing in to an account, who is not offered guest mode
    /// again.
    var guest = false
    /// The kept sign-in this one renews or changes. Nil signs in to another account.
    var kept: KeptAccount?
    /// Whether it is the first page of its sheet.
    var root = false

    private enum Stage: Equatable {
        case choose
        case form
        case waiting
        case web(WebSignIn)
        case paste
        case page(String)
        /// A page the system's browser shows, which sends the listener back by itself.
        case browser(String)
        case code(String, String)
        case accounts(AccountKind, [AccountChoice])
        /// Another account came through. The first one gets the whole screen instead.
        case done(Arrival)

        /// Whether the stage is a web page, which takes the whole screen.
        var tall: Bool {
            switch self {
            case .web, .page: true
            default: false
            }
        }
    }

    /// The sign-in under way with the core. It outlives what the view knows, since the whole sheet
    /// can close while another page lies over this one.
    @MainActor
    private final class Talk {
        /// A new number tells answers of an earlier sign-in apart.
        var attempt = 0
        /// Gives the sign-in up, while there is one.
        var cancel: (() -> Void)?

        func end() {
            attempt += 1
            cancel?()
            cancel = nil
        }
    }

    private enum Field { case server, username, password, name }

    @Environment(AppModel.self) private var app
    @Environment(\.page) private var page
    @Environment(\.closeSheet) private var close
    @Environment(\.openPage) private var open
    @Environment(\.sheetStand) private var stand
    @State private var stage: Stage?
    /// The way in that is under way. It stays set while the sheet of a finished sign-in closes, so
    /// its button does not ask for another one.
    @State private var running: SignInMethod?
    @State private var failure: String?
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var name = ""
    @State private var secret = ""
    /// Whether the answer under way was pasted by hand.
    @State private var pasted = false
    @State private var showsPage = false
    @State private var talk = Talk()
    @FocusState private var focus: Field?
    @FocusState private var pasting: Bool

    var body: some View {
        let stage = stage ?? opening
        StackPage(
            title: title(stage), root: root, room: stage.tall ? .bare : .fitting, side: side(stage)
        ) {
            content(stage)
        }
        .interactiveDismissDisabled(stage.tall)
        .staysAwake(running != nil)
        .background(Browser(address: browsing))
        .animation(.default, value: stage)
        .animation(.default, value: failure)
        .onAppear(perform: begin)
        .onDisappear { if !page.isOpen() { giveUp() } }
        .onChange(of: stage) { page.uncover() }
        .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
    }

    /// The page the system's browser is open on. Closing it leaves the sign-in waiting.
    private var browsing: Binding<String?> {
        Binding {
            if showsPage, case .browser(let address) = stage { address } else { nil }
        } set: { address in
            showsPage = address != nil
        }
    }

    private func title(_ stage: Stage) -> String {
        guard case .accounts(let kind, _) = stage else {
            return kept?.connection == nil || stage != .form ? service.name : Words.settingsProviderEdit
        }
        return switch kind {
        case .session: Words.loginAccountTitle
        case .profile: Words.loginProfileTitle
        case .server: Words.loginServerPickTitle
        case .library: Words.loginLibraryTitle
        }
    }

    /// The way from a service's web page to pasting its cookies by hand.
    private func side(_ stage: Stage) -> (icon: String, label: String, run: () -> Void)? {
        guard case .web = stage else { return nil }
        return ("clipboard-paste", Words.commonPaste, { self.stage = .paste })
    }

    @ViewBuilder private func content(_ stage: Stage) -> some View {
        switch stage {
        case .choose: choices
        case .form: form
        case .waiting: WaitingRow()
        case .web(let web):
            WebPage(address: web.url, web: web) { header in answer(header) }
        case .paste: paste
        case .page(let address): WebPage(address: address)
        case .browser:
            WaitingRow()
            Section { ActionRow(title: Words.commonOpenNamed(name: service.name)) { showsPage = true } }
        case .code(let code, let address): self.code(code, address)
        case .accounts(_, let choices): accounts(choices)
        case .done(let arrival): Done(arrival: arrival).listRowBackground(Color.clear)
        }
    }

    private var choices: some View {
        Section {
            ForEach(ways, id: \.self) { way in
                ActionRow(
                    title: way == .anonymous ? Words.loginGuestUse : Words.loginSignIn(provider: service.name), busy: running == way
                ) {
                    if way == .credentials { self.stage = .form } else { start(way.request) }
                }
                .disabled(running != nil)
            }
        } footer: {
            FailureFoot(text: failure)
        }
    }

    @ViewBuilder private var form: some View {
        Section {
            Group {
                TextField(Words.commonServerAddress, text: $server, prompt: hint("https://music.example.com"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .accessibilityLabel(Words.commonServerAddress)
                    .focused($focus, equals: .server)
                    .submitLabel(.next)
                    .onSubmit { focus = .username }
                TextField(Words.loginUsernameHint, text: $username, prompt: hint(Words.loginUsernameHint))
                    .textContentType(.username)
                    .focused($focus, equals: .username)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                SecureField(Words.loginPasswordHint, text: $password, prompt: hint(Words.loginPasswordHint))
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.next)
                    .onSubmit { focus = .name }
                TextField(Words.columnName, text: $name, prompt: hint(Words.nameOptional))
                    .focused($focus, equals: .name)
                    .submitLabel(.go)
                    .onSubmit { if filled { connect() } else { focus = missing } }
            }
            .foregroundStyle(Theme.title)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        } footer: {
            if editing { Text(Words.loginPasswordKeep).font(.inter(13)) }
        }
        Section {
            ActionRow(title: editing ? Words.commonSave : Words.settingsProviderSignIn, busy: running != nil, action: connect).disabled(!filled)
            if service.quickConnect, !editing {
                ActionRow(title: Words.loginQuickConnect) {
                    focus = nil
                    start(.credentials(server: server.trimmed, username: "", password: "", name: called))
                }
                .disabled(server.trimmed.isEmpty || running != nil)
            }
        } footer: {
            FailureFoot(text: failure)
        }
    }

    @ViewBuilder private var paste: some View {
        Section {
            SecureField(Words.cookies, text: $secret, prompt: hint(ServiceLook.of(service.slug).pasting))
                .foregroundStyle(Theme.title)
                .focused($pasting)
                .submitLabel(.go)
                .onSubmit { if !secret.trimmed.isEmpty { answer(secret.trimmed) } }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onAppear { pasting = true }
        }
        Section { ActionRow(title: Words.loginCookieSubmit) { answer(secret.trimmed) }.disabled(secret.trimmed.isEmpty) }
    }

    @ViewBuilder private func code(_ code: String, _ address: String) -> some View {
        Section {
            CopyCode(code: code).frame(maxWidth: .infinity)
        } header: {
            ListHead(Words.loginDeviceCode(url: address))
        }
        Section { LinkRow(title: Words.commonOpenNamed(name: service.name), route: .web(title: service.name, address: address)) }
        WaitingRow()
    }

    private func accounts(_ choices: [AccountChoice]) -> some View {
        Section {
            ForEach(choices, id: \.id) { choice in
                Button {
                    answer(choice.id)
                } label: {
                    HStack(spacing: 12) {
                        Initials(name: choice.name)
                        RowName(title: choice.name, detail: choice.detail)
                    }
                }
                .painted()
            }
        }
    }

    private func hint(_ text: String) -> Text { Text(text).foregroundStyle(Theme.muted) }

    /// The ways in this service offers, guest mode last.
    private var ways: [SignInMethod] {
        service.methods.filter { $0 != .anonymous } + (guest ? [] : service.methods.filter { $0 == .anonymous })
    }

    /// Where the sheet starts, and where it returns after a failure: the form of a server, a
    /// choice between ways in, or straight into the only way there is.
    private var opening: Stage {
        if ways == [.credentials] { return .form }
        return ways.count == 1 && failure == nil ? .waiting : .choose
    }

    private var filled: Bool {
        !server.trimmed.isEmpty && !username.trimmed.isEmpty && (editing || service.quickConnect || !password.isEmpty)
    }

    /// The first field of the form that still needs something.
    private var missing: Field {
        if server.trimmed.isEmpty { return .server }
        return username.trimmed.isEmpty ? .username : .password
    }

    /// Whether the form changes a server the phone already knows.
    private var editing: Bool { kept?.connection != nil }

    /// The account the sign-in goes to.
    private var slug: String { kept?.slug ?? service.slug }

    /// What the listener calls the server.
    private var called: String? { name.trimmed.isEmpty ? nil : name.trimmed }

    private func begin() {
        guard stage == nil else { return }
        stage = opening
        stand?.whenClosed { [talk] in talk.end() }
        if let connection = kept?.connection {
            server = connection.server
            username = connection.username
            name = connection.name ?? ""
        }
        switch opening {
        case .form: if !editing { focus = .server }
        case .waiting: if let only = ways.first { start(only.request) }
        default: break
        }
    }

    private func connect() {
        focus = nil
        start(.credentials(server: server.trimmed, username: username.trimmed, password: password, name: called))
    }

    private func start(_ request: SignInRequest) {
        guard let core = app.core, running == nil else { return }
        let origin: Stage = if case .credentials = request { .form } else { .choose }
        talk.attempt += 1
        let mine = talk.attempt
        running = request.method
        talk.cancel = { [slug] in core.cancelSignIn(slug: slug) }
        failure = nil
        pasted = false
        let relay = PromptRelay { prompt in
            if running != nil, talk.attempt == mine { show(prompt) }
        }
        Task {
            defer { Browser.forget() }
            do {
                let account = try await core.signIn(slug: slug, request: request, prompts: relay)
                // An account that came through as the sheet closed is signed in all the same.
                let first = app.accounts.isEmpty
                app.signedIn(account)
                guard talk.attempt == mine else { return }
                talk.cancel = nil
                if !first, kept == nil {
                    running = nil
                    stage = .done(Arrival(account))
                    try? await Task.sleep(for: .seconds(1.9))
                    guard talk.attempt == mine else { return }
                    return close()
                }
                page.leave()
            } catch {
                guard talk.attempt == mine else { return }
                talk.cancel = nil
                running = nil
                showsPage = false
                failure = message(for: error, from: origin)
                stage = origin
            }
        }
    }

    /// What to say about a failed sign-in. A server's own form can name what was wrong, and what
    /// was pasted by hand can only be wrong itself where the core gives no other reason.
    private func message(for error: Error, from origin: Stage) -> String {
        if pasted, (error as? CoreError)?.reason == nil { return Words.signInCredentials }
        if origin == .form, case .SignIn(let problem, _)? = error as? CoreError {
            if problem == .network, app.downloads.reachable { return Words.signInServer }
            if problem == .network { return CoreError.unreachable }
        }
        return error.friendly
    }

    private func answer(_ input: String) {
        focus = nil
        pasting = false
        pasted = stage == .paste
        stage = .waiting
        secret = ""
        app.core?.answerSignIn(slug: slug, input: input)
    }

    private func show(_ prompt: SignInPrompt) {
        switch prompt {
        case .accounts(let kind, let choices): stage = .accounts(kind, choices)
        case .code(let code, let url): stage = .code(code, url)
        case .url(let url):
            stage = .browser(url)
            showsPage = true
        case .window(let url): stage = .page(url)
        case .secret: stage = service.web.map(Stage.web) ?? .paste
        }
    }

    private func giveUp() {
        talk.end()
        running = nil
    }
}

/// A sign-in in a sheet of its own.
struct SignInSheet: View {
    let service: Service
    var guest = false
    var kept: KeptAccount?

    @State private var path: [SheetRoute] = []

    var body: some View {
        SheetStack(path: $path) {
            SignInPage(service: service, guest: guest, kept: kept, root: true)
        } page: { route in
            SheetRoom(route: route)
        }
    }
}

extension SignInMethod {
    /// The request that starts this way in. A server's form fills in its own.
    fileprivate var request: SignInRequest {
        switch self {
        case .default: .default
        case .anonymous: .anonymous
        case .secret: .secret
        case .credentials: .credentials(server: "", username: "", password: "", name: nil)
        }
    }
}

extension SignInRequest {
    fileprivate var method: SignInMethod {
        switch self {
        case .default: .default
        case .anonymous: .anonymous
        case .secret: .secret
        case .credentials: .credentials
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Why something the listener asked for did not go through, over the form they asked with.
struct FailureNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Icon("circle-alert", size: 18).foregroundStyle(Theme.body).padding(.top, 1)
            Text(text).type(.subhead).foregroundStyle(Theme.body)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.ink.opacity(0.06), in: .smooth(Radius.card))
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }
}

/// The system's spinner on the ground of a list, while something is on its way.
struct WaitingRow: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, minHeight: 60)
            .listRowBackground(Color.clear)
            .accessibilityLabel(Words.settingsTypefaceLoading)
    }
}

/// A code in large letters, which a tap copies.
struct CopyCode: View {
    let code: String
    /// The code as it is shown, where that is not how it is copied.
    var shown: String?

    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = code
            Haptic.tap()
            copied = true
        } label: {
            HStack(spacing: 12) {
                Text(shown ?? code).type(.largeTitle).monospacedDigit().foregroundStyle(Theme.title)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Icon(copied ? "check" : "copy", size: 19).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityLabel(code.map(String.init).joined(separator: " "))
        .accessibilityHint(Words.devicesSessionCopy)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// Says in the sheet that another account came through, before the sheet closes.
private struct Done: View {
    let arrival: Arrival

    @State private var shown = false

    var body: some View {
        Success(arrival: arrival, large: false, shown: shown)
            .onAppear {
                shown = true
                AccessibilityNotification.Announcement(arrival.title).post()
            }
            .sensoryFeedback(.success, trigger: shown)
    }
}

/// The first letters of a name in a circle.
private struct Initials: View {
    let name: String

    var body: some View {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init)
        Text(letters.joined().uppercased())
            .type(.footnoteMedium)
            .foregroundStyle(Theme.body)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: 36, height: 36)
            .background(Theme.ink.opacity(0.11), in: Circle())
            .accessibilityHidden(true)
    }
}
