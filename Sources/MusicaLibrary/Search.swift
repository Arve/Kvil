import Foundation

public enum SearchHit: Equatable, Sendable, Identifiable {
    /// Without an ID if there is only a name, such as "Various Artists".
    case artist(Int64?, name: String)
    case album(LibraryAlbum)
    case track(LibraryTrack)

    public var id: String {
        if case .artist(let id?, _) = self { "artist:#\(id)" } else { key }
    }
    /// Identifies the hit in the search history. For artists that is the name, as people type it.
    var key: String {
        switch self {
        case .artist(_, let name): "artist:" + Search.fold(name)
        case .album(let album): "album:\(album.id)"
        case .track(let track): "track:\(track.id)"
        }
    }
}

public struct SearchResults: Equatable, Sendable {
    /// The best hit of any kind.
    public var top: SearchHit?
    public var artists: [SearchHit] = []
    public var albums: [SearchHit] = []
    public var tracks: [SearchHit] = []
    public var isEmpty: Bool { top == nil }
    public init() {}
}

public struct SearchError: Error, Equatable {
    public let message: String
}

struct SearchChoice: Equatable, Sendable {
    var query: String
    var item: String
    var count: Int
}

/// Everything that can be found, prepared once so that typing stays quick at 100,000 tracks.
struct SearchIndex: Sendable {
    struct Entry: Sendable {
        var hit: SearchHit
        var name: String
        var others: [String]
        /// Folded, with a space before every word.
        var foldedName: [UInt8]
        var foldedAll: [UInt8]
        /// Breaks ties between equally good matches: artists, albums, tracks.
        var bonus: Int

        init(_ hit: SearchHit, _ name: String, _ others: [String?], bonus: Int) {
            (self.hit, self.name, self.others) = (hit, name, others.compactMap { $0 })
            self.bonus = bonus
            foldedName = Array((" " + Search.fold(name)).utf8)
            foldedAll = foldedName + self.others.flatMap { (" " + Search.fold($0)).utf8 }
        }
    }
    var artists: [Entry] = []
    var albums: [Entry] = []
    var tracks: [Entry] = []

    @concurrent
    static func build(
        _ albums: [LibraryAlbum], _ tracks: [LibraryTrack], _ artists: [LibraryArtist] = []
    ) async -> SearchIndex {
        var index = SearchIndex()
        let names = Dictionary(uniqueKeysWithValues: artists.map { ($0.id, $0.name) })
        var spellings: [Int64: Set<String>] = [:]
        var others: Set<String> = []
        for album in albums {
            if let id = album.artistID, names[id] != nil {
                spellings[id, default: []].insert(album.artist ?? "")
            } else if let artist = album.artist, others.insert(Search.fold(artist)).inserted {
                index.artists.append(Entry(.artist(nil, name: artist), artist, [], bonus: 2))
            }
            index.albums.append(Entry(.album(album), album.title ?? "", [album.artist], bonus: 1))
        }
        for (id, used) in spellings.sorted(by: { $0.key < $1.key }) {
            let name = names[id]!
            index.artists.append(
                Entry(.artist(id, name: name), name, used.subtracting([name]).sorted(), bonus: 2))
        }
        index.tracks = tracks.map {
            Entry(
                .track($0), $0.title ?? ($0.path as NSString).lastPathComponent,
                [$0.artist, $0.album], bonus: 0)
        }
        return index
    }
}

enum Search {
    /// Shown per kind.
    static let limit = 50

    /// Ignores case, accents, punctuation and extra spaces.
    static func fold(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        // Names such as "!!!" are all punctuation.
        return words.isEmpty ? folded.split(whereSeparator: \.isWhitespace).joined(separator: " ") : words
    }

