import SwiftUI

/// Hands the devices the core finds, on its own thread, to the sheet.
private final class DeviceRelay: DeviceWatcher, @unchecked Sendable {
    private let found: @MainActor ([PlaybackDevice]) -> Void

    init(found: @escaping @MainActor ([PlaybackDevice]) -> Void) { self.found = found }

    func devices(devices: [PlaybackDevice]) {
        Task { @MainActor in found(devices) }
    }
}

/// Where an account plays that its service denies playback in Sonora: the service's own app on this
/// phone, or another device of the account. These are the service's devices and not those of the
/// listener's Sonora account, so the sheet is named after the service.
struct DeviceSheet: View {
    let provider: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var devices: [PlaybackDevice] = []
    @State private var opening = false
    @State private var failed = false

    private static let spotify = URL(string: "spotify:")!
    /// The answer of Sonora's FAQ to why Spotify plays nothing for some accounts.
    static let reason = URL(string: "https://sonorahq.org/faq#spotify-playback-keys")!

    private var chosen: PlaybackDevice? { app.player.playback.device }
    private var service: String { app.accounts.first { $0.slug == provider }?.service ?? "Spotify" }

    private var hasApp: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["SONORA_REHEARSE_DENIAL"] != nil { return true }
        #endif
        return UIApplication.shared.canOpenURL(Self.spotify)
    }

    var body: some View {
        SheetPage(title: service, close: { dismiss() }) {
            VStack(spacing: 16) {
                if chosen == nil {
                    Text(Words.deviceReason(name: service))
                        .type(.subhead)
                        .foregroundStyle(Theme.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !devices.isEmpty {
                    Panel {
                        ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                            if index > 0 { PanelLine(lead: 52) }
                            row(device)
                        }
                    }
                }
                if failed {
                    Text(Words.deviceFailed).type(.footnote).foregroundStyle(Theme.muted)
                }
                if hasApp {
                    CapsuleButton(title: Words.deviceSpotify, filled: chosen == nil, busy: opening, action: open)
                }
                if chosen == nil {
                    CapsuleButton(title: Words.toastWhy, filled: false) { UIApplication.shared.open(Self.reason) }
                }
            }
        }
        .onAppear {
            let known = app.core?.followDevices(provider: provider, watcher: DeviceRelay { devices = $0 })
            if known != true { dismiss() }
        }
        .onDisappear { app.core?.leaveDevices(provider: provider) }
    }

    private func row(_ device: PlaybackDevice) -> some View {
        let plays = device.id == chosen?.id
        return Button {
            if !plays || !app.player.wantsPlay { app.core?.playOn(provider: provider, device: device) }
            dismiss()
        } label: {
            SettingRow(title: device.name, icon: device.kind.icon) {
                if plays { Icon("check", size: 19).foregroundStyle(Theme.title) }
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(plays ? .isSelected : [])
    }

    /// The core has to wait for the Spotify app before that opens, since Sonora may sleep behind it.
    private func open() {
        guard let core = app.core else { return }
        opening = true
        failed = false
        Task {
            async let found = core.playOnThisPhone(provider: provider)
            await UIApplication.shared.open(Self.spotify)
            let plays = (try? await found) ?? false
            opening = false
            failed = !plays
            if plays { dismiss() }
        }
    }
}
