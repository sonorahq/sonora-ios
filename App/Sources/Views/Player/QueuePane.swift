import SwiftUI

/// The queue as one list in time order. What played lies above, dimmed, and the list opens on what
/// comes next. A handle moves a song and a pull to the left takes it out.
struct QueuePane: View {
    @Environment(Player.self) private var player
    @Environment(Shell.self) private var shell
    @State private var board = QueueBoard()

    private var visible: Bool { shell.present && shell.mode == .queue }

    var body: some View {
        ScrollView {
            QueueList(board: board).background { DetentSight(detent: board.detent) }
        }
        .scrollTargetBehavior(DetentTarget(place: board.resting))
        .modifier(Reeled(board: board))
        // The scroll bar stays clear of the soft ends of the list.
        .contentMargins(.top, 24, for: .scrollIndicators)
        .contentMargins(.bottom, 48, for: .scrollIndicators)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in board.scrolled(to: y) }
        .onScrollPhaseChange { _, phase in board.scrolls(phase) }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { board.resized(to: $0) }
        .overlay(alignment: .top) { HeldSong(board: board) }
        .gesture(
            HoldPan(
                allows: { player.editsQueue && board.grips(at: $0) }, began: { board.lift(at: $0) }, moved: { board.carry(to: $0) },
                ended: { if let move = board.drop() { player.moveUpcoming(from: move.from, toGap: move.gap) } },
                cancelled: { board.cancel() })
        )
        .onAppear {
            board.start(with: player.queue)
            board.show(visible, player.queue)
        }
        .onChange(of: player.queue) { _, new in board.take(in: new) }
        .onChange(of: visible) { _, shown in board.show(shown, player.queue) }
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Scrolls the list to where the board wants it. It stands apart so that a list that rolls under a
/// held song evaluates nothing else.
private struct Reeled: ViewModifier {
    @Bindable var board: QueueBoard

    func body(content: Content) -> some View {
        content
            .scrollPosition($board.position)
            .scrollDisabled(board.held.map { $0.stage != .falling } ?? false)
    }
}

/// The lines of the queue. It is evaluated when the queue changes or a line comes into sight, and not
/// while a song is carried across those that are there.
private struct QueueList: View {
    let board: QueueBoard

    @Environment(Player.self) private var player

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            ForEach(board.lines[board.window], id: \.key) { line in
                switch line.kind {
                case .past(let song): past(song).offset(y: line.y)
                case .head(let reason, let first):
                    head(reason).modifier(Stepping(board: board, y: line.y, first: first)).zIndex(1)
                case .song(let index, let song):
                    row(song, at: index)
                        .modifier(Resting(board: board, y: line.y, uid: song.uid, index: index))
                }
            }
            TopFade(board: board).zIndex(2)
            AutoplayRow(gutter: QueueBoard.gutter)
                .padding(.bottom, QueueBoard.switchFoot)
                .frame(height: QueueBoard.switchRow, alignment: .bottom)
                .modifier(Stepping(board: board, y: board.plate.y, first: board.plate.first, pinned: true))
                .zIndex(3)
        }
        .frame(height: board.height, alignment: .top)
    }

    private func past(_ song: Queued) -> some View {
        Button { jump(to: song) } label: {
            RowBody(
                title: song.track.name, detail: song.track.artists, cover: song.track.cover,
                explicit: song.track.explicit, gutter: QueueBoard.gutter
            ) {}
        }
        .buttonStyle(RowPressStyle(gutter: QueueBoard.gutter))
        .opacity(0.5)
    }

    private func jump(to song: Queued) {
        board.picked()
        player.jump(to: song)
    }

    private func row(_ song: Queued, at index: Int) -> some View {
        QueueRow(
            song: song, index: index, last: index + 1 == board.queue.upcoming.count, edits: player.editsQueue,
            gutter: QueueBoard.gutter,
            play: { jump(to: song) }
        )
        .equatable()
        .modifier(Removal(board: board, song: song))
    }

    @ViewBuilder private func head(_ reason: QueuedAs) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                Text(reason == .asked ? Words.queueNextInQueue : Words.queueUpNext).type(.footnoteSemi).foregroundStyle(Theme.title)
                    .accessibilityAddTraits(.isHeader)
                if reason == .context, let source = board.queue.source, !source.name.isEmpty {
                    Text(Words.queueFromName(name: source.title)).type(.footnote).foregroundStyle(.white.opacity(0.7)).fadesOut(Words.queueFromName(name: source.title))
                }
            }
            Spacer()
            if player.editsQueue, reason == board.queue.upcoming.first?.reason {
                Button {
                    Haptic.tap()
                    player.clearUpcoming()
                } label: {
                    Text(Words.commonClear).type(.footnoteMedium).foregroundStyle(.white.opacity(0.76)).padding(.vertical, 6)
                        .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(PressStyle(scale: 0.95))
                .padding(.vertical, -6)
            }
        }
        .padding(.horizontal, QueueBoard.gutter)
        .padding(.bottom, 6)
        .frame(height: reason == .context ? QueueBoard.sourceHead : QueueBoard.plainHead, alignment: .bottom)
    }
}

