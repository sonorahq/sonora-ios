import SwiftUI

/// Says where the music plays with Sonora Remote: on this phone or on another device of the listener's Sonora account,
/// which the player shows and controls once it is chosen. The volume of that device stands under them, since the
/// phone's own buttons cannot reach it, and then the way to a session.
struct OwnDevicesSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rows = app.own.devices
        let away = app.player.away
        SheetPage(title: Words.devices, close: { dismiss() }) {
            VStack(spacing: 16) {
                Panel {
                    if rows.isEmpty { alone }
                    ForEach(rows, id: \.id) { row in
                        if row.id != rows.first?.id { PanelLine(lead: 52) }
                        line(row)
                    }
                }
                if let volume = away?.volume { Panel { VolumeRow(volume: volume) }.transition(.opacity) }
                Panel {
                    Button {
                        app.sheet = .session
                    } label: {
                        SettingRow(title: Words.playerSessions, icon: "users-round-collaboration") {
                            Icon("chevron-right", size: 16).foregroundStyle(Theme.faint)
                        }
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .animation(.smooth(duration: 0.3), value: away?.volume == nil)
        }
    }

    /// This phone, while no other device is connected.
    private var alone: some View {
        SettingRow(title: Words.thisPhone, icon: "smartphone", detail: spotify) { tick }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isSelected)
    }

    private func line(_ row: DeviceRow) -> some View {
        let chosen = row.current && !row.pending
        return Button {
            if !row.current, !row.pending { app.play(on: row.id) }
        } label: {
            SettingRow(title: row.id == nil ? Words.thisPhone : row.name, icon: row.kind.icon, detail: detail(row)) {
                if row.pending { ProgressView() } else if chosen { tick }
            }
        }
        .buttonStyle(RowPressStyle())
        .disabled(!row.reachable)
        .opacity(row.reachable ? 1 : 0.4)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var tick: some View { Icon("check", size: 19).foregroundStyle(Theme.title) }

    private func detail(_ row: DeviceRow) -> String? {
        if row.pending { return Words.devicesConnecting }
        return row.note?.words ?? (row.id == nil ? spotify : nil)
    }

    /// The device of Spotify's own that this phone has play.
    private var spotify: String? { app.player.away == nil ? app.player.playback.device?.name : nil }
}

/// How loud the chosen device plays. It goes there in steps, since every one of them is a message to that device.
private struct VolumeRow: View {
    let volume: UInt8

    @Environment(Player.self) private var player
    /// Where a finger holds the slider.
    @State private var held: Double?

    private static let step = 5.0

    var body: some View {
        let shown = held ?? Double(volume)
        HStack(spacing: 14) {
            Icon("volume-2", size: 22).foregroundStyle(Theme.muted)
            Slider(value: Binding(get: { shown }, set: slide), in: 0...100) {
                Text(Words.equalizerStatusVolume)
            } onEditingChanged: { on in
                held = on ? Double(volume) : nil
            }
            .tint(player.palette.accent)
            .accessibilityValue("\(Int(shown.rounded()))%")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
    }

    private func slide(_ value: Double) {
        if held != nil { held = value }
        let next = UInt8((value / Self.step).rounded() * Self.step)
        if next != volume { player.setAwayVolume(next) }
    }
}

extension PlaybackDeviceKind {
    var icon: String {
        switch self {
        case .computer: "monitor"
        case .phone: "smartphone"
        case .tablet: "tablet"
        case .speaker, .other: "speaker"
        case .tv: "tv"
        }
    }
}

extension DeviceNote {
    /// What stands under the name of the device.
    fileprivate var words: String {
        switch self {
        case .playing: Words.devicesPlaying
        case .signedOut(let service): Words.devicesSignedOut(provider: service)
        case .otherAccount(let service): Words.devicesOtherAccount(provider: service)
        case .fixed: Words.devicesFixed
        }
    }
}

extension AppModel {
    /// Has the music play on the device `id` of the listener's Sonora account, or on this phone without one.
    func play(on id: Int64?) {
        Haptic.tap()
        player.choose(id)
        own.look()
    }
}
