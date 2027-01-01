import SwiftUI

/// The scrobbling services, and whether the plays of the account on show go to them.
struct ScrobblingSettings: View {
    @Environment(SettingsModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var leaving: Scrobbler?

    var body: some View {
        StackPage(title: Words.settingsPageScrobbling, room: .list) {
            Section {
                ForEach(model.scrobblers) { scrobbler in
                    if scrobbler.linked {
                        linked(scrobbler)
                    } else {
                        LinkRow(title: scrobbler.name, icon: scrobbler.id, value: Words.settingsScrobbleConnect, route: .link(scrobbler))
                    }
                }
            }
            if let on = model.preferences.scrobbles, let account = app.active {
                Section {
                    SwitchRow(title: Words.settingsScrobbleProvider(provider: account.service), on: on) { on in
                        model.change { $0.setScrobbles(slug: account.slug, on: on) }
                    }
                }
            }
        }
        .confirmationDialog(
            Words.disconnectQuestion(name: leaving?.name ?? ""),
            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
            titleVisibility: .visible, presenting: leaving
        ) { scrobbler in
            Button(Words.settingsScrobbleDisconnect, role: .destructive) {
                model.changeScrobblers { $0.unlinkScrobbler(id: scrobbler.id) }
            }
        }
    }

    /// The button to disconnect stands before the switch and keeps its own taps.
    private func linked(_ scrobbler: Scrobbler) -> some View {
        Toggle(
            isOn: Binding(
                get: { scrobbler.on },
                set: { on in model.changeScrobblers { $0.setScrobbler(id: scrobbler.id, on: on) } })
        ) {
            HStack(spacing: 8) {
                RowName(title: scrobbler.name, icon: scrobbler.id, detail: state(scrobbler))
                    // A long account name is cut short. A refused key is told in full.
                    .lineLimit(scrobbler.refused || typeSize.isAccessibilitySize ? 3 : 1)
                Spacer(minLength: 0)
                Button {
                    leaving = scrobbler
                } label: {
                    Icon("log-out", size: 20).foregroundStyle(Theme.muted).frame(width: 44, height: 36)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(Words.settingsScrobbleDisconnect), \(scrobbler.name)")
            }
        }
        .tint(.green)
    }

    private func state(_ scrobbler: Scrobbler) -> String {
        if scrobbler.refused { return Words.settingsScrobbleKeyRefused }
        return scrobbler.account.map { Words.settingsScrobbleAs(name: $0) } ?? Words.settingsScrobbleOn
    }
}

extension Scrobbler: Identifiable {}

/// Links one scrobbling service: the fields it needs, then the page it is approved on.
struct ScrobblerPage: View {
    let scrobbler: Scrobbler

    @Environment(SettingsModel.self) private var model
    @Environment(\.page) private var place
    /// Whether the listener links the second way, with an API key of their own.
    @State private var other = false
    @State private var first = ""
    @State private var second = ""
    /// The page to approve on, while the core waits for the answer.
    @State private var page: String?
    @State private var busy = false
    @State private var failure: String?
    @FocusState private var focus: Int?

    var body: some View {
        StackPage(title: page == nil ? Words.settingsScrobbleTitle(service: scrobbler.name) : scrobbler.name, room: page == nil ? .list : .bare) {
            if let page { WebPage(address: page) } else { form }
        }
        .interactiveDismissDisabled(page != nil)
        .animation(.default, value: failure)
        .animation(.default, value: other)
        .onAppear { if fields != nil { focus = 0 } }
        .onChange(of: other) { focus = 0 }
        .onDisappear { if busy { model.core.cancelLink() } }
    }

    @ViewBuilder private var form: some View {
        Section {
            if let fields {
                Group {
                    entry(fields.0, text: $first, at: 0)
                    entry(fields.1, text: $second, at: 1)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            ActionRow(title: Words.settingsScrobbleConnect, busy: busy, action: connect).disabled(!filled)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                FailureFoot(text: failure)
                if scrobbler.id == "lastfm", way == .keys {
                    Text(Words.lastfmPro)
                }
            }
        }
        Section {
            if scrobbler.alternative == .keys, !other {
                ActionRow(title: Words.settingsScrobbleOwnKey) {
                    failure = nil
                    other = true
                }
            }
            if let address = scrobbler.signup, let title = signupTitle {
                LinkRow(title: title, route: .web(title: scrobbler.name, address: address))
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private func entry(_ field: Entry, text: Binding<String>, at index: Int) -> some View {
        let hint = Text(field.hint).foregroundStyle(Theme.muted)
        Group {
            if field.secret {
                SecureField(field.hint, text: text, prompt: hint)
            } else {
                TextField(field.hint, text: text, prompt: hint).keyboardType(field.address ? .URL : .default)
            }
        }
        .focused($focus, equals: index)
        .submitLabel(index == 0 ? .next : .go)
        .onSubmit { if index == 0 { focus = 1 } else if filled { connect() } }
    }

    private struct Entry {
        let hint: String
        var secret = false
        var address = false
        var optional = false
    }

    /// What the form on show asks for.
    private var way: LinkForm { other ? scrobbler.alternative ?? scrobbler.form : scrobbler.form }

    private var fields: (Entry, Entry)? {
        switch way {
        case .approval: nil
        case .keys: (Entry(hint: Words.commonApiKey), Entry(hint: Words.settingsScrobbleSecret, secret: true))
        case .token:
            (
                Entry(hint: Words.settingsScrobbleToken, secret: true),
                Entry(hint: Words.settingsScrobbleServerOptional, address: true, optional: true)
            )
        case .server: (Entry(hint: Words.commonServerAddress, address: true), Entry(hint: Words.commonApiKey, secret: true))
        case .password: (Entry(hint: Words.settingsScrobbleHandle), Entry(hint: Words.settingsScrobbleAppPassword, secret: true))
        }
    }

    private var signupTitle: String? {
        switch way {
        case .keys, .server: Words.settingsScrobbleRequest
        case .token: Words.settingsScrobbleTokenRequest
        case .password: Words.settingsScrobblePasswordRequest
        case .approval: nil
        }
    }

    private var filled: Bool {
        guard let fields else { return true }
        return !first.trimmed.isEmpty && (fields.1.optional || !second.trimmed.isEmpty)
    }

    private func connect() {
        guard !busy else { return }
        focus = nil
        busy = true
        failure = nil
        let relay = LinkRelay { address in if busy { page = address } }
        Task {
            let outcome = try? await model.core.linkScrobbler(
                id: scrobbler.id, form: way, first: first.trimmed, second: second.trimmed, page: relay)
            busy = false
            page = nil
            model.changeScrobblers { _ in }
            switch outcome {
            case .linked:
                Haptic.tap()
                place.leave()
            case .keyRefused: failure = Words.settingsScrobbleKeyRefused
            case .offline: failure = Words.loginProblemNetwork
            case .cancelled: break
            case .failed, nil: failure = Words.settingsScrobbleFailed
            }
        }
    }
}
