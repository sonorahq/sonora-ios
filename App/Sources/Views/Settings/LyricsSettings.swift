import SwiftUI

/// How lyrics look in the player and where they are looked up. All of it is gone while they are off.
struct LyricsSettings: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        let lyrics = model.preferences.lyrics
        StackPage(title: Words.lyricsTitle, room: .list) {
            Section {
                SwitchRow(title: Words.settingsLyrics, on: lyrics.on) { on in model.change { $0.setLyrics(on: on) } }
            }
            if lyrics.on {
                Section {
                    display(lyrics)
                } header: {
                    ListHead(Words.settingsGroupDisplay)
                }
                Section {
                    LinkRow(
                        title: Words.settingsLyricsSources, value: Words.settingsLyricsProvidersSelected(lyrics.sources.count(where: \.on)),
                        route: .lyricsSources)
                } header: {
                    ListHead(Words.settingsGroupSources)
                }
            }
        }
        .animation(.default, value: lyrics.on)
        .animation(.default, value: lyrics.romanized)
    }

    @ViewBuilder private func display(_ lyrics: LyricsPreferences) -> some View {
        SwitchRow(title: Words.settingsKaraokeLyrics, on: lyrics.karaoke) { on in model.change { $0.setKaraoke(on: on) } }
        SwitchRow(title: Words.settingsBlurLyrics, on: lyrics.blur) { on in model.change { $0.setBlurLyrics(on: on) } }
        SwitchRow(title: Words.settingsScrollPlainLyrics, on: lyrics.scrollPlain) { on in
            model.change { $0.setScrollPlainLyrics(on: on) }
        }
        SwitchRow(title: Words.settingsRomanizedLyrics, on: lyrics.romanized) { on in
            model.change { $0.setRomanizedLyrics(on: on) }
        }
        if lyrics.romanized {
            SwitchRow(title: Words.settingsRomanizedFirst, on: lyrics.romanizedFirst) { on in
                model.change { $0.setRomanizedFirst(on: on) }
            }
            systems(lyrics.systems)
        }
        size(lyrics)
    }

    /// The writing systems that get a reading. The menu stays open, since several are picked.
    private func systems(_ systems: [RomanizedSystem]) -> some View {
        let picked = Words.systemsSelected(count: systems.count(where: \.on))
        return LabeledContent {
            Menu {
                ForEach(systems, id: \.system) { entry in
                    Toggle(
                        entry.system.title,
                        isOn: Binding(
                            get: { entry.on },
                            set: { on in model.change { $0.setRomanizedSystem(system: entry.system, on: on) } }))
                }
                .menuActionDismissBehavior(.disabled)
            } label: {
                HStack(spacing: 6) {
                    Text(picked)
                    Icon("chevrons-up-down", size: 15)
                }
                .foregroundStyle(Theme.muted)
            }
            .accessibilityLabel(Words.settingsRomanizationWritingSystems)
            .accessibilityValue(picked)
        } label: {
            RowName(title: Words.settingsRomanizationWritingSystems)
        }
    }

    private func size(_ lyrics: LyricsPreferences) -> some View {
        // A side without a step is grey.
        Stepper(
            onIncrement: lyrics.larger ? { model.change { $0.stepLyricsScale(larger: true) } } : nil,
            onDecrement: lyrics.smaller ? { model.change { $0.stepLyricsScale(larger: false) } } : nil
        ) {
            LabeledContent {
                Text("\(lyrics.scale)%").monospacedDigit().foregroundStyle(Theme.muted)
            } label: {
                RowName(title: Words.settingsFullscreenLyricsSize)
            }
        }
    }
}

extension WritingSystem {
    fileprivate var title: String {
        switch self {
        case .japanese: Words.languageJa
        case .chinese: Words.languageZh
        case .korean: Words.languageKo
        case .cyrillic: Words.settingsRomanizationCyrillic
        case .greek: Words.settingsRomanizationGreek
        case .arabic: Words.languageAr
        case .other: Words.settingsRomanizationOther
        }
    }
}

/// The places lyrics are looked up, in the order they are preferred. Those that are on
/// come first, with the system's handle to drag one to its place and its minus to turn one off. The others
/// have a switch.
struct LyricsSources: View {
    @Environment(SettingsModel.self) private var model

    /// A source goes by its name and by whether it is on. With the name alone the list would carry its row
    /// from one section to the other as it is, without the minus and the handle.
    private struct Line: Identifiable {
        let source: LyricsSource
        var id: String { "\(source.name) \(source.on)" }
    }

    var body: some View {
        let sources = model.preferences.lyrics.sources
        let count = sources.count(where: \.on)
        StackPage(title: Words.settingsLyricsSources, room: .list) {
            Section {
                SwitchRow(title: Words.settingsLyricsWordSyncedFirst, on: model.preferences.lyrics.wordedFirst) { on in
                    model.change { $0.setWordedLyricsFirst(on: on) }
                }
            }
            Section {
                ForEach(Array(sources.prefix(count).map(Line.init).enumerated()), id: \.element.id) { index, line in
                    ranked(line.source, at: index, of: count)
                }
                .onMove { from, gap in
                    if let index = from.first { move(sources[index].name, to: gap) }
                }
                .onDelete { gone in
                    for source in gone.map({ sources[$0] }) { turn(source, false) }
                }
            } header: {
                ListHead(Words.settingsGroupLyricsOrder)
            }
            if count < sources.count {
                Section {
                    ForEach(sources.dropFirst(count).map(Line.init)) { line in
                        SwitchRow(title: line.source.title, on: false) { turn(line.source, $0) }
                    }
                }
            }
        }
        // The minus and the handle of a row only show while the list is edited.
        .environment(\.editMode, .constant(.active))
    }

    private func ranked(_ source: LyricsSource, at index: Int, of count: Int) -> some View {
        HStack(spacing: 14) {
            Text("\(index + 1)")
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .frame(minWidth: 20, alignment: .leading)
            RowName(title: source.title)
        }
        .painted()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(source.title), \(Words.settingsGroupLyricsOrder) \(index + 1)")
        .accessibilityActions {
            if index > 0 { Button(Words.moveUp) { move(source.name, to: index - 1) } }
            if index < count - 1 { Button(Words.moveDown) { move(source.name, to: index + 2) } }
        }
    }

    private func turn(_ source: LyricsSource, _ on: Bool) {
        withAnimation { model.change { $0.setLyricsSource(name: source.name, on: on) } }
    }

    /// Without an animation, since the list brings a dropped row to its place by itself and stops halfway
    /// when another one starts.
    private func move(_ name: String, to gap: Int) {
        model.change { $0.moveLyricsSource(name: name, gap: UInt32(max(0, gap))) }
    }
}