/// Places a head, aside when the held song would change to its other side. Songs that pass under it fade
/// out in front of it and come back behind it. The board holds the one over the next song while the list
/// goes on to another, and a pinned one stops at the top of the pane.
private struct Stepping: ViewModifier {
    let board: QueueBoard
    let y: CGFloat
    let first: Int
    var pinned = false

    func body(content: Content) -> some View {
        let place = y + board.aside(over: first)
        let (stand, pinned) = (first == 0 ? board.stand : nil, pinned)
        let (pin, top, lead) = (QueueBoard.pin, QueueBoard.switchTop, pinned ? 10.0 : 18.0)
        content
            // Nothing may show through beside the mark of the switch while songs pass under it.
            .background { Clearing(lead: lead) }
            .background(alignment: .top) {
                if pinned || first == 0 { Lid(depth: lead + 2, held: stand != nil) }
            }
            .visualEffect { view, sight in
                let y = sight.frame(in: .scrollView).minY
                return view.offset(y: stand.map { $0.place(y - pin) - y } ?? (pinned ? max(0, top - y) : 0))
            }
            // The list moves it, and an animation of its own would trail behind.
            .transaction { $0.animation = nil }
            .offset(y: place)
            .animation(Hang.shuffle, value: place)
    }
}

/// Takes away what is drawn under it, with soft ends. It works on the pane as a whole, whose mask keeps
/// it from what lies behind that.
private struct Clearing: View {
    /// How tall its upper soft end is.
    let lead: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: lead)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
        }
        .blendMode(.destinationOut)
        .accessibilityHidden(true)
    }
}

/// Takes away what lies between a head and the top of the pane, its soft end included, as long as the head is
/// no lower than where it rests. Songs that change places pass there, and what played shows only once the
/// list is pulled down to it.
private struct Lid: View {
    /// How far into the head it reaches.
    let depth: CGFloat
    /// Whether the board holds the head there while the list moves.
    let held: Bool

    /// How far below its place the head is when all that lies over it shows.
    private nonisolated static let soft: CGFloat = 14

    var body: some View {
        let (pin, held) = (QueueBoard.pin, held)
        Color.black
            // The wall's give is only drawn and carries the lid down with it.
            .padding(.top, -(pin + Self.soft + QueueDetent.give))
            .frame(height: depth)
            .visualEffect { view, sight in
                view.opacity(held ? 1 : 1 - segment(sight.frame(in: .scrollView).minY, pin, pin + Self.soft))
            }
            .blendMode(.destinationOut)
            .accessibilityHidden(true)
    }
}

