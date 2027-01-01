import SwiftUI

/// The round button in a page's header that sorts and filters its list. It lights up while a
/// filter holds rows back.
struct ArrangeButton: View {
    let arranging: Arranging
    let choices: Choices

    @Environment(Player.self) private var player
    @State private var narrows = false

    var body: some View {
        let lit = arranging.sieve != .open
        Menu {
            ArrangeItems(arranging: arranging, choices: choices) { narrows = true }
        } label: {
            Icon("arrow-up-down", size: 18)
                .foregroundStyle(lit ? player.palette.ink : Theme.title)
                .frame(width: 40, height: 40)
                .ground(tint: lit ? player.palette.accent : nil, in: Circle())
                .contentShape(Circle().inset(by: -2))
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Words.sortAndFilter)
        .sheet(isPresented: $narrows) { NarrowSheet(arranging: arranging, choices: choices) }
    }
}

/// The orders and filters of a list as entries of a menu.
struct ArrangeItems: View {
    let arranging: Arranging
    let choices: Choices
    /// Opens the sheet with the ranges, which has to hang on something that outlives the menu.
    let narrow: () -> Void

    var body: some View {
        Section {
            ForEach(choices.sorts, id: \.field) { choice in sort(choice) }
        }
        Section {
            if choices.hideExplicit { Toggle(Words.filterHideExplicit, isOn: flag(\.hideExplicit)) }
            if choices.favorites { Toggle(Words.filterFavorites, isOn: flag(\.favorites)) }
            if choices.byYou { Toggle(Words.filterOwned, isOn: flag(\.byYou)) }
            ForEach(Narrowing.of(choices), id: \.title) { narrowing in
                Button(action: narrow) {
                    Text(narrowing.title + "…")
                    if let span = arranging.sieve[keyPath: narrowing.path] { Text(narrowing.words(span)) }
                }
            }
        }
        if arranging.sieve != .open {
            Button(Words.filterReset) { arranging.sieve = .open }
        }
    }

    /// An order to pick. Picked again it turns round, and once more it is off.
    private func sort(_ choice: SortChoice) -> some View {
        let chosen = arranging.sorting?.field == choice.field
        return Toggle(isOn: Binding { chosen } set: { _ in arranging.pick(choice) }) {
            Text(choice.field.title)
            if chosen, choice.directed { Text(arranging.sorting?.descending == true ? Words.smartRulesOrderDesc : Words.smartRulesOrderAsc) }
        }
    }

    private func flag(_ path: WritableKeyPath<Sieve, Bool>) -> Binding<Bool> {
        Binding { arranging.sieve[keyPath: path] } set: { arranging.sieve[keyPath: path] = $0 }
    }
}

/// A filter that keeps the rows between two values.
private struct Narrowing {
    let title: String
    let path: WritableKeyPath<Sieve, Span?>
    /// The values the list covers.
    let bounds: Span
    /// How one value reads.
    let word: (Double) -> String

    func words(_ span: Span) -> String { "\(word(span.low)) – \(word(span.high))" }

    static func of(_ choices: Choices) -> [Narrowing] {
        let known: [(String, WritableKeyPath<Sieve, Span?>, Span?, (Double) -> String)] = [
            (Words.columnLength, \.duration, choices.duration, { clock($0) }),
            (Words.columnYear, \.years, choices.years, { String(Int($0.rounded())) }),
            (Words.navSongs, \.tracks, choices.tracks, { String(Int($0.rounded())) }),
        ]
        return known.compactMap { title, path, span, word in
            span.flatMap { $0.high - $0.low >= 1 ? Narrowing(title: title, path: path, bounds: $0, word: word) : nil }
        }
    }
}

/// The ranges a list can be narrowed to, each as a line with two knobs.
struct NarrowSheet: View {
    let arranging: Arranging
    let choices: Choices

    @State private var height: CGFloat = 200

