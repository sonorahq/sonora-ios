import SwiftUI

/// What songs take on the phone, and how they are kept there.
struct StorageSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(SettingsModel.self) private var model
    @State private var asks = false

    private static let limits: [UInt32] = [1, 2, 4, 8, 16, 32, 64]

    var body: some View {
        let kept = app.downloads.settings
        let usage = app.downloads.usage
        StackPage(title: Words.settingsPageStorage, room: .list) {
            Section {
                space(usage?.downloads)
                SwitchRow(title: Words.wifiOnly, on: kept.wifiOnly) { on in
                    app.downloads.settings.wifiOnly = on
                }
                ActionRow(title: Words.settingsDownloadsRemove, destroys: true) { asks = true }
                    .accessibilityLabel("\(Words.settingsDownloadsRemove), \(Words.settingsGroupDownloads)")
                    .disabled((usage?.downloads ?? 0) == 0)
                    .confirmationDialog(Words.confirmRemoveDownloadsTitle, isPresented: $asks, titleVisibility: .visible) {
                        Button(Words.settingsDownloadsRemove, role: .destructive) { empty { await app.downloads.removeAll() } }
                    } message: {
                        Text(Words.removeAllDetail)
                    }
            } header: {
                ListHead(Words.settingsGroupDownloads)
            }
            Section {
                space(usage?.played)
                if model.preferences.keepsPlayed {
                    SwitchRow(title: Words.settingsKeepTracks, on: kept.keepsPlayed) { on in
                        app.downloads.settings.keepsPlayed = on
                    }
                    if kept.keepsPlayed { limit(kept.cacheGigabytes) }
                }
                ActionRow(title: Words.commonClear, destroys: true) { empty { await app.downloads.clearPlayed() } }
                    .accessibilityLabel("\(Words.commonClear), \(Words.settingsGroupCache)")
                    .disabled((usage?.played ?? 0) == 0)
            } header: {
                ListHead(Words.settingsGroupCache)
            }
        }
        .animation(.default, value: kept.keepsPlayed)
        .task(id: kept) { await app.downloads.count() }
    }

    /// Runs what makes room and counts again.
    private func empty(_ work: @escaping () async -> Void) {
        Task {
            await work()
            await app.downloads.count()
        }
    }

    /// How much room is taken, once it is counted.
    private func space(_ taken: UInt64?) -> some View {
        LabeledContent {
            Text(taken.map(DownloadUsage.words) ?? " ").monospacedDigit().foregroundStyle(Theme.muted)
        } label: {
            RowName(title: Words.settingsSpaceUsed)
        }
    }

    private func limit(_ gigabytes: UInt32) -> some View {
        Picker(selection: Binding(get: { gigabytes }, set: { app.downloads.settings.cacheGigabytes = $0 })) {
            ForEach(Self.limits, id: \.self) { Text(Words.unitGb(value: $0)).tag($0) }
        } label: {
            RowName(title: Words.settingsCacheSize)
        }
        .pickerStyle(.menu)
        .tint(Theme.muted)
    }
}

extension DownloadUsage {
    /// A number of bytes in words, as "340 MB".
    static func words(_ bytes: UInt64) -> String {
        bytes == 0
            ? Int64(0).formatted(.byteCount(style: .file, allowedUnits: .mb, spellsOutZero: false))
            : Int64(clamping: bytes).formatted(.byteCount(style: .file))
    }
}
