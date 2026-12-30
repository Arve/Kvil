import Foundation

public enum SearchHit: Equatable, Sendable, Identifiable {
    /// Without an ID if there is only a name, such as "Various Artists".
    case artist(Int64?, name: String)
    case album(LibraryAlbum)
    case track(LibraryTrack)
    /// Only when the search asks for genres (SRCH-019).
    case genre(String)

    public var id: String {
        switch self {
        case .artist(let id?, _): "artist:#\(id)"
        // Only case is ignored, as when genres are gathered. "Hip Hop" and "Hip-Hop" are two results.
        case .genre(let name): "genre:" + name.lowercased()
        default: key
        }
    }
    /// Identifies the hit in the search history. For artists that is the name, as people type it.
    var key: String {
        switch self {
        case .artist(_, let name): "artist:" + Search.fold(name)
        case .album(let album): "album:\(album.id)"
        case .track(let track): "track:\(track.id)"
        case .genre(let name): "genre:" + Search.fold(name)
        }
    }
}

public struct SearchResults: Equatable, Sendable {
    /// The best hit of any kind. Nil if nothing makes one better than another: without words to look
    /// for, and when the user has chosen the order or the kind.
    public var top: SearchHit?
    public var artists: [SearchHit] = []
    public var albums: [SearchHit] = []
    public var tracks: [SearchHit] = []
    public var genres: [SearchHit] = []
    /// How many there are of each kind, also those past the limit.
    public var counts: [SearchKind: Int] = [:]
    public var kind: SearchKind?
    public var isSorted = false
    /// What was searched for or sorted by, in numbers, and the values of what was found, by its ID.
    public var fields: [SearchField] = []
    public var values: [String: [Double?]] = [:]
    /// Albums that match in all they are known by, but lack something the search asks for.
    public var unknownAlbums = 0
    public var unknownFields: [SearchField] = []

    public var isEmpty: Bool { SearchKind.allCases.allSatisfy { self[$0].isEmpty } }
    public subscript(kind: SearchKind) -> [SearchHit] {
        switch kind {
        case .artist: artists
        case .album: albums
        case .track: tracks
        case .genre: genres
        }
    }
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
            // The mark between names keeps a phrase from matching across them.
            foldedAll = foldedName + self.others.flatMap { ("| " + Search.fold($0)).utf8 }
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

    /// Shown when the search asks for one kind.
    static let kindLimit = 1_000

    /// `target` is the loudness that Kvil turns albums down to, for `attenuation`. `isLimited` is false
    /// for everything that is found, and not only what is shown.
    @concurrent
    static func run(
        _ text: String, usesRegex: Bool = false, in index: SearchIndex, choices: [SearchChoice],
        measurements: [Int64: TrackMeasurements] = [:], target: Double = -16, now: Date = .now,
        saved: [SavedSearch] = [], suggested: SuggestedOrder? = nil, isLimited: Bool = true
    ) async throws -> SearchResults {
        guard !text.allSatisfy(\.isWhitespace) else { return SearchResults() }
        var query = SearchQuery()
        if usesRegex {
            query.words = [.init(value: try SearchQuery.regex(text))]
        } else {
            query = try SearchQuery(text, saved: saved)
        }
        guard !query.words.isEmpty || query.hasConditions || query.kind != nil || query.sort != nil else {
            return SearchResults()
        }
        return try SearchRun(
            query: query, text: fold(text), index: index, choices: choices, measurements: measurements,
            target: target, now: now,
            suggested: query.sort?.field == .suggested ? suggested ?? SuggestedOrder(now: now) : nil
        ).results(isLimited: isLimited)
    }

    static func contains(_ text: [UInt8], _ part: ArraySlice<UInt8>) -> Bool {
        text.withUnsafeBytes { text in
            part.withUnsafeBytes { part in
                part.isEmpty || !text.isEmpty
                    && memmem(text.baseAddress!, text.count, part.baseAddress!, part.count) != nil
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