/// Fades the list out at the top of the pane while a line is cut there. The switch for similar songs is
/// drawn over it, so it stays whole up there. The wall's give is only drawn and carries the fade down with
/// the songs, so it begins that far above the pane.
private struct TopFade: View {
    let board: QueueBoard

    var body: some View {
        let (soft, spare) = (board.size.height * 0.12, QueueDetent.give)
        LinearGradient(
            stops: [.init(color: .black, location: spare / (spare + soft)), .init(color: .clear, location: 1)],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: spare + soft)
        .opacity(board.deep ? 1 : 0)
        .blendMode(.destinationOut)
        .visualEffect { view, sight in view.offset(y: -sight.frame(in: .scrollView).minY - spare) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Places a song to come, aside while another one passes, and leaves the place of the held one empty.
/// A drop turns the step aside into the song's own place, so it stands still through it. The hidden row of the
/// held song goes to its new place at once. A spring over the whole way would still run when the shorter fall
/// of the held song is over, and the row would show up beside its place.
private struct Resting: ViewModifier {
    let board: QueueBoard
    let y: CGFloat
    let uid: String
    let index: Int

    func body(content: Content) -> some View {
        let place = y + board.aside(index)
        let held = board.held?.song.uid == uid
        content.offset(y: place).animation(held ? nil : Hang.shuffle, value: place)
            .opacity(held ? 0 : 1)
    }
}

/// Lets a swipe to the left take the song out, unless a finger carries it.
private struct Removal: ViewModifier {
    let board: QueueBoard
    let song: Queued

    @Environment(Player.self) private var player

    func body(content: Content) -> some View {
        content.rowActions(
            [
                RowAction(title: Words.menuRemoveFromQueue, icon: "trash-2", destroys: true, leaves: true) {
                    player.remove(song)
                }
            ],
            gutter: QueueBoard.gutter, enabled: player.editsQueue && board.held?.song.uid != song.uid, closes: false)
    }
}

/// The song a finger carries. It hangs over the list, so it stays while its row is far out of sight.
private struct HeldSong: View {
    let board: QueueBoard

    var body: some View {
        if let held = board.held {
            LiftedRow(lifted: held.stage != .falling) { up in
                QueueFace(song: held.song, gutter: QueueBoard.gutter)
                    .overlay(alignment: .trailing) { Grip(gutter: QueueBoard.gutter, bright: up) }
            }
            .modifier(Hanging(board: board))
            .id(held.turn)
            .transition(.asymmetric(insertion: .identity, removal: .opacity))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Follows the finger, or the list while the song falls into its place there.
private struct Hanging: ViewModifier {
    let board: QueueBoard

    func body(content: Content) -> some View {
        content.offset(y: board.hang.y).offset(y: -board.slid)
    }
}

private struct QueueFace: View {
    let song: Queued
    let gutter: CGFloat

    var body: some View {
        RowBody(
            title: song.track.name, detail: song.detail, cover: song.track.cover, explicit: song.track.explicit, gutter: gutter
        ) {
            Color.clear.frame(width: 22)
        }
    }
}

/// The dots a song is held by. The pane itself listens for the finger on them.
private struct Grip: View {
    let gutter: CGFloat
    var bright = false

    var body: some View {
        GripDots(bright: bright)
            // The touch area reaches the screen's edge with the dots of the grip ending at the gutter.
            .frame(width: QueueBoard.grip, height: Theme.pitch)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

/// A song to come. Two of the same song in the same place are equal, which spares the rows in sight when
/// another comes into it.
private struct QueueRow: View, Equatable {
    let song: Queued
    let index: Int
    let last: Bool
    /// Whether it can be moved and taken out.
    let edits: Bool
    let gutter: CGFloat
    let play: () -> Void

    nonisolated static func == (one: QueueRow, other: QueueRow) -> Bool {
        one.song == other.song && one.index == other.index && one.last == other.last
            && one.edits == other.edits
    }

    @Environment(Player.self) private var player
    @State private var pressed = Press()

    /// A finger that rests this long asks for the menu.
    private static let longPress: TimeInterval = 0.45

    /// When the finger came down, for the tap it ends with. VoiceOver taps without one.
    private final class Press {
        var since: Date?
    }

    private struct Style: ButtonStyle {
        let press: Press

        func makeBody(configuration: Configuration) -> some View {
            RowPressStyle(gutter: QueueBoard.gutter).makeBody(configuration: configuration)
                .onChange(of: configuration.isPressed) { _, down in
                    if down { press.since = .now } else { Task { press.since = nil } }
                }
        }
    }

    var body: some View {
        Button {
            // The menu does not open while the list still moves in, and the button would take the
            // finger that waited for it as a tap.
            if let since = pressed.since, Date.now.timeIntervalSince(since) > Self.longPress { return }
            Haptic.tap()
            play()
        } label: {
            QueueFace(song: song, gutter: gutter)
        }
        .buttonStyle(Style(press: pressed))
        .accessibilityActions {
            // VoiceOver cannot hold the handle.
            if edits, index > 0 { Button(Words.moveUp) { player.moveUpcoming(from: index, toGap: index - 1) } }
            if edits, !last { Button(Words.moveDown) { player.moveUpcoming(from: index, toGap: index + 2) } }
        }
        .modifier(LiftedMenu(row: RowGround(gutter: gutter)) {
            TrackActions(track: song.track)
            if edits {
                Button(role: .destructive) {
                    player.remove(song)
                } label: {
                    Label(Words.menuRemoveFromQueue, icon: "x")
                }
                .tint(.red)
            }
        } face: {
            QueueFace(song: song, gutter: gutter)
        })
        .overlay(alignment: .trailing) {
            // It takes the finger from the button, so a tap on the dots plays nothing.
            if edits { Grip(gutter: gutter).onTapGesture {} }
        }
    }
}

/// The switch for the similar tracks that follow the queue, a row like the others with the radio
/// mark in the place of a cover.
private struct AutoplayRow: View {
    let gutter: CGFloat

    @Environment(Player.self) private var player

    var body: some View {
        let on = player.playback.autoplay
        // An older app on another device does not let this phone switch it there.
        let fixed = player.away.map { !$0.switchesAutoplay } ?? false
        Button {
            Haptic.tick()
            player.toggleAutoplay()
        } label: {
            HStack(spacing: 14) {
                Icon("radio", size: 22)
                    .foregroundStyle(on && !fixed ? player.sleeve.accent : .white.opacity(0.5))
                    .frame(width: Theme.art, height: Theme.art)
                    .background(.white.opacity(0.11), in: .smooth(Radius.thumb))
                VStack(alignment: .leading, spacing: 0) {
                    Text(Words.queueRadio).type(.calloutMedium).foregroundStyle(.white.opacity(0.9))
                    if !fixed {
                        Text(state(on)).type(.footnote).foregroundStyle(.white.opacity(0.7)).contentTransition(.opacity)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(height: Theme.pitch)
            .padding(.horizontal, gutter)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.2), value: on)
        }
        .buttonStyle(RowPressStyle(gutter: QueueBoard.gutter))
        .disabled(fixed)
        .opacity(fixed ? 0.35 : 1)
        .accessibilityAddTraits(on && !fixed ? [.isSelected] : [])
    }

    private func state(_ on: Bool) -> String {
        if on, player.playback.repeat == .all { return Words.paused }
        return on ? Words.on : Words.settingsSleepOff
    }
}

extension Queued {
    /// Who plays the song, and who added it where that was somebody in a Jam.
    fileprivate var detail: String {
        [track.artists.isEmpty ? nil : track.artists, addedBy.map { Words.queueAddedBy(name: $0) }].compactMap { $0 }
            .joined(separator: " · ")
    }
}
