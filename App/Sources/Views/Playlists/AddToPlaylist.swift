import SwiftUI

/// Songs on their way into a playlist.
struct Addition {
    enum Source {
        case tracks([String])
        /// A whole album, whose songs are read when the sheet opens.
        case album(String)
    }

    let provider: String
    /// What is being added, in the listener's words.
    let name: String
    let source: Source
}

/// The playlists songs can go into. One that holds them all already is checked, and a tap takes them
/// out of it again.
struct AddToPlaylist: View {
    let addition: Addition

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var ids: [String]?
    /// Which of the songs a playlist holds, by the playlist's id.
    @State private var held: [String: Set<String>] = [:]
    /// How many playlists are being asked.
    @State private var asking = 0
    @State private var query = ""
    @State private var naming = false
    @State private var failed = false

    var body: some View {
        if naming {
            NamePlaylist(back: { naming = false }) { name in
                guard let ids = await songs() else {
                    app.toast = Words.toastPlaylistFailed
                    return false
                }
                return await app.library.create(name, with: ids) != nil
            }
        } else {
            SheetPage(title: Words.menuAddToPlaylist1, tall: true, close: { dismiss() }) { list }
                .task { await prepare() }
        }
    }

    private var shown: [Playlist] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lists = app.library.takingSongs
        return words.isEmpty ? lists : lists.filter { $0.name.localizedCaseInsensitiveContains(words) }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                SheetSearch(prompt: Words.menuSearchPlaylists, query: $query)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 10)
                Button { naming = true } label: { NewPlaylistLabel() }.buttonStyle(RowPressStyle())
                if app.library.playlists == nil, !failed {
                    Ghosts { GhostRows() }
                } else if failed {
                    Notice(icon: "wifi-off", title: Words.playlistsUnread, action: (Words.troubleRetry, { Task { await prepare() } }))
                        .padding(.top, 60)
                } else if shown.isEmpty {
                    Notice(icon: "list-music", title: query.isEmpty ? Words.libraryNoPlaylists : Words.libraryNoMatches).padding(.top, 60)
                }
                ForEach(shown, id: \.id) { row($0) }
            }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func row(_ playlist: Playlist) -> some View {
        let whole = isWhole(playlist)
        return Button {
            Haptic.tap()
            app.library.file(addition, playlist, taking: whole)
            dismiss()
        } label: {
            RowBody(
                title: playlist.name, detail: playlist.trackCount > 0 ? Words.countSongs(playlist.trackCount) : "",
                cover: playlist.cover, icon: "list-music"
            ) {
                if whole { Icon("check", size: 20).foregroundStyle(Theme.title) }
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(whole ? .isSelected : [])
        .task(id: ids) { await look(into: playlist) }
    }

    private func isWhole(_ playlist: Playlist) -> Bool {
        guard let ids, !ids.isEmpty, let held = held[playlist.id] else { return false }
        return held.isSuperset(of: ids)
    }

    private func prepare() async {
        failed = false
        if app.library.playlists == nil { await app.library.read().value }
        failed = app.library.playlists == nil
        _ = await songs()
    }

    private func songs() async -> [String]? {
        if ids == nil { ids = try? await app.library.songs(of: addition) }
        return ids
    }

    /// Finds out which of the songs a playlist holds, once. A few are asked at a time, because one
    /// that was asked cannot be called back and a tap would have to wait behind them all.
    private func look(into playlist: Playlist) async {
        guard let core = app.core, let ids, held[playlist.id] == nil else { return }
        while asking >= 4 {
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
        }
        asking += 1
        defer { asking -= 1 }
        guard let found = try? await core.playlistHolds(provider: addition.provider, id: playlist.id, trackIds: ids) else { return }
        held[playlist.id] = Set(found)
    }
}

/// The search field of a sheet.
private struct SheetSearch: View {
    let prompt: String
    @Binding var query: String

    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 10) {
            Icon("search", size: 17).foregroundStyle(Theme.muted)
            TextField(prompt, text: $query, prompt: Text(prompt).foregroundStyle(Theme.muted))
                .type(.callout)
                .foregroundStyle(Theme.title)
                .focused($typing)
                .autocorrectionDisabled()
                .submitLabel(.done)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Theme.ink.opacity(0.09), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { typing = true }
    }
}

private struct NewPlaylistLabel: View {
    @RowPitch private var pitch

    var body: some View {
        HStack(spacing: 12) {
            Icon("plus", size: 21)
                .foregroundStyle(Theme.body)
                .frame(width: Theme.art, height: Theme.art)
                .background(Theme.ink.opacity(0.09), in: .smooth(Radius.thumb))
            Text(Words.menuNewPlaylist).type(.calloutMedium).foregroundStyle(Theme.body)
            Spacer(minLength: 0)
        }
        .frame(height: pitch)
        .padding(.horizontal, Theme.gutter)
        .contentShape(Rectangle())
    }
}

/// The way to a new playlist at the top of the library's list, for an account that can make one.
struct NewPlaylistRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.library.abilities.playlists {
            Button { app.sheet = .create } label: { NewPlaylistLabel() }.buttonStyle(RowPressStyle())
        }
    }
}

/// Makes an empty playlist and opens it.
struct CreatePlaylist: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NamePlaylist { name in
            guard let made = await app.library.create(name, with: []) else { return false }
            app.shell.go(made.route)
            return true
        }
    }
}

/// Asks for the name of a new playlist. The sheet goes once `create` says the playlist is there.
private struct NamePlaylist: View {
    var back: (() -> Void)?
    let create: (String) async -> Bool

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    /// Why the playlist was not made.
    @State private var failure: String?
    @FocusState private var typing: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SheetPage(title: Words.playlistCreateTitle, close: { if let back { back() } else { dismiss() } }) {
            VStack(spacing: 14) {
                if let failure { FailureNote(text: failure) }
                NameField(name: $name).focused($typing).onSubmit(submit)
                CapsuleButton(title: Words.create, busy: busy, action: submit).disabled(trimmed.isEmpty || busy)
            }
        }
        .onAppear { typing = true }
    }

    private func submit() {
        guard !trimmed.isEmpty, !busy else { return }
        busy = true
        failure = nil
        Task {
            let done = await create(trimmed)
            busy = false
            if done { return dismiss() }
            failure = app.takeToast() ?? Words.toastPlaylistFailed
        }
    }
}

struct NameField: View {
    @Binding var name: String

    var body: some View {
        TextField(Words.playlistNamePlaceholder, text: $name, prompt: Text(Words.playlistNamePlaceholder).foregroundStyle(Theme.muted))
            .type(.body)
            .foregroundStyle(Theme.title)
            .submitLabel(.done)
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .background(Theme.ink.opacity(0.07), in: .smooth(Radius.card))
    }
}
