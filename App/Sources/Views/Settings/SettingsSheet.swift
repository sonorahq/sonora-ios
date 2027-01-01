import SwiftUI
import UIKit

/// A page of the account sheet or of the settings, which open inside it.
enum SheetRoute: Hashable {
    /// The services left to sign in to.
    case services
    /// The sign-in to a service, of a guest who has it already or to renew a kept account.
    case signIn(Service, guest: Bool, kept: KeptAccount?)
    case libraries(KeptAccount)
    case identities(KeptAccount)
    /// The listener's own account with Sonora.
    case ownAccount
    /// A page of a service on the web.
    case web(title: String, address: String)
    case settings
    case appearance
    case playback
    /// How the server of this kind streams on one network.
    case stream(kind: String, network: StreamNetwork)
    case equalizer
    case lyrics
    case lyricsSources
    case scrobbling
    case sessions
    case link(Scrobbler)
    case storage
    case about
    case notice(Notice)

    /// A licence that ships with the app.
    enum Notice: String, CaseIterable {
        case sonora, inter, lucide, marks, crates
    }

    /// Whether the sheet fills the screen for it, whatever is on it.
    var fills: Bool {
        switch self {
        case .services, .signIn, .libraries, .identities, .ownAccount: false
        default: true
        }
    }
}

/// The settings in a sheet of their own, for a page that leads to one of theirs.
struct SettingsSheet: View {
    @State private var model: SettingsModel
    @State private var path: [SheetRoute]

    /// Opens the settings, on a page inside them when `path` names one.
    init(core: Sonora, at path: [SheetRoute] = []) {
        _model = State(initialValue: SettingsModel(core: core))
        _path = State(initialValue: path)
    }

    var body: some View {
        SheetStack(path: $path, starts: .full) {
            SettingsHome(root: true)
        } page: { route in
            SheetRoom(route: route)
        }
        .environment(model)
        .modifier(SettingsFollower(model: model, path: $path))
    }
}

/// The page a route names.
struct SheetRoom: View {
    let route: SheetRoute

    var body: some View {
        switch route {
        case .services: ServicesPage()
        case .signIn(let service, let guest, let kept): SignInPage(service: service, guest: guest, kept: kept)
        case .libraries(let account): LibraryPicker(account: account)
        case .identities(let account): IdentityPicker(account: account)
        case .ownAccount: OwnAccountPage()
        case .web(let title, let address):
            StackPage(title: title, room: .bare) { WebPage(address: address) }
        case .settings: SettingsHome()
        case .appearance: AppearanceSettings()
        case .playback: PlaybackSettings()
        case .stream(let kind, let network): StreamSettings(kind: kind, network: network)
        case .equalizer: EqualizerSettings()
        case .lyrics: LyricsSettings()
        case .lyricsSources: LyricsSources()
        case .scrobbling: ScrobblingSettings()
        case .sessions: SessionSettings()
        case .link(let scrobbler): ScrobblerPage(scrobbler: scrobbler)
        case .storage: StorageSettings()
        case .about: AboutPage()
        case .notice(let notice): NoticePage(notice: notice)
        }
    }
}

private struct SettingsHome: View {
    var root = false

    @Environment(SettingsModel.self) private var model

    var body: some View {
        StackPage(title: Words.navSettings, root: root, room: .list) {
            Section {
                LinkRow(title: Words.settingsPageAppearance, icon: "palette", route: .appearance)
                if model.preferences.shapesPlayback {
                    LinkRow(title: Words.settingsPagePlayback, icon: "play", route: .playback)
                }
                if let sound = model.preferences.equalizer {
                    LinkRow(
                        title: Words.settingsEqualizer, icon: "sliders-horizontal", value: sound.on ? Words.on : Words.settingsSleepOff,
                        route: .equalizer)
                }
                LinkRow(title: Words.lyricsTitle, icon: "mic-vocal", route: .lyrics)
                LinkRow(title: Words.settingsPageScrobbling, icon: "send", route: .scrobbling)
                LinkRow(title: Words.playerSessions, icon: "users-round-collaboration", route: .sessions)
                LinkRow(title: Words.settingsPageStorage, icon: "download", route: .storage)
            }
            Section { LinkRow(title: Words.settingsPageAbout, icon: "info", route: .about) }
        }
    }
}

