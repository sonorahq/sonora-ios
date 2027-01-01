import Observation
import SwiftUI

/// Hands the core's word that a library changed to the main actor.
private final class LibraryRelay: LibraryListener, @unchecked Sendable {
    private let heard: @MainActor (String) -> Void

    init(_ heard: @escaping @MainActor (String) -> Void) { self.heard = heard }

    func changed(provider: String) {
        Task { @MainActor in heard(provider) }
    }
}

/// Tells the pages when the library of an account changed. The lists themselves stay in the core,
/// and a page asks for the one it shows.
@MainActor
@Observable
final class LibraryStore {
    /// Goes up with every change of an account's library, at most about three times a second while
    /// a long one is read.
    private(set) var revisions: [String: Int] = [:]

    /// Hears of every change, and whether the whole library was read again.
    @ObservationIgnored var onChange: (String, Bool) -> Void = { _, _ in }
    @ObservationIgnored private let core: Sonora?
    @ObservationIgnored private var pending: Set<String> = []

    init(core: Sonora?) {
        self.core = core
        core?.watchLibrary(listener: LibraryRelay { [weak self] slug in self?.changed(slug) })
    }

    private func changed(_ slug: String) {
        guard pending.insert(slug).inserted else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            pending.remove(slug)
            revisions[slug, default: 0] += 1
            onChange(slug, false)
        }
    }

    /// Fills the library of an account and returns once the service has answered. What the last
    /// launch kept is there long before that.
    func open(_ slug: String, refresh: Bool = false) async {
        try? await core?.openLibrary(provider: slug, refresh: refresh)
        if refresh { onChange(slug, true) }
    }
}

/// How the listener wants one list sorted and filtered, kept between launches under its key.
@MainActor
@Observable
final class Arranging {
    private(set) var sorting: Sorting?
    var sieve: Sieve { didSet { if sieve != oldValue, !visits { store() } } }
    private var seed = UInt64.random(in: 0...UInt64.max)

    @ObservationIgnored private let key: String
    @ObservationIgnored private let standard: Sorting?
    /// Whether the filters last for one visit, so that only the order is kept.
    @ObservationIgnored private let visits: Bool

    /// `standard` is the order of a list nobody has touched yet. A list that is opened with filters of
    /// its own, `visit`, has them until it is opened again.
    init(key: String, standard: Sorting? = nil, visit: Sieve? = nil) {
        self.key = "arranged-" + key
        self.standard = standard
        visits = visit != nil
        let kept = Self.kept(under: self.key)
        sorting = kept.map(\.sorting) ?? standard
        sieve = visit ?? kept?.sieve ?? .open
    }

    private static func kept(under key: String) -> Kept? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
    }

    /// Starts another visit with the filters it brings, and with the order as it was last chosen, which
    /// may have been in another list under the same key.
    func visit(_ sieve: Sieve) {
        sorting = Self.kept(under: key).map(\.sorting) ?? standard
        self.sieve = sieve
    }

    var wanted: Arrangement { Arrangement(sorting: sorting, sieve: sieve, seed: seed) }

    /// Goes one step on with an order: first its own direction, then the other, then off.
    func pick(_ choice: SortChoice) {
        Haptic.tick()
        if sorting?.field != choice.field {
            if choice.field == .random { seed = UInt64.random(in: 0...UInt64.max) }
            sorting = Sorting(field: choice.field, descending: choice.descendsFirst)
        } else if choice.directed, sorting?.descending == choice.descendsFirst {
            sorting = Sorting(field: choice.field, descending: !choice.descendsFirst)
        } else {
            sorting = nil
        }
        store()
    }

    private func store() {
        let sieve = visits ? Sieve.open : sieve
        if sorting == standard, sieve == .open {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(Kept(sorting, sieve)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

extension Arrangement {
    /// Whether rows arranged this way are in the order of `other` too. A random order is another one
    /// every time.
    func stands(for other: Arrangement) -> Bool {
        sorting == other.sorting && sieve == other.sieve && sorting?.field != .random
    }
}

/// An arrangement as it is written down.
private struct Kept: Codable {
    var field: String?
    var descending = false
    var duration: [Double]?
    var years: [Double]?
    var tracks: [Double]?
    var hideExplicit = false
    var favorites = false
    var byYou = false

    init(_ sorting: Sorting?, _ sieve: Sieve) {
        field = sorting?.field.title
        descending = sorting?.descending ?? false
        (duration, years, tracks) = (sieve.duration?.ends, sieve.years?.ends, sieve.tracks?.ends)
        (hideExplicit, favorites, byYou) = (sieve.hideExplicit, sieve.favorites, sieve.byYou)
    }

    var sorting: Sorting? {
        SortField.all.first { $0.title == field }.map { Sorting(field: $0, descending: descending) }
    }

    var sieve: Sieve {
        Sieve(
            duration: Span(ends: duration), years: Span(ends: years), tracks: Span(ends: tracks),
            hideExplicit: hideExplicit, favorites: favorites, byYou: byYou)
    }
}

extension Span {
    fileprivate var ends: [Double] { [low, high] }

    fileprivate init?(ends: [Double]?) {
        guard let ends, ends.count == 2 else { return nil }
        self.init(low: ends[0], high: ends[1])
    }
}

extension Sieve {
    /// Keeps every row.
    static let open = Sieve(
        duration: nil, years: nil, tracks: nil, hideExplicit: false, favorites: false, byYou: false)
}

extension SortField {
    static let all: [SortField] = [
        .title, .artist, .album, .genre, .dateAdded, .dateLiked, .addedBy, .length, .name, .owner, .year, .modified,
        .tracks, .random,
    ]

    var title: String {
        switch self {
        case .title: Words.columnTitle
        case .artist: Words.kindArtist
        case .album: Words.kindAlbum
        case .genre: Words.columnGenre
        case .dateAdded: Words.columnDateAdded
        case .dateLiked: Words.columnDateLiked
        case .addedBy: Words.columnAddedBy
        case .length: Words.columnLength
        case .name: Words.columnName
        case .owner: Words.columnOwner
        case .year: Words.columnYear
        case .modified: Words.columnModified
        case .tracks: Words.navSongs
        case .random: Words.columnRandom
        }
    }
}
