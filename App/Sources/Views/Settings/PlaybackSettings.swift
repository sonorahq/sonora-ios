import SwiftUI

/// Loudness, what is left out while music plays, and how the service on show streams on Wi-Fi and on
/// mobile data. A switch it has no use for is not there.
struct PlaybackSettings: View {
    @Environment(SettingsModel.self) private var model

    /// A switch, how it stands and what turns it.
    private struct Turn: Identifiable {
        let id: String
        let on: Bool
        let set: (Sonora, Bool) -> Void

        init?(_ title: String, _ on: Bool?, _ set: @escaping (Sonora, Bool) -> Void) {
            guard let on else { return nil }
            (id, self.on, self.set) = (title, on, set)
        }
    }

    var body: some View {
        let set = model.preferences
        let turns = [
            Turn(Words.settingsNormalisation, set.normalisation) { $0.setNormalisation(on: $1) },
            Turn(Words.settingsGapless, set.gapless) { $0.setGapless(on: $1) },
            Turn("SponsorBlock", set.sponsorblock) { $0.setSponsorblock(on: $1) },
            Turn(Words.settingsSkipAiMusic, set.blockAi) { $0.setBlockAi(on: $1) },
        ].compactMap { $0 }
        StackPage(title: Words.settingsPagePlayback, room: .list) {
            if !turns.isEmpty {
                Section {
                    ForEach(turns) { turn in
                        SwitchRow(title: turn.id, on: turn.on) { on in model.change { turn.set($0, on) } }
                    }
                }
            }
            if let choice = set.stream {
                Section {
                    if !choice.converts, let only = choice.offers.first, choice.offers.count == 1 {
                        RowName(title: only.level.title, detail: only.encoding)
                            .accessibilityElement(children: .combine)
                    } else {
                        row(choice, .wifi)
                        row(choice, .mobile)
                    }
                } header: {
                    ListHead(Words.settingsStreamQuality)
                }
            }
            if let connect = set.spotifyConnect { SpotifyConnectRows(set: connect) }
        }
    }

    @ViewBuilder private func row(_ choice: StreamChoice, _ network: StreamNetwork) -> some View {
        if choice.converts {
            LinkRow(
                title: network.title, value: choice.ask(on: network).words,
                route: .stream(kind: choice.kind, network: network))
        } else {
            LevelRow(choice: choice, network: network)
        }
    }
}

/// Whether Spotify's own apps list the phone, and the name they give it.
private struct SpotifyConnectRows: View {
    let set: SpotifyConnectPreferences

    @Environment(SettingsModel.self) private var model
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        Section {
            SwitchRow(title: Words.settingsSpotifyConnect, detail: Words.spotifyConnectAbout, on: set.on) { on in
                model.change { $0.setSpotifyConnect(on: on) }
            }
            if set.on {
                TextField(
                    Words.settingsSpotifyConnectName, text: $name,
                    prompt: Text(Words.settingsSpotifyConnectName).foregroundStyle(Theme.muted)
                )
                .autocorrectionDisabled()
                .focused($typing)
                .submitLabel(.done)
            }
        } header: {
            ListHead(Words.settingsGroupSpotifyConnect)
        }
        .animation(.default, value: set.on)
        .onAppear { name = set.name }
        .onChange(of: typing) { _, typing in if !typing { save() } }
        .onDisappear(perform: save)
    }

    /// Keeps the name once the field is left.
    private func save() {
        guard name.trimmed != set.name else { return }
        model.change { $0.setSpotifyConnectName(name: name) }
    }
}

/// The level of a streaming service on one network, picked from a menu.
private struct LevelRow: View {
    let choice: StreamChoice
    let network: StreamNetwork

    @Environment(SettingsModel.self) private var model

