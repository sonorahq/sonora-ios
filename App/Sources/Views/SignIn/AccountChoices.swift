import SwiftUI

/// The libraries of a server an account reads: all of them, or those that are ticked.
struct LibraryPicker: View {
    let account: KeptAccount

    @Environment(AppModel.self) private var app
    @Environment(\.page) private var page
    @State private var load = Load<ServerLibraries>.loading
    @State private var chosen: Set<Int64> = []
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        StackPage(title: Words.libraries, room: .fitting) {
            switch load {
            case .loading: WaitingRow()
            case .failed(let reason):
                Section {
                    ActionRow(title: Words.troubleRetry) { Task { await fetch() } }
                } footer: {
                    FailureFoot(text: reason ?? Words.troubleNotLoaded)
                }
            case .loaded(let libraries): list(libraries)
            }
        }
        .animation(.default, value: load.stage)
        .task { await fetch() }
    }

    @ViewBuilder private func list(_ libraries: ServerLibraries) -> some View {
        Section {
            ChoiceRow(title: Words.settingsSubsonicLibraryAll, chosen: chosen.isEmpty) { chosen = [] }
            ForEach(libraries.all, id: \.id) { library in
                ChoiceRow(
                    title: library.name ?? Words.settingsSubsonicLibraryUnnamed(id: library.id),
                    detail: library.missing ? Words.settingsSubsonicLibraryUnavailable : nil,
                    chosen: chosen.contains(library.id)
                ) {
                    if chosen.contains(library.id) {
                        chosen.remove(library.id)
                    } else {
                        chosen = libraries.several ? chosen.union([library.id]) : [library.id]
                    }
                }
            }
        }
        Section { ActionRow(title: Words.commonSave, busy: saving, action: save) } footer: { FailureFoot(text: failure) }
    }

    private func fetch() async {
        guard let core = app.core else { return }
        load = .loading
        do {
            let libraries = try await core.serverLibraries(slug: account.slug)
            chosen = Set(libraries.all.filter(\.chosen).map(\.id))
            load = .loaded(libraries)
        } catch {
            load = .failed(error.reason)
        }
    }

    private func save() {
        guard let core = app.core else { return }
        saving = true
        failure = nil
        Task {
            do {
                let changed = try await core.chooseLibraries(slug: account.slug, ids: chosen.sorted())
                if let changed { app.signedIn(changed) }
                page.leave()
            } catch {
                failure = error.friendly
            }
            saving = false
        }
    }
}

/// The accounts and channels one sign-in can act as.
struct IdentityPicker: View {
    let account: KeptAccount

    @Environment(AppModel.self) private var app
    @Environment(\.page) private var page
    @State private var switching: String?
    @State private var failure: String?

    var body: some View {
        StackPage(title: Words.loginAccountTitle, room: .fitting) {
            Section {
                ForEach(account.identities, id: \.id) { identity in
                    ChoiceRow(
                        title: identity.name, detail: identity.detail,
                        chosen: switching.map { $0 == identity.id } ?? identity.active
                    ) { choose(identity) }
                }
                .disabled(switching != nil)
            } footer: {
                FailureFoot(text: failure)
            }
            if switching != nil { WaitingRow() }
        }
    }

    private func choose(_ identity: Identity) {
        guard let core = app.core, !identity.active else { return }
        switching = identity.id
        failure = nil
        Task {
            do {
                let changed = try await core.chooseIdentity(slug: account.slug, id: identity.id)
                if let changed { app.signedIn(changed) }
                page.leave()
            } catch {
                failure = error.friendly
            }
            switching = nil
        }
    }
}
