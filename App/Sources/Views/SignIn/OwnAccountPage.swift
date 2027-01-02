import SwiftUI

/// The listener's Sonora account: the way in with a mailed code, then how its history stands.
struct OwnAccountPage: View {
    /// Whether the sheet holds nothing else and closes after the sign-in. The form of the code stays to the end then.
    var root = false

    @Environment(AppModel.self) private var app
    @State private var last: OwnAccount.Sent?

    var body: some View {
        let own = app.own
        let sent = own.sent ?? (own.account == nil ? nil : last)
        StackPage(title: Words.settingsAccount, root: root, room: .fitting) {
            if let account = own.account, !root {
                Standing(own: own, account: account)
            } else if let sent {
                CodeForm(own: own, sent: sent)
            } else {
                EmailForm(own: own)
            }
        }
        .onChange(of: own.sent, initial: true) { _, sent in if let sent { last = sent } }
        .animation(.default, value: own.account)
        .animation(.default, value: own.sent)
        .animation(.default, value: own.failure)
        .sensoryFeedback(.error, trigger: own.failure) { _, new in new != nil }
        .sensoryFeedback(.success, trigger: own.account == nil) { _, none in !none }
    }
}

/// The sign-in to the Sonora account in a sheet of its own, which whoever shows it closes.
struct OwnAccountSheet: View {
    @State private var path: [SheetRoute] = []

    var body: some View {
        SheetStack(path: $path) {
            OwnAccountPage(root: true)
        } page: { route in
            SheetRoom(route: route)
        }
    }
}

/// Who is signed in, and how the history here stands next to the account's.
private struct Standing: View {
    let own: OwnAccount
    let account: SonoraAccount

    @Environment(\.openURL) private var openURL
    @State private var leaving = false

    var body: some View {
        Section {
            RowName(title: account.name, icon: "user-round", detail: account.email)
                .accessibilityElement(children: .combine)
            RowName(title: Words.navHistory, icon: "rotate-ccw-clock", detail: account.sync.words)
                .accessibilityElement(children: .combine)
            if let page = URL(string: account.page), page.scheme != nil {
                webRow(to: page) { RowName(title: Words.settingsAccountProfile, icon: "info") }
            }
        }
        Section {
            SwitchRow(title: Words.sonoraRemote, icon: "monitor-speaker", on: account.remote, set: own.setRemote)
        } footer: {
            Text(Words.sonoraRemoteAbout).font(.inter(13)).foregroundStyle(Theme.muted)
        }
        Section {
            ActionRow(title: Words.settingsSignOut, destroys: true) { leaving = true }
                .confirmationDialog(Words.settingsAccountLeave, isPresented: $leaving, titleVisibility: .visible) {
                    Button(Words.settingsSignOut, role: .destructive, action: own.leave)
                } message: {
                    Text(Words.accountLeaveDetail)
                }
            if let page = account.deletion {
                webRow(to: page) { Text(Words.accountDelete).foregroundStyle(.red) }
            }
        }
    }

    /// A row that opens a page of the account's server in the browser.
    private func webRow(to page: URL, @ViewBuilder name: () -> some View) -> some View {
        let name = name()
        return Button { openURL(page) } label: {
            HStack(spacing: 8) {
                name
                Spacer(minLength: 0)
                Icon("square-arrow-out-up-right", size: 17).foregroundStyle(Theme.faint)
            }
        }
        .painted()
        .accessibilityAddTraits(.isLink)
    }
}

/// Takes the address the code is mailed to, and the server where it is not the official one.
private struct EmailForm: View {
    private enum Field { case email, server }

    let own: OwnAccount

    @State private var email = ""
    @State private var server = ""
    @FocusState private var focus: Field?

    var body: some View {
        Section {
            Group {
                TextField(Words.accountEmail, text: $email, prompt: hint(Words.accountEmail))
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .focused($focus, equals: .email)
                TextField(Words.accountServer, text: $server, prompt: hint(Words.accountServer))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .focused($focus, equals: .server)
            }
            .foregroundStyle(Theme.title)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(ask)
        } header: {
            Lead(text: Words.accountAbout)
        }
        Section {
            ActionRow(title: Words.accountSendCode, busy: own.busy, action: ask).disabled(email.trimmed.isEmpty)
        } footer: {
            FailureFoot(text: own.failure)
        }
    }

    private func ask() {
        guard !email.trimmed.isEmpty else { return }
        focus = nil
        own.ask(server: server.trimmed, email: email.trimmed)
    }
}

/// Takes the mailed code.
private struct CodeForm: View {
    let own: OwnAccount
    let sent: OwnAccount.Sent

    @State private var code = ""
    @FocusState private var typing: Bool

    var body: some View {
        Section {
            TextField(Words.accountCode, text: $code, prompt: hint(Words.accountCode))
                .foregroundStyle(Theme.title)
                // Codes are in Latin letters, which every keyboard shows for this type.
                .keyboardType(.emailAddress)
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($typing)
                .submitLabel(.go)
                .onSubmit(enter)
                .onAppear { typing = true }
        } header: {
            Lead(text: Words.accountCodeSent(email: sent.email))
        }
        Section {
            ActionRow(title: Words.settingsProviderSignIn, busy: own.busy, action: enter).disabled(code.trimmed.isEmpty)
            ActionRow(title: Words.accountOtherEmail, action: own.restart)
        } footer: {
            FailureFoot(text: own.failure)
        }
    }

    private func enter() {
        guard !code.trimmed.isEmpty else { return }
        typing = false
        own.enter(code.trimmed)
    }
}

/// What a form is about, over its fields.
private struct Lead: View {
    let text: String

    var body: some View { Text(text).font(.inter(13)).foregroundStyle(Theme.muted).textCase(nil) }
}

@MainActor private func hint(_ text: String) -> Text { Text(text).foregroundStyle(Theme.muted) }

extension SonoraAccount {
    /// Where the listener deletes the account, on the server that holds it. The profile's address is the server's
    /// with the name at its end.
    fileprivate var deletion: URL? {
        guard let profile = URL(string: page), profile.scheme != nil else { return nil }
        return profile.deletingLastPathComponent().appending(path: "settings/account")
    }
}

extension HistorySync {
    fileprivate var words: String {
        switch self {
        case .syncing: Words.settingsAccountSyncing
        case .synced: Words.settingsAccountSynced
        case .waiting: Words.settingsAccountWaiting
        }
    }
}
