import Foundation

/// A varied order that stays the same all day and slowly changes (SRCH-021). Nothing is stored: the
/// same day always gives the same order.
struct SuggestedOrder: Sendable {
    /// The day changes at four, not in the middle of a late evening.
    static let hour = 4
    /// Days an album keeps its place.
    static let period = 7

    let day: Int
    /// When the day began. What is played later counts from the next day.
    let start: Date
    /// When albums were last heard before that.
    var heard: [Int64: Date] = [:]

    init(now: Date, calendar: Calendar = .current) {
        let shifted = calendar.date(byAdding: .hour, value: -Self.hour, to: now) ?? now
        let midnight = calendar.startOfDay(for: shifted)
        let first = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        day = calendar.dateComponents([.day], from: first, to: midnight).day ?? 0
        start = calendar.date(bySettingHour: Self.hour, minute: 0, second: 0, of: midnight) ?? midnight
    }

    /// Lower comes first. A higher weight makes a low number more likely.
    func place(of album: LibraryAlbum) -> Double { place(album.id, 1, weight(album)) }
    func place(of track: LibraryTrack, on album: LibraryAlbum?) -> Double {
        place(track.id, 2, album.map(weight) ?? 1)
    }

    /// How often an album should be near the top. 1 when nothing is known about it.
    func weight(_ album: LibraryAlbum) -> Double {
        let stars: [Double] = [0.25, 0.5, 1, 1.5, 2]
        let rating = album.rating.map { stars[min(max($0, 1), 5) - 1] } ?? 1
        return rating * (album.isFavorite ? 1.5 : 1) * freshness(heard[album.id])
    }

    private func freshness(_ date: Date?) -> Double {
        guard let date else { return 1 }
        let days = max(0, start.timeIntervalSince(date) / 86_400)
        // From a quarter just after listening to 1 after a month, and slowly to 1.5 after a year.
        return days < 30 ? 0.25 + 0.75 * days / 30 : min(1.5, 1 + 0.5 * (days - 30) / 335)
    }

    /// A random number that is drawn again once a week, on the item's own day of the week.
    private func place(_ id: Int64, _ kind: UInt64, _ weight: Double) -> Double {
        let seed = Self.mixed(UInt64(bitPattern: id) &* 4 &+ kind)
        let turn = (day + Int(seed % UInt64(Self.period))) / Self.period
        let bits = Self.mixed(seed ^ Self.mixed(UInt64(bitPattern: Int64(turn))))
        let random = (Double(bits >> 11) + 1) / Double(1 << 53)
        // Efraimidis and Spirakis: this draws in the order of the weights.
        return -log(random) / weight
    }

    /// SplitMix64
    private static func mixed(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Keeps the same artist from coming again within four places, if others are near enough to take
    /// the place. Only the first `limit` are needed.
    static func spread<T>(_ items: [T], limit: Int, artist: (T) -> String?) -> [T] {
        var waiting = items.map { ($0, artist($0)) }[...]
        var skipped: [(T, String?)] = []
        var result: [T] = []
        var latest: [String?] = []
        while result.count < limit, !(skipped.isEmpty && waiting.isEmpty) {
            func fits(_ item: (T, String?)) -> Bool { item.1 == nil || !latest.contains(item.1) }
            let next: (T, String?)
            if let index = skipped.firstIndex(where: fits) {
                next = skipped.remove(at: index)
            } else {
                while let item = waiting.first, !fits(item), skipped.count < 50 {
                    skipped.append(item)
                    waiting.removeFirst()
                }
                if let item = waiting.first, fits(item) || skipped.isEmpty {
                    next = item
                    waiting.removeFirst()
                } else {
                    next = skipped.removeFirst()
                }
            }
            result.append(next.0)
            latest = (latest + [next.1]).suffix(3)
        }
        return result
    }
}

/// How a search is written, without looking at what it finds.
public struct SearchOutline {
    /// The names after `saved:`.
    var names: [(name: String, range: Range<String.Index>)] = []
    var sorts: [(value: String, range: Range<String.Index>)] = []
    var hasWords = false
    var hasOperators = false

    init(_ text: String) {
        var query = SearchQuery()
        query.outline = self
        try? query.parse(text)
        self = query.outline ?? self
    }

    static let suggested = "sort:" + SearchField.suggested.rawValue

    /// Whether the search has a varied order (SRCH-021).
    public static func isVaried(_ text: String) -> Bool {
        SearchOutline(text).sorts.last?.value == SearchField.suggested.rawValue
    }

    /// Varies the order, instead of any other, or takes that away.
    public static func setVaried(_ isVaried: Bool, _ text: String) -> String {
        var result = text
        for sort in SearchOutline(text).sorts.reversed() {
            let after = text[sort.range.upperBound...].prefix(while: \.isWhitespace)
            result.removeSubrange(sort.range.lowerBound..<after.endIndex)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return isVaried ? [result, suggested].filter { !$0.isEmpty }.joined(separator: " ") : result
    }

    /// A search for nothing but values has no order of its own. One that includes a saved search may
    /// get its order from there.
    public static func suitsVarying(_ text: String) -> Bool {
        let outline = SearchOutline(text)
        return outline.hasOperators && !outline.hasWords && outline.sorts.isEmpty && outline.names.isEmpty
    }
}
