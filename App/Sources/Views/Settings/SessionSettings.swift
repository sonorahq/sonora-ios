import SwiftUI

/// The server Sonora Sessions go through: the official one, or one of the listener's own, whose
/// address is kept once it answers.
struct SessionSettings: View {
    @Environment(SettingsModel.self) private var model
    @State private var address = ""
    @State private var busy = false
    @State private var failure: String?
    @FocusState private var typing: Bool

    var body: some View {
        let server = model.preferences.sessions
        StackPage(title: Words.playerSessions, room: .list) {
            Section {
                SwitchRow(title: Words.settingsSessionsOfficial, on: server.official) { on in
                    model.change { $0.setOfficialSessionServer(on: on) }
                    typing = !on
                }
            }
            if !server.official {
                Section {
                    TextField(
                        Words.commonServerAddress, text: $address,
                        prompt: Text("wss://sessions.example.com").foregroundStyle(Theme.muted)
                    )
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit(save)
                } footer: {
                    FailureFoot(text: failure)
                }
                Section { ActionRow(title: Words.commonSave, busy: busy, action: save).disabled(!changed) }
            }
        }
        .animation(.default, value: server.official)
        .animation(.default, value: failure)
        .onAppear { address = server.address }
        .onChange(of: address) { failure = nil }
    }

    private var changed: Bool { !address.trimmed.isEmpty && address.trimmed != model.preferences.sessions.address }

    private func save() {
        guard !busy, changed else { return }
        typing = false
        busy = true
        failure = nil
        Task {
            let answer = try? await model.core.saveSessionServer(address: address)
            busy = false
            failure = (answer ?? .silent).failure
            model.reload()
            if failure == nil { Haptic.tap() }
        }
    }
}