/// The name of a section in a settings list.
struct ListHead: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View { Text(title).type(.subheadSemi).foregroundStyle(Theme.muted) }
}

/// The name of a row in a settings list, with an icon before it and small print under it.
struct RowName: View {
    let title: String
    var icon: String?
    var detail: String?

    var body: some View {
        if let icon {
            Label { words } icon: { SonoraIcon(icon, size: 22).foregroundStyle(Theme.muted) }
        } else {
            words
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Theme.title)
            if let detail { Text(detail).font(.inter(13)).foregroundStyle(Theme.muted) }
        }
    }
}

/// The look of a row in a `Panel`: a name, an icon before it where it has one, and whatever
/// stands at its end.
struct SettingRow<End: View>: View {
    let title: String
    var icon: String?
    var detail: String?
    /// What is set, before the end of the row. Large text has it under the name.
    var value: String?
    @ViewBuilder var end: End

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let under = typeSize.isAccessibilitySize
        HStack(spacing: 14) {
            if let icon { Icon(icon, size: 22).foregroundStyle(Theme.muted) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).type(.callout).foregroundStyle(Theme.title)
                if under, let value { Text(value).type(.callout).foregroundStyle(Theme.muted) }
                if let detail { Text(detail).type(.footnote).foregroundStyle(Theme.muted) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if !under, let value { Text(value).type(.callout).foregroundStyle(Theme.muted) }
            end
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// A row of a settings list that opens another page of its sheet.
struct LinkRow: View {
    let title: String
    var icon: String?
    var value: String?
    let route: SheetRoute

    var body: some View {
        NavigationLink(value: route) {
            if let value {
                LabeledContent {
                    Text(value).foregroundStyle(Theme.muted)
                } label: {
                    RowName(title: title, icon: icon)
                }
            } else {
                RowName(title: title, icon: icon)
            }
        }
        .painted()
    }
}

/// The system's switch with a name. Its colour is the system's too, since the neutral accent is as white
/// as the knob.
struct SwitchRow: View {
    let title: String
    var icon: String?
    var detail: String?
    let on: Bool
    let set: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: set)) { RowName(title: title, icon: icon, detail: detail) }
            .tint(.green)
    }
}

/// A row of a settings list that does something, with a spinner while it is at it.
struct ActionRow: View {
    let title: String
    /// Whether it deletes something, which is red.
    var destroys = false
    var busy = false
    let action: () -> Void

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(role: destroys ? .destructive : nil, action: action) {
            HStack {
                Text(title).foregroundStyle(!enabled ? Theme.faint : destroys ? .red : Theme.title)
                Spacer(minLength: 8)
                if busy { ProgressView() }
            }
        }
        .painted()
        .allowsHitTesting(!busy)
        .accessibilityLabel(busy ? "\(title), \(Words.settingsTypefaceLoading)" : title)
    }
}

/// Why something did not go through, under the rows it was asked with.
struct FailureFoot: View {
    let text: String?

    var body: some View {
        if let text { Text(text).font(.inter(13)).foregroundStyle(.red) }
    }
}

/// A row of a list out of which one is chosen, with a tick on the chosen one.
struct ChoiceRow: View {
    let title: String
    var detail: String?
    let chosen: Bool
    let choose: () -> Void

    var body: some View {
        Button {
            Haptic.tick()
            choose()
        } label: {
            HStack {
                RowName(title: title, detail: detail)
                Spacer(minLength: 8)
                if chosen { Icon("check", size: 19).foregroundStyle(Theme.title) }
            }
        }
        .painted()
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
