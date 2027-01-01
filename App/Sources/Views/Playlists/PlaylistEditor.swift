import PhotosUI
import _PhotosUI_SwiftUI
import SwiftUI

/// Changes a playlist: its cover, its name, who can find it, and its songs, which a handle moves and
/// a minus takes out. Nothing is written before Save. Whatever the provider does not allow is not
/// there.
struct PlaylistEditor: View {
    let playlist: Playlist

    /// A song with a mark of its own, since a playlist may hold one twice.
    fileprivate struct Line: Identifiable, Equatable {
        let id: Int
        let track: Track
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var open: Bool
    @State private var cover = CoverChange.keep
    @State private var picture: UIImage?
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var songs: Load<[Line]> = .loading
    /// The songs as the provider listed them.
    @State private var before: [Track] = []
    @State private var saving = false
    /// Why the last try to save did not go through.
    @State private var failure: String?
    @State private var deleting: Playlist?
    @State private var discarding = false
    @State private var position = ScrollPosition()

    init(playlist: Playlist) {
        self.playlist = playlist
        _name = State(initialValue: playlist.name)
        _open = State(initialValue: playlist.public)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What differs from the playlist as it was opened.
    private var edit: PlaylistEdit {
        var edit = PlaylistEdit()
        if trimmed != playlist.name, !trimmed.isEmpty { edit.name = trimmed }
        edit.cover = cover
        if open != playlist.public { edit.open = open }
        if let now = songs.value?.map(\.track), now.map(\.id) != before.map(\.id) { edit.songs = (before, now) }
        return edit
    }

    private var changed: Bool {
        let edit = edit
        return edit.name != nil || edit.cover != .keep || edit.open != nil || edit.songs != nil
    }

    var body: some View {
        SheetPage(
            title: Words.playlistEditTitle, tall: true, side: (saving ? Words.smartRulesSaving : Words.commonSave, save),
            close: { if changed { discarding = true } else { dismiss() } }
        ) {
            ScrollView {
                VStack(spacing: 0) {
                    if let failure {
                        FailureNote(text: failure).padding(.horizontal, Theme.gutter).padding(.bottom, 14)
                    }
                    if playlist.rights.edit { head }
                    if playlist.rights.songs { lines }
                    if playlist.rights.edit {
                        Button { deleting = playlist } label: {
                            Text(Words.playlistDeleteTitle)
                                .type(.calloutMedium)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 50)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale: 0.98))
                        .padding(.top, 14)
                    }
                }
                .padding(.bottom, 40)
            }
            .scrollPosition($position)
            .scrollDismissesKeyboard(.immediately)
        }
        .disabled(saving)
        .interactiveDismissDisabled(changed || saving)
        .task { await read() }
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .task(id: picked) { await take(picked) }
        .modifier(DeletePlaylist(playlist: $deleting) { dismiss() })
        .alert(Words.discardQuestion, isPresented: $discarding) {
            Button(Words.commonCancel, role: .cancel) {}
            Button(Words.discard, role: .destructive) { dismiss() }
        }
    }

