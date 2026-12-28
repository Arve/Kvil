import Foundation

/// A search that the user has given a name (SRCH-014). Its results follow the library.
public struct SavedSearch: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var name: String
    public var text: String

    public init(id: Int64, name: String, text: String) { (self.id, self.name, self.text) = (id, name, text) }

    /// Whether the search includes the other one, with `saved:`.
    public func uses(_ other: SavedSearch) -> Bool {
        SearchQuery.savedNames(in: text).contains { $0.name == Search.fold(other.name) }
    }
}

extension SearchQuery {
    static let unknownName = SearchError(message: "There is no saved search with this name.")
    static let usesItself = SearchError(message: "A saved search cannot include itself.")
    static let takenName = SearchError(message: "There is already a saved search with this name.")

    /// The names after `saved:`, and where they are. Nothing else is checked.
    static func savedNames(in text: String) -> [(name: String, range: Range<String.Index>)] {
        var query = SearchQuery()
        query.isOnlyNames = true
        try? query.parse(text)
        return query.savedNames
    }

    static func renaming(in text: String, _ old: String, to new: String) -> String {
        var result = text
        // From the end, so that the places before stay right.
        for (name, range) in savedNames(in: text).reversed() where name == Search.fold(old) {
            result.replaceSubrange(range, with: "\"" + new.filter { !"\"“”".contains($0) } + "\"")
        }
        return result
    }
}

extension LibraryStore {
    /// By name (SRCH-014).
    func savedSearches() throws -> [SavedSearch] {
        try db.query("SELECT id, name, text FROM saved_searches") {
            SavedSearch(id: $0.int64(0), name: $0.string(1), text: $0.string(2))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Throws `SearchError` for what cannot be saved. Searches that include a renamed one follow it.
    func saveSearch(_ id: Int64?, name: String, text: String) throws -> SavedSearch {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = try savedSearches()
        let old = all.first { $0.id == id }
        all.removeAll { $0.id == id }
        guard !all.contains(where: { Search.fold($0.name) == Search.fold(name) }) else { throw SearchQuery.takenName }
        if let old {
            for index in all.indices { all[index].text = SearchQuery.renaming(in: all[index].text, old.name, to: name) }
        }
        _ = try SearchQuery(text, saved: all + [SavedSearch(id: id ?? 0, name: name, text: text)], inside: [Search.fold(name)])
        // The search field ignores a name that is still being typed.
        let names = Set(all.map { Search.fold($0.name) })
        guard SearchQuery.savedNames(in: text).allSatisfy({ names.contains($0.name) }) else { throw SearchQuery.unknownName }
        return try db.transaction {
            guard let old else {
                try db.run("INSERT INTO saved_searches (name, text) VALUES (?, ?)", name, text)
                return SavedSearch(id: db.lastInsertID, name: name, text: text)
            }
            try db.run("UPDATE saved_searches SET name = ?, text = ? WHERE id = ?", name, text, old.id)
            for other in all { try db.run("UPDATE saved_searches SET text = ? WHERE id = ?", other.text, other.id) }
            return SavedSearch(id: old.id, name: name, text: text)
        }
    }

    func deleteSavedSearch(_ id: Int64) throws { try db.run("DELETE FROM saved_searches WHERE id = ?", id) }
}
