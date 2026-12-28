import Foundation
import KvilLibrary
import Observation

/// The latest searches, newest first (SRCH-007). Kept on this Mac only.
@MainActor
@Observable
final class SearchHistory {
    static let limit = 10
    private static let key = "searchHistory"

    private(set) var searches: [String] {
        didSet { defaults?.set(searches, forKey: Self.key) }
    }
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        searches = defaults?.stringArray(forKey: Self.key) ?? []
    }

    func add(_ search: String) {
        let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return }
        searches = Array(([search] + searches.filter { !Self.isSame($0, search) }).prefix(Self.limit))
    }

    func remove(_ search: String) { searches.removeAll { $0 == search } }
    func clear() { searches = [] }

    private static func isSame(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
}

extension SearchResults {
    /// The best matches of each kind, for the short list below the field (SRCH-009). The best of all
    /// is first.
    func suggestions(limit: Int = 6) -> [SearchHit] {
        let kinds = [artists, albums, tracks]
        var counts = kinds.map { min(2, $0.count) }
        // What one kind does not use, the others can.
        for (kind, hits) in kinds.enumerated() {
            counts[kind] = min(hits.count, counts[kind] + max(0, limit - counts.reduce(0, +)))
        }
        let chosen = zip(kinds, counts).flatMap { $0.prefix($1) }
        guard let top else { return [] }
        return Array(([top] + chosen.filter { $0 != top }).prefix(limit))
    }
}