    @ViewBuilder private var head: some View {
        if playlist.rights.cover {
            Menu {
                Button { picking = true } label: { Label(Words.playlistCoverChoose, icon: "image") }
                if cover != .keep || playlist.rights.coverOff, cover != .remove {
                    Button(role: .destructive) {
                        picture = nil
                        cover = playlist.rights.coverOff ? .remove : .keep
                    } label: {
                        Label(Words.playlistCoverRemove, icon: "trash-2")
                    }
                    .tint(.red)
                }
            } label: {
                art.overlay(alignment: .bottomTrailing) {
                    Icon("pencil", size: 17)
                        .foregroundStyle(Theme.title)
                        .frame(width: 36, height: 36)
                        .ground(in: Circle(), fill: Theme.slab)
                        .padding(8)
                }
            }
            .accessibilityLabel(Words.columnCover)
        } else {
            art
        }
        VStack(spacing: 12) {
            NameField(name: $name)
            if playlist.rights.visibility {
                Panel {
                    SwitchRow(title: Words.publicPlaylist, on: open) { open = $0 }
                        .type(.callout)
                        .foregroundStyle(Theme.title)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var art: some View {
        ZStack {
            if let picture {
                Color.clear
                    .overlay { Image(uiImage: picture).resizable().scaledToFill() }
                    .clipShape(.smooth(Radius.card))
                    .outlined(radius: Radius.card)
            } else {
                Cover(address: cover == .remove ? nil : playlist.cover, radius: Radius.card, icon: "list-music")
            }
        }
        .frame(width: 168, height: 168)
        .padding(.top, 4)
    }

    @ViewBuilder private var lines: some View {
        switch songs {
        case .loading: Ghosts { GhostRows(count: 6) }
        case .failed(let reason):
            Notice(icon: "wifi-off", title: reason ?? Words.songsUnread, action: (Words.troubleRetry, { Task { await read() } }))
                .padding(.vertical, 50)
        case .loaded(let all):
            SongLines(lines: all, movable: playlist.rights.order && before.allSatisfy { !$0.id.isEmpty }) { next in
                songs = .loaded(next)
            }
        }
    }

    private func read() async {
        guard playlist.rights.songs, let core = app.core else { return }
        if case .loaded = songs { return }
        songs = .loading
        do {
            before = try await core.playlistTracks(provider: playlist.provider, id: playlist.id)
            songs = .loaded(before.enumerated().map { Line(id: $0.offset, track: $0.element) })
        } catch {
            songs = .failed(error.reason)
        }
    }

    /// Takes a picked photo upright and small enough for any provider, which the camera's own files
    /// are not.
    private func take(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            return app.toast = PlaylistError.NotAPicture.words
        }
        let scale = min(1, 2048 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = upright.jpegData(compressionQuality: 0.92) else { return }
        picture = upright
        cover = .replace(image: jpeg)
    }

    private func save() {
        guard !saving else { return }
        guard changed else { return dismiss() }
        saving = true
        failure = nil
        Task {
            let done = await app.library.save(playlist, edit)
            saving = false
            if done { return dismiss() }
            failure = app.takeToast()
            withAnimation(.smooth(duration: 0.3)) { position.scrollTo(edge: .top) }
        }
    }
}

/// The songs of the editor. A handle lifts one once a finger rested on it, and the others step aside.
private struct SongLines: View {
    let lines: [PlaylistEditor.Line]
    let movable: Bool
    let change: ([PlaylistEditor.Line]) -> Void

    @RowPitch private var pitch

    private static let grip = (Theme.gutter + 4) * 2

    var body: some View {
        CarryRows(
            items: lines, pitch: pitch, movable: movable ? lines.count : 0, grip: Self.grip,
            move: { move(from: $0, to: $1) }, row: row)
    }

    private func row(_ line: PlaylistEditor.Line, at index: Int, _ stance: RowStance) -> some View {
        HStack(spacing: 0) {
            Button {
                Haptic.tap()
                // Every copy of a song goes with it.
                withAnimation(Hang.shuffle) { change(lines.filter { $0.track.id != line.track.id }) }
            } label: {
                Icon("minus", size: 15, weight: 2.4)
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(.red, in: Circle())
                    .frame(width: 44, height: pitch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.85))
            .padding(.leading, Theme.gutter - 11)
            .accessibilityLabel(Words.panelsRemove(name: line.track.name))
            RowBody(
                title: line.track.name, subtitle: line.track.subtitle, detail: line.track.artists, cover: line.track.cover,
                explicit: line.track.explicit, gutter: 0
            ) { EmptyView() }
            if movable {
                GripDots(bright: stance == .lifted)
                    .frame(width: Self.grip, height: pitch)
                    .contentShape(Rectangle())
                    .accessibilityElement()
                    .accessibilityLabel(Words.moveNamed(name: line.track.name))
                    .accessibilityAdjustableAction { way in
                        let gap = way == .increment ? index - 1 : index + 2
                        if (0...lines.count).contains(gap) { move(from: index, to: gap) }
                    }
            } else {
                Color.clear.frame(width: Theme.gutter)
            }
        }
    }

    private func move(from: Int, to gap: Int) {
        var next = lines
        next.move(fromOffsets: IndexSet(integer: from), toOffset: gap)
        if next != lines { change(next) }
    }
}