    @concurrent
    static func run(
        _ text: String, usesRegex: Bool, in index: SearchIndex, choices: [SearchChoice]
    ) async throws -> SearchResults {
        let query = fold(text)
        guard !text.allSatisfy(\.isWhitespace) else { return SearchResults() }
        let matcher = usesRegex ? try Matcher(regex: text) : Matcher(query)

        // What was picked for this search, or for a shorter or longer form of it, comes first.
        var remembered: [String: Int] = [:]
        for choice in choices
        where choice.query.hasPrefix(query) || query.hasPrefix(choice.query) {
            remembered[choice.item, default: 0] += choice.count * (choice.query == query ? 1_000 : 1)
        }
        func best(_ entries: [SearchIndex.Entry]) throws -> [Scored] {
            var found: [Scored] = []
            for entry in entries {
                try Task.checkCancellation()
                guard let score = matcher.score(entry) else { continue }
                found.append(
                    Scored(
                        hit: entry.hit,
                        memory: remembered.isEmpty ? 0 : remembered[entry.hit.key] ?? 0,
                        score: score + entry.bonus, name: entry.name))
            }
            return Array(found.sorted().prefix(limit))
        }
        let (artists, albums, tracks) = (
            try best(index.artists), try best(index.albums), try best(index.tracks)
        )
        var results = SearchResults()
        results.top = [artists, albums, tracks].compactMap(\.first).min()?.hit
        results.artists = artists.map(\.hit)
        results.albums = albums.map(\.hit)
        results.tracks = tracks.map(\.hit)
        return results
    }

    /// Smaller sorts first: remembered, then the stricter match, then by name.
    private struct Scored: Comparable {
        var hit: SearchHit
        var memory: Int
        var score: Int
        var name: String
        static func < (a: Scored, b: Scored) -> Bool {
            if a.memory != b.memory { return a.memory > b.memory }
            if a.score != b.score { return a.score > b.score }
            return a.name < b.name
        }
        static func == (a: Scored, b: Scored) -> Bool { !(a < b) && !(b < a) }
    }

    private struct Matcher {
        private var query: [UInt8] = []
        private var words: [[UInt8]] = []
        private var regex: Regex<AnyRegexOutput>?

        init(_ query: String) {
            self.query = Array((" " + query).utf8)
            words = query.split(separator: " ").map { Array((" " + $0).utf8) }
        }

        /// SRCH-003: Apple's syntax, ignoring case.
        init(regex pattern: String) throws {
            do {
                regex = try Regex(pattern).ignoresCase()
            } catch {
                throw SearchError(message: "This is not a valid regular expression.")
            }
        }

        /// Nil unless everything asked for is found in the name or the other fields.
        func score(_ entry: SearchIndex.Entry) -> Int? {
            if let regex {
                if entry.name.contains(regex) { return 60 }
                return entry.others.contains { $0.contains(regex) } ? 20 : nil
            }
            let name = entry.foldedName
            if name == query { return 100 }
            if name.starts(with: query) { return 80 }
            if words.allSatisfy({ contains(name, $0[...]) }) { return 60 }
            if contains(name, query.dropFirst()) { return 40 }
            if words.allSatisfy({ contains(entry.foldedAll, $0[...]) }) { return 20 }
            return nil
        }

        private func contains(_ text: [UInt8], _ part: ArraySlice<UInt8>) -> Bool {
            text.withUnsafeBytes { text in
                part.withUnsafeBytes { part in
                    memmem(text.baseAddress!, text.count, part.baseAddress!, part.count) != nil
                }
            }
        }
    }
}

/// KEY-001: the closest match for what was typed, among names in display order.
public func closestMatch(_ typed: String, in names: [String]) -> Int? {
    let query = Search.fold(typed)
    guard !query.isEmpty, !names.isEmpty else { return nil }
    let folded = names.map(Search.fold)
    return folded.firstIndex { $0.hasPrefix(query) }
        ?? folded.firstIndex { $0.split(separator: " ").contains { $0.hasPrefix(query) } }
        ?? folded.firstIndex { $0 > query } ?? names.count - 1
}
