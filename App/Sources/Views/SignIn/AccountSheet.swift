import SwiftUI

/// The accounts signed in, which of them the pages show, the way to add, change or drop one, and
/// the way to the settings.
///
/// It is one stack of pages. The services to add and the settings open inside it, and it is as tall
/// as the page on top.
struct AccountSheet: View {
    @Environment(AppModel.self) private var app
    @State private var path: [SheetRoute] = []
    /// Nothing when the core did not start.
    @State private var settings: SettingsModel?

    var body: some View {
        SheetStack(path: $path) {
            AccountsPage()
        } page: { route in
            SheetRoom(route: route)
        }
        .environment(settings)
        .modifier(SettingsFollower(model: settings, path: $path))
        .onAppear { if settings == nil { settings = app.core.map(SettingsModel.init(core:)) } }
    }
}

/// The first page of the sheet, with the accounts.
private struct AccountsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.closeSheet) private var close
    @Environment(\.openPage) private var open
    /// The slug of the account whose sign-out waits for a yes.
    @State private var leaving: String?
    @State private var retrying = false

    var body: some View {
        StackPage(title: Words.settingsProviderAccounts, root: true, room: .fitting) {
            Section {
                ForEach(app.accounts, id: \.slug) { row($0) }
                ForEach(app.fallen, id: \.slug) { fallen($0) }
                if !app.fallen.isEmpty || app.accounts.contains(where: \.unreachable) {
                    ActionRow(title: Words.troubleRetry, busy: retrying) {
                        retrying = true
                        Task {
                            await app.restoreLapsed()
                            retrying = false
                        }
                    }
                }
                if !app.offered.isEmpty { LinkRow(title: ServicesPage.title, icon: "plus", route: .services) }
            }
            if app.core != nil {
                Section {
                    if let page = app.active?.page { profile(page) }
                    LinkRow(
                        title: Words.settingsAccount, icon: "rotate-ccw-clock",
                        value: app.own.account?.name ?? Words.settingsProviderSignIn, route: .ownAccount)
                    sessions
                    LinkRow(title: Words.navSettings, icon: "settings", route: .settings)
                }
            }
        }
    }

    /// The listener's own page on the service in use, which opens under the sheet.
    private func profile(_ page: AccountCard) -> some View {
        WayOut(title: Words.yourProfile, icon: "user-round") {
            close()
            app.shell.go(page.route)
        }
    }

    /// The sessions have a sheet of their own.
    private var sessions: some View {
        WayOut(
            title: Words.playerSessions, icon: "users-round-collaboration", state: app.listening.current == nil ? nil : Words.on
        ) { app.sheet = .session }
    }

    private func row(_ account: Account) -> some View {
        let shown = account.slug == app.active?.slug
        return Button {
            app.activeSlug = account.slug
            close()
        } label: {
            AccountFace(
                account: account, name: app.name(of: account),
                detail: account.unreachable ? "\(account.service) · \(Words.troubleOffline)" : account.service
            ) {
                if shown { Icon("check", size: 19).foregroundStyle(Theme.title) }
            }
        }
        .painted()
        .accessibilityAddTraits(shown ? .isSelected : [])
        .modifier(changes(to: account.slug, service: account.service))
    }

    /// A sign-in that did not come back, with the reason. A tap renews it.
    private func fallen(_ account: KeptAccount) -> some View {
        Button {
            renew(account)
        } label: {
            AccountFace(account: nil, name: account.label ?? account.service, detail: app.lapsed[account.slug] ?? "") {
                Icon("circle-alert", size: 19).foregroundStyle(Theme.muted)
            }
        }
        .painted()
        .modifier(changes(to: account.slug, service: account.service))
    }

    private func renew(_ account: KeptAccount) {
        if let service = app.services.first(where: { $0.kind == account.kind }) {
            open(.signIn(service, guest: false, kept: account))
        }
    }

    private func changes(to slug: String, service: String) -> AccountChanges {
        AccountChanges(
            actions: actions(on: slug), question: Words.signOutOf(name: plain(slug, or: service)),
            leaving: Binding(get: { leaving == slug }, set: { if !$0 { leaving = nil } }),
            signOut: { app.signOut(slug) })
    }

    /// What can be done with an account, signing out first.
    private func actions(on slug: String) -> [RowAction] {
        var actions = [RowAction(title: Words.settingsSignOut, icon: "log-out", destroys: true) { leaving = slug }]
        guard let account = app.kept.first(where: { $0.slug == slug }) else { return actions }
        if !account.identities.isEmpty {
            actions.append(RowAction(title: Words.switchAccount, icon: "user-round") { open(.identities(account)) })
        }
        if account.hasLibraries {
            actions.append(RowAction(title: Words.libraries, icon: "library-big") { open(.libraries(account)) })
        }
        if account.connection != nil {
            actions.append(RowAction(title: Words.settingsProviderEdit, icon: "pencil") { renew(account) })
        }
        return actions
    }
}

/// A row that leads out of the sheet, so it is no link of its stack and draws its arrow itself.
private struct WayOut: View {
    let title: String
    let icon: String
    var state: String?
    let go: () -> Void

    var body: some View {
        Button(action: go) {
            HStack(spacing: 8) {
                RowName(title: title, icon: icon)
                Spacer(minLength: 0)
                if let state { Text(state).foregroundStyle(Theme.muted) }
                Icon("chevron-right", size: 16).foregroundStyle(Theme.faint)
            }
        }
        .painted()
    }
}

extension AccountsPage {
    /// What tells an account from the others: its own name beside another one of its service, and
    /// the name of the service otherwise.
    private func plain(_ slug: String, or service: String) -> String {
        guard let account = app.kept.first(where: { $0.slug == slug }), let label = account.label else { return service }
        return app.kept.filter { $0.kind == account.kind }.count > 1 ? label : service
    }
}

/// What can be done with an account, behind a swipe and in the menu of a held row. Signing out asks first.
private struct AccountChanges: ViewModifier {
    let actions: [RowAction]
    let question: String
    @Binding var leaving: Bool
    let signOut: () -> Void

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing) {
                ForEach(actions) { action in
                    Button(action: action.run) { Label(action.title, icon: action.icon) }
                        .tint(action.destroys ? .red : .gray)
                }
            }
            .contextMenu { RowActionItems(actions: actions) }
            .confirmationDialog(question, isPresented: $leaving, titleVisibility: .visible) {
                Button(Words.settingsSignOut, role: .destructive, action: signOut)
            }
    }
}

/// An account in a list: its picture, its name and a line under it.
private struct AccountFace<End: View>: View {
    let account: Account?
    let name: String
    let detail: String
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: 12) {
            AccountBadge(account: account, size: 36).accessibilityHidden(true)
            RowName(title: name, detail: detail)
                .lineLimit(2)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            end
        }
    }
}
