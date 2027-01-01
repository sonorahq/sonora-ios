import SwiftUI

/// Every play of the account in Sonora, newest first, under the day it was made on. With a Sonora account these are the
/// plays of every device and service.
struct RecentsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(\.unseen) private var unseen
    @Environment(\.card) private var card
    @State private var load: Load<History>
    /// The session whose plays are on the page.
    @State private var shown: String
    /// The song that sounded last.
    @State private var heard: String?
    /// Whether the page was in sight already when the song changed.
    @State private var watching = false
    /// Goes up when the page is opened again, which reads the plays anew.
    @State private var returns = 0
    @State private var attempt = 0
    @State private var clears = false

    init(app: AppModel) {
        let last: History? = app.lastShown.value(of: Self.key, in: app.session)
        _load = State(initialValue: last.map { .loaded($0) } ?? .loading)
        _shown = State(initialValue: last == nil ? "" : app.session)
    }

    private static let key = "recents"

    var body: some View {
        SubPage(title: Words.navHistory, tool: load.value?.plays.isEmpty == false ? AnyView(menu) : nil) {
            LoadView(
                load: load, retry: { attempt += 1 },
                waiting: {
                    VStack(alignment: .leading, spacing: 7) {
                        GhostHead(width: 80)
                        GhostRows()
                    }
                }
            ) { history in
                if history.plays.isEmpty {
                    Notice(
                        icon: "rotate-ccw-clock", title: Words.historyEmpty,
                        action: (Words.commonSearch, { app.shell.slid(to: .search) })
                    )
                    .padding(.top, Notice.drop)
                } else {
                    list(history)
                }
            }
        }
        .alert(Words.historyClearTitle, isPresented: $clears) {
            Button(Words.commonClear, role: .destructive) { clear() }
            Button(Words.commonCancel, role: .cancel) {}
        } message: {
            Text(load.value?.everywhere == true ? Words.historyClearConfirmAccount : Words.historyClearConfirm)
        }
        .task(id: "\(app.session)#\(attempt)") {
            guard shown != app.session else { return }
            load = .loading
            await read()
        }
        .onChange(of: app.library.forgotten) { Task { await read() } }
        .onChange(of: app.own.plays) { Task { await read() } }
        .onChange(of: player.isPlaying ? player.track?.key : nil, initial: true) { _, song in
            if let song { heard = song }
        }
        .onAppear { card?.returns = { (watching, returns) = (false, returns + 1) } }
        // A song joins the list a moment after it sounds. The page catches up when it is looked at.
        .task(id: "\(unseen)#\(returns)#\(heard ?? "")") {
            guard !unseen else {
                watching = false
                return
            }
            let settled = watching
            watching = true
            guard case .loaded = load else { return }
            if settled { try? await Task.sleep(for: .seconds(1.5)) }
            if !Task.isCancelled { await read() }
        }
    }

    private var menu: some View {
        Menu {
            Button(role: .destructive) {
                clears = true
            } label: {
                Label(Words.historyClear, icon: "trash-2")
            }
            .tint(.red)
        } label: {
            Icon("ellipsis", size: 20)
                .foregroundStyle(Theme.title)
                .frame(width: 40, height: 40)
                .ground(in: Circle())
                .contentShape(Circle().inset(by: -2))
        }
        .accessibilityLabel(Words.commonMore)
    }

    private func list(_ history: History) -> some View {
        let origin = Origin.recents
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(history.days) { day in
                Section {
                    ForEach(day.plays) { play in
                        TrackRow(
                            track: play.track, queue: history.tracks, index: play.index, origin: origin,
                            remove: play.at.map { at in { remove(play.track, at: at) } }, aside: app.elsewhere(play.track))
                    }
                } header: {
                    SectionHead(day.id).padding(.top, day.id == history.days.first?.id ? 0 : 24).padding(.bottom, 7)
                }
            }
        }
        .animation(.smooth(duration: 0.35), value: history.plays.count)
    }

    private func read() async {
        guard let core = app.core, let slug = app.active?.slug else { return }
        let session = app.session
        do {
            let log = try await core.keptRecents(provider: slug)
            let history = await Task.detached { History(log, of: slug) }.value
            await card?.rests()
            guard session == app.session else { return }
            load = .loaded(history)
            app.lastShown.keep(history, of: Self.key, in: session)
            shown = session
        } catch {
            guard session == app.session else { return }
            if case .loaded = load { return }
            load = .failed(error.reason)
        }
    }

    private func remove(_ track: Track, at: Int64) {
        guard let core = app.core else { return }
        Task {
            do {
                try await core.removePlay(provider: track.provider, trackId: track.id, at: at)
            } catch {
                app.toast = Words.toastHistoryRemoveFailed
            }
            app.widgets.readRecents()
            await read()
        }
    }

    private func clear() {
        guard let core = app.core, let slug = app.active?.slug else { return }
        Task {
            do {
                try await core.clearHistory(provider: slug)
                // With a Sonora account the plays of every service are gone.
                if app.own.account == nil { app.suggestions.forget(slug) } else { app.suggestions.forgetAll() }
            } catch {
                app.toast = Words.toastHistoryClearFailed
            }
            app.widgets.readRecents()
            await read()
        }
    }
}

/// The plays as the page lists them, worked out once for every time they are read.
private struct History: Sendable {
    struct Play: Identifiable, Sendable {
        let id: String
        /// Its place among those the shown account can play.
        let index: Int
        let track: Track
        let at: Int64?
    }

    struct Day: Identifiable, Sendable {
        /// The heading, which no two days share.
        let id: String
        var plays: [Play]
    }

    let plays: [Play]
    /// The songs a tap plays, which with a Sonora account are not all of the list.
    let tracks: [Track]
    let days: [Day]
    /// Whether these are the plays of every device and account.
    let everywhere: Bool

    /// `slug` is the shown account, whose songs alone play from here.
    init(_ log: PlayLog, of slug: String) {
        everywhere = log.everywhere
        var seen: [String: Int] = [:]
        var tracks: [Track] = []
        plays = log.plays.map { play in
            let key = "\(play.at ?? 0)/\(play.track.key)"
            let copy = seen[key, default: 0]
            seen[key] = copy + 1
            let index = tracks.count
            if play.track.provider == slug { tracks.append(play.track) }
            return Play(id: "\(key)/\(copy)", index: index, track: play.track, at: play.at)
        }
        self.tracks = tracks
        var days: [Day] = []
        var places: [String: Int] = [:]
        let now = Date.now
        for play in plays {
            let day = Self.day(play.at, now: now)
            if let place = places[day] {
                days[place].plays.append(play)
            } else {
                places[day] = days.count
                days.append(Day(id: day, plays: [play]))
            }
        }
        self.days = days
    }

    /// The heading a play stands under.
    private static func day(_ at: Int64?, now: Date) -> String {
        guard let at else { return Words.shelfEarlier }
        let date = Date(timeIntervalSince1970: TimeInterval(at))
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return Words.today
        case 1: return Words.yesterday
        case ..<7: return date.formatted(.dateTime.weekday(.wide))
        default:
            if calendar.isDate(date, equalTo: now, toGranularity: .month) { return Words.thisMonth }
            return calendar.isDate(date, equalTo: now, toGranularity: .year)
                ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.month(.wide).year())
        }
    }
}