    var body: some View {
        VStack(spacing: 26) {
            ForEach(Narrowing.of(choices), id: \.title) { narrowing in
                VStack(spacing: 12) {
                    HStack {
                        Text(narrowing.title).type(.headline).foregroundStyle(Theme.title)
                        Spacer()
                        Text(narrowing.words(span(narrowing).wrappedValue))
                            .type(.subhead).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    RangeLine(name: narrowing.title, bounds: narrowing.bounds, word: narrowing.word, span: span(narrowing))
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 34)
        .padding(.bottom, 14)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .modifier(SheetGround(fill: Theme.slab))
    }

    /// The range as the knobs stand. One that covers the whole list is no filter.
    private func span(_ narrowing: Narrowing) -> Binding<Span> {
        let bounds = narrowing.bounds
        return Binding {
            guard let set = arranging.sieve[keyPath: narrowing.path] else { return bounds }
            let low = min(max(set.low, bounds.low), bounds.high)
            return Span(low: low, high: min(max(set.high, low), bounds.high))
        } set: { span in
            arranging.sieve[keyPath: narrowing.path] = span == bounds ? nil : span
        }
    }
}

/// A line with a knob at each end of the range that is kept.
private struct RangeLine: View {
    let name: String
    let bounds: Span
    let word: (Double) -> String
    @Binding var span: Span

    @Environment(Player.self) private var player
    /// The knob the finger took and how far beside its middle.
    @State private var held: (low: Bool, off: CGFloat)?

    private static let knob: CGFloat = 26

    var body: some View {
        GeometryReader { box in
            let room = box.size.width - Self.knob
            let (low, high) = (place(span.low) * room, place(span.high) * room)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ink.opacity(0.13)).frame(height: 5)
                Capsule().fill(player.palette.accent).frame(width: high - low + Self.knob, height: 5).offset(x: low)
                knob(at: low, value: span.low, end: Words.rangeFrom) { move(low: true, to: span.low + $0) }
                knob(at: high, value: span.high, end: Words.rangeTo) { move(low: false, to: span.high + $0) }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let x = drag.location.x - Self.knob / 2
                        if held == nil {
                            // With both knobs in one place, the way the finger went picks one.
                            let nearer = abs(x - low) == abs(x - high) ? x < low : abs(x - low) < abs(x - high)
                            let off = x - (nearer ? low : high)
                            held = (nearer, abs(off) < Self.knob ? off : 0)
                        }
                        guard let held, room > 0 else { return }
                        move(low: held.low, to: bounds.low + (x - held.off) / room * (bounds.high - bounds.low))
                    }
                    .onEnded { _ in held = nil })
        }
        .frame(height: 34)
    }

    private func place(_ value: Double) -> CGFloat {
        CGFloat((value - bounds.low) / (bounds.high - bounds.low))
    }

    private func move(low: Bool, to value: Double) {
        let value = min(bounds.high, max(bounds.low, value.rounded()))
        let next = low ? Span(low: min(value, span.high), high: span.high) : Span(low: span.low, high: max(value, span.low))
        if next != span { span = next }
    }

    private func knob(at x: CGFloat, value: Double, end: String, step: @escaping (Double) -> Void) -> some View {
        Circle()
            .fill(.white)
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            .frame(width: Self.knob, height: Self.knob)
            .offset(x: x)
            .accessibilityElement()
            .accessibilityLabel("\(name), \(end)")
            .accessibilityValue(word(value))
            .accessibilityAdjustableAction { way in
                let size = max(1, ((bounds.high - bounds.low) / 20).rounded())
                step(way == .increment ? size : -size)
            }
    }
}

/// The search of one page, which a button in its header opens.
@MainActor
@Observable
final class Finding {
    /// Whether the field shows in the page's header. The page is all rows meanwhile.
    private(set) var isOpen = false
    var text = ""
    /// The positions of the rows that fit what was typed, or nil while nothing is.
    var hits: [UInt32]?

    var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func open() {
        withAnimation(.smooth(duration: 0.25).calm) { isOpen = true }
    }

    /// Puts the field away and the keyboard with it, which would write into a field out of sight.
    func close() {
        guard isOpen else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.smooth(duration: 0.25).calm) { (isOpen, text, hits) = (false, "", nil) }
    }

    /// The rows left of `rows`, all of them while nothing is typed.
    func pick<Row>(_ rows: [Row]) -> [Row] {
        guard let hits else { return rows }
        return hits.compactMap { rows.indices.contains(Int($0)) ? rows[Int($0)] : nil }
    }
}

/// The scroll view of a page with a search, which goes to its first row when the search opens and
/// again whenever other rows are found.
struct FindScroll<Content: View>: View {
    let finding: Finding?
    @ViewBuilder let content: Content

    private enum Spot { case top }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                content.id(Spot.top)
            }
            .scrollDismissesKeyboard(finding == nil ? .interactively : .immediately)
            .onChange(of: finding?.isOpen) { _, open in
                if open == true { reader.scrollTo(Spot.top, anchor: .top) }
            }
            .onChange(of: finding?.hits) { _, hits in
                if hits != nil { reader.scrollTo(Spot.top, anchor: .top) }
            }
        }
    }
}

/// The round button in a page's header that opens its search.
struct FindButton: View {
    let finding: Finding

    var body: some View {
        Button {
            finding.open()
        } label: {
            Icon("search", size: 19)
                .foregroundStyle(Theme.title)
                .frame(width: 40, height: 40)
                .ground(in: Circle())
                .contentShape(Circle().inset(by: -2))
        }
        .buttonStyle(GroundPress())
        .accessibilityLabel(Words.commonSearch)
    }
}

