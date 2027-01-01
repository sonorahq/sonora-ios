import SwiftUI

/// Who follows an account and whom it follows, with a switch between the two. The lists come a page at a
/// time as their end comes in sight.
struct PeopleView: View {
    let provider: String
    let id: String
    let name: String

    /// The people read so far.
    private struct People {
        var rows: [Item]
        /// How many the core has handed over, which it goes on after.
        var known: Int
        var more: Bool

        init(_ page: PeoplePage) { (rows, known, more) = (page.people, page.people.count, page.more) }

        /// Somebody may come again after the core had to start the list over.
        mutating func add(_ page: PeoplePage) {
            let there = Set(rows.map(\.key))
            rows += page.people.filter { !there.contains($0.key) }
            (known, more) = (known + page.people.count, page.more)
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.card) private var card
    @State private var circle: ProfileCircle
    @State private var lists: [ProfileCircle: Load<People>]
    @State private var attempt = 0

    init(provider: String, id: String, circle: ProfileCircle, name: String, core: Sonora?) {
        (self.provider, self.id, self.name) = (provider, id, name)
        _circle = State(initialValue: circle)
        let kept = core?.keptProfilePeople(provider: provider, id: id, circle: circle)
        _lists = State(initialValue: kept.map { [circle: .loaded(People($0))] } ?? [:])
    }

    private struct Ask: Hashable {
        let circle: ProfileCircle
        let attempt: Int
    }

    var body: some View {
        // Read here, since what only the lazy list below reads does not draw it anew.
        let (circle, load) = (circle, lists[circle] ?? .loading)
        SubPage(title: name) {
            Segments(
                items: ProfileCircle.allCases.map(\.title), selected: ProfileCircle.allCases.firstIndex(of: circle) ?? 0
            ) { self.circle = ProfileCircle.allCases[$0] }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 14)
            LoadView(load: load, retry: { attempt += 1 }, waiting: { GhostRows(round: true, detailed: false) }) { people in
                if people.rows.isEmpty, !people.more {
                    Notice(icon: "user-round", title: circle.vacancy).padding(.top, Notice.drop)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(people.rows, id: \.key) { PersonRow(person: $0) }
                        if people.more { Waiting().task(id: people.known) { await readOn(circle, after: people.known) } }
                    }
                }
            }
            .id(circle)
        }
        .task(id: Ask(circle: circle, attempt: attempt)) { await read(circle) }
    }

    private func read(_ circle: ProfileCircle) async {
        guard let core = app.core, lists[circle]?.value == nil else { return }
        lists[circle] = .loading
        do {
            let page = try await core.profilePeople(provider: provider, id: id, circle: circle, known: 0)
            await card?.rests()
            if lists[circle]?.value == nil { lists[circle] = .loaded(People(page)) }
        } catch {
            guard !Task.isCancelled else { return }
            await card?.rests()
            lists[circle] = .failed(error.reason)
        }
    }

    private func readOn(_ circle: ProfileCircle, after known: Int) async {
        guard let core = app.core else { return }
        let page = try? await core.profilePeople(provider: provider, id: id, circle: circle, known: UInt32(known))
        await card?.rests()
        guard var people = lists[circle]?.value, people.known == known else { return }
        people.add(page ?? PeoplePage(people: [], more: false))
        lists[circle] = .loaded(people)
    }
}

/// Somebody around an account, who opens as an artist where that page stands for them.
private struct PersonRow: View {
    let person: Item

    var body: some View {
        switch person {
        case .artist(let artist): link(artist.route, artist.name, artist.cover, Words.kindArtist)
        case .account(let account): link(account.route, account.name, account.cover, "")
        case .track, .album, .playlist, .genre, .station: EmptyView()
        }
    }

    private func link(_ route: Route, _ name: String, _ cover: String?, _ kind: String) -> some View {
        PageLink(route: route, style: RowPressStyle()) {
            RowBody(title: name, detail: kind, cover: cover, icon: "user-round", round: true)
        }
    }
}