    var body: some View {
        let level = choice.ask(on: network).level
        Picker(selection: Binding(get: { level }, set: set)) {
            ForEach(choice.offers, id: \.level) { offer in
                // A menu shows a second text as the small print of the first.
                Button {} label: {
                    Text(offer.level.title)
                    Text(offer.encoding)
                }
                .tag(offer.level)
            }
        } label: {
            RowName(title: network.title, detail: choice.offers.first { $0.level == level }?.encoding)
        } currentValueLabel: {
            Text(level.title)
        }
        .pickerStyle(.menu)
        .tint(Theme.muted)
    }

    private func set(_ level: StreamLevel) {
        model.change {
            $0.setStream(kind: choice.kind, network: network, ask: StreamAsk(level: level, format: nil, bitrate: nil))
        }
    }
}

/// What a server of the listener's own is asked to convert songs to on one network.
struct StreamSettings: View {
    let kind: String
    let network: StreamNetwork

    @Environment(SettingsModel.self) private var model

    private static let formats: [StreamFormat?] = [nil, .mp3, .opus, .aac]
    private static let bitrates: [UInt32?] = [nil, 320, 256, 192, 160, 128, 96, 64]

    var body: some View {
        StackPage(title: network.title, room: .list) {
            if let choice = model.preferences.stream, choice.kind == kind {
                let ask = choice.ask(on: network)
                Section {
                    Picker(
                        Words.settingsStreamFormat,
                        selection: Binding(
                            get: { ask.format },
                            set: { set(StreamAsk(level: ask.level, format: $0, bitrate: ask.bitrate)) })
                    ) {
                        ForEach(Self.formats, id: \.self) { Text($0.title).foregroundStyle(Theme.title).tag($0) }
                    }
                } header: {
                    ListHead(Words.settingsStreamFormat)
                }
                Section {
                    Picker(
                        Words.settingsStreamBitrate,
                        selection: Binding(
                            get: { ask.bitrate },
                            set: { set(StreamAsk(level: ask.level, format: ask.format, bitrate: $0)) })
                    ) {
                        ForEach(Self.bitrates, id: \.self) { bitrate in
                            RowName(
                                title: bitrate.map { Words.unitKbps(value: $0) } ?? Words.settingsStreamBitrateUnlimited,
                                detail: bitrate.map { Words.settingsStreamBitrateHourly(megabytes: $0 * 3600 / 8 / 1000) }
                                    ?? Words.settingsStreamBitrateUnlimitedDetail
                            )
                            .tag(bitrate)
                        }
                    }
                } header: {
                    ListHead(Words.settingsStreamBitrate)
                }
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    private func set(_ ask: StreamAsk) {
        model.change { $0.setStream(kind: kind, network: network, ask: ask) }
    }
}

extension StreamChoice {
    fileprivate func ask(on network: StreamNetwork) -> StreamAsk {
        switch network {
        case .wifi: wifi
        case .mobile: mobile
        }
    }
}

extension StreamAsk {
    /// What a server is asked for, on one line.
    fileprivate var words: String {
        guard let bitrate else { return format.title }
        return format == nil ? Words.upToKbps(value: bitrate) : Words.settingsStreamQualityLossy(codec: format.title, kbps: bitrate)
    }
}

extension StreamNetwork {
    fileprivate var title: String {
        switch self {
        case .wifi: Words.wifi
        case .mobile: Words.mobileData
        }
    }
}

extension StreamLevel {
    fileprivate var title: String {
        switch self {
        case .hiRes: Words.settingsStreamQualityHiRes
        case .lossless: Words.settingsStreamQualityLossless
        case .high: Words.settingsStreamQualityHigh
        case .normal: Words.settingsStreamQualityNormal
        case .low: Words.settingsStreamQualityLow
        }
    }
}

extension StreamFormat? {
    fileprivate var title: String {
        switch self {
        case nil: Words.settingsStreamFormatOriginal
        case .mp3: "MP3"
        case .opus: "Opus"
        case .aac: "AAC"
        }
    }
}