/// The search field between the buttons of a header. It takes the keyboard as it opens, and one that
/// loses it with nothing typed goes away.
struct FindField: View {
    @Bindable var finding: Finding
    let prompt: String
    /// The room the buttons on the right take.
    var trailing: CGFloat = 0

    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 8) {
            Icon("search", size: 16).foregroundStyle(Theme.muted)
            TextField(prompt, text: $finding.text, prompt: Text(prompt).foregroundStyle(Theme.muted))
                .type(.callout)
                .foregroundStyle(Theme.title)
                .focused($typing)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button(action: finding.close) {
                Icon("x", size: 15, weight: 2.2)
                    .foregroundStyle(Theme.muted)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle().inset(by: -5))
            }
            .buttonStyle(PressStyle(scale: 0.85))
            .accessibilityLabel(Words.devicesJamCodeClose)
        }
        .padding(.leading, 13)
        .frame(height: 40)
        .ground(in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { typing = true }
        .padding(.leading, 50)
        .padding(.trailing, trailing > 0 ? trailing + 10 : 0)
        .onAppear { typing = true }
        .onChange(of: typing) { _, typing in
            if !typing, finding.words.isEmpty { finding.close() }
        }
    }
}

/// A row and what tells it from every other row of its list, also from another copy of itself.
struct ListRow<Row>: Identifiable {
    let id: String
    let row: Row
}

/// Gives every row an id that stays its own while the list around it changes.
func placed<Row>(_ rows: [Row], by id: (Row) -> String) -> [ListRow<Row>] {
    var seen: [String: Int] = [:]
    return rows.map { row in
        let id = id(row)
        let copy = seen[id, default: 0]
        seen[id] = copy + 1
        return ListRow(id: copy == 0 ? id : "\(id)#\(copy)", row: row)
    }
}

/// The rows of a list that stand together under one heading.
struct HeadedRows<Row>: Identifiable {
    let id: String
    /// Nil in a list without headings.
    let title: String?
    /// The place of the first row in the whole list.
    let start: Int
    var rows: [Row]
}

/// The heading over a group of rows, where they have one.
struct GroupHead<Row>: View {
    let group: HeadedRows<Row>

    var body: some View {
        if let title = group.title {
            SectionHead(title).padding(.top, group.start == 0 ? 6 : 22).padding(.bottom, 7)
        }
    }
}

/// The songs of a sorted list, a row each, under the buttons that play them all. It goes into a lazy
/// stack.
struct SongRows<Tools: View>: View {
    /// The songs as they are shown, which is also how they are queued.
    let tracks: [Track]
    let headings: [String]
    let origin: Origin
    /// Whether the buttons are there, which an open search does without.
    let plays: Bool
    /// Whether the buttons hold to the songs on the page, for a list that is not all `origin` names.
    var listed = false
    var showsLiked = true
    /// More buttons after the ones that play.
    @ViewBuilder let tools: Tools

    @Environment(Player.self) private var player

    var body: some View {
        if plays {
            HStack(spacing: 14) {
                PlayCapsule(tracks: tracks, origin: origin, listed: listed, palette: player.palette)
                RoundButton(icon: "shuffle", label: Words.playerShuffle) {
                    player.shuffle(tracks.filter(\.playable), from: origin, listed: listed)
                }
                tools
                Spacer()
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 12)
        }
        ForEach(headed(placed(tracks, by: \.id), under: headings)) { group in
            GroupHead(group: group)
            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, placed in
                TrackRow(
                    track: placed.row, queue: tracks, index: group.start + index, look: .cover(time: true),
                    origin: origin, showsLiked: showsLiked)
            }
        }
    }
}

/// Splits rows wherever the heading changes. `headings` names one for every row, or is empty for a
/// list that has none and stays in one piece.
func headed<Row>(_ rows: [Row], under headings: [String]) -> [HeadedRows<Row>] {
    guard !rows.isEmpty, headings.count == rows.count else {
        return [HeadedRows(id: "", title: nil, start: 0, rows: rows)]
    }
    var groups: [HeadedRows<Row>] = []
    // Signs sort on both sides of the letters, so the same heading can come twice.
    var seen: [String: Int] = [:]
    for (index, (row, title)) in zip(rows, headings.map(Words.translated)).enumerated() {
        if groups.last?.title == title {
            groups[groups.count - 1].rows.append(row)
        } else {
            let copy = seen[title, default: 0]
            seen[title] = copy + 1
            groups.append(HeadedRows(id: "\(title)#\(copy)", title: title, start: index, rows: [row]))
        }
    }
    return groups
}
