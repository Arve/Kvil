import Foundation

/// What a search can ask for. The names are the operators, the same in every language (SRCH-011).
public enum SearchField: String, CaseIterable, Sendable {
    case artist, album, title, genre, year, format
    case rating, favorite, language, played, added
    case bpm, length, dynamics, range, il, peak, attenuation, bass, brightness, hardness, busyness
    /// Only an order (SRCH-021).
    case suggested

    enum Content { case text, number, age, flag }
    var content: Content {
        switch self {
        case .artist, .album, .title, .genre, .format, .language: .text
        case .favorite: .flag
        case .played, .added: .age
        default: .number
        }
    }
    /// Belongs to single tracks, so an album matches when half of them do (SRCH-013).
    var isOfTracks: Bool {
        switch self {
        case .title, .format, .length, .bpm, .range, .bass, .brightness, .hardness, .busyness: true
        default: false
        }
    }
    /// Found by the full pass.
    var isMeasured: Bool {
        switch self {
        case .bpm, .dynamics, .range, .il, .peak, .attenuation, .bass, .brightness, .hardness, .busyness: true
        default: false
        }
    }
    /// The direction of `sort` when none is given (SRCH-018). Nil if the field cannot be sorted by.
    var sortsUpwards: Bool? {
        switch self {
        case .artist, .album, .title, .bpm, .length, .il, .played, .added, .suggested: true
        case .year, .rating, .dynamics, .range, .peak, .attenuation, .bass, .brightness, .hardness, .busyness: false
        case .genre, .format, .favorite, .language: nil
        }
    }
}

public enum SearchKind: String, CaseIterable, Sendable { case artist, album, track, genre }

/// A search, taken apart (`Specs/SEARCH.md`).
struct SearchQuery {
    enum Value {
        case text(String)
        case regex(Regex<AnyRegexOutput>)
        /// Numbers, ages in days, and lengths in seconds.
        case number(Limits)
        /// The value is known to be missing, such as `played:never`.
        case none
        case flag(Bool)
    }
    struct Limits {
        var from = -Double.infinity
        var to = Double.infinity
        var includesEnds = true
        /// Asks for one number, so what is finer than this does not matter.
        var step: Double?

        func contains(_ value: Double) -> Bool {
            let value = step.map { (value / $0).rounded() * $0 } ?? value
            return includesEnds ? value >= from && value <= to : value > from && value < to
        }
    }
    struct Term {
        var field: SearchField
        var isExcluded = false
        /// Any of these.
        var values: [Value]
    }
    /// Text for the names of what is found.
    struct Words {
        var isExcluded = false
        var isPhrase = false
        var value: Value
    }

    /// Saved searches that are judged by themselves: any of them, or none if excluded.
    struct Group {
        var isExcluded = false
        var queries: [SearchQuery]
    }

    var words: [Words] = []
    var groups: [Group] = []
    var terms: [Term] = []
    var sort: (field: SearchField, isUpwards: Bool)?
    var kind: SearchKind?
    /// Set to learn only how a text is written.
    var outline: SearchOutline?
    private var saved: [SavedSearch] = []
    private var inside: Set<String> = []
    private var included: [SearchQuery] = []

    /// Whether something decides which albums fit, apart from words.
    var hasConditions: Bool { !terms.isEmpty || !groups.isEmpty }

    /// Plain words together, for ranking.
    var plainText: String {
        words.compactMap {
            if case .text(let text) = $0.value, !$0.isExcluded, !$0.isPhrase { text } else { nil }
        }.joined(separator: " ")
    }
    var needsMeasurements: Bool {
        terms.contains { $0.field.isMeasured } || sort?.field.isMeasured == true
            || groups.contains { $0.queries.contains(where: \.needsMeasurements) }
    }
    /// Numbers to show beside what is found.
    var shownFields: [SearchField] {
        var fields: [SearchField] = []
        for field in terms.filter({ !$0.isExcluded }).map(\.field) + [sort?.field].compactMap(\.self)
        where field.content == .number && field != .suggested && !fields.contains(field) { fields.append(field) }
        return fields
    }

    static let misunderstood = SearchError(message: "Kvil does not understand a value in this search.")

    /// SRCH-003: Swift's syntax, ignoring case.
    static func regex(_ pattern: String) throws -> Value {
        do {
            return .regex(try Regex(pattern).ignoresCase())
        } catch {
            throw SearchError(message: "This is not a valid regular expression.")
        }
    }

    init() {}

    /// What the user has not finished typing, such as `genre:`, is left out. `inside` has the folded
    /// names of the saved searches that this text comes from.
    init(_ text: String, saved: [SavedSearch] = [], inside: Set<String> = []) throws {
        (self.saved, self.inside) = (saved, inside)
        try parse(text)
        // Loose signs, as in "this & that", are no words, unless they are all there is ("!!!").
        let isSign = { (word: Words) in
            if case .text(let text) = word.value { !word.isPhrase && !text.contains { $0.isLetter || $0.isNumber } } else { false }
        }
        if hasConditions || !included.isEmpty || sort != nil || kind != nil || !words.allSatisfy(isSign) { words.removeAll(where: isSign) }
        merge()
    }

    mutating func parse(_ text: String) throws {
        var rest = Substring(text)
        while true {
            rest = rest.drop(while: \.isWhitespace)
            guard !rest.isEmpty else { return }
            let start = rest.startIndex
            var isExcluded = false
            if rest.first == "-", let next = rest.dropFirst().first, !next.isWhitespace {
                isExcluded = true
                rest.removeFirst()
            }
            if let colon = rest.firstIndex(where: { !$0.isASCII || !$0.isLetter }), rest[colon] == ":" {
                let name = rest[..<colon].lowercased()
                let isKnown = SearchField(rawValue: name).map { $0 != .suggested } ?? ["sort", "kind", "saved"].contains(name)
                if isKnown {
                    rest = rest[rest.index(after: colon)...]
                    let values = Self.values(&rest)
                    if name == "saved" {
                        try include(values, isExcluded)
                    } else if outline != nil {
                        if name == "sort" {
                            if case .plain(let value)? = values.first?.part {
                                outline?.sorts.append((value.lowercased(), start..<rest.startIndex))
                            }
                        } else if !values.isEmpty {
                            outline?.hasOperators = true
                        }
                    } else {
                        try add(name, values.map(\.part), isExcluded)
                    }
                    continue
                }
            }
            if let part = Self.part(&rest, endsAtComma: false) {
                if outline != nil {
                    outline?.hasWords = true
                    continue
                }
                switch part {
                case .plain(let text):
                    let folded = Search.fold(text)
                    if !folded.isEmpty { words.append(Words(isExcluded: isExcluded, value: .text(folded))) }
                case .quoted(let text):
                    let folded = Search.fold(text)
                    if !folded.isEmpty {
                        words.append(Words(isExcluded: isExcluded, isPhrase: true, value: .text(folded)))
                    }
                case .regex(let pattern):
                    words.append(Words(isExcluded: isExcluded, value: try Self.regex(pattern)))
                }
            }
        }
    }

    private enum Part {
        case plain(String)
        case quoted(String)
        case regex(String)
    }

    private static func values(_ rest: inout Substring) -> [(part: Part, range: Range<String.Index>)] {
        var parts: [(Part, Range<String.Index>)] = []
        while true {
            let start = rest.startIndex
            if let part = part(&rest, endsAtComma: true) { parts.append((part, start..<rest.startIndex)) }
            guard rest.first == "," else { return parts }
            rest.removeFirst()
        }
    }

    /// Nil if nothing is there.
    private static func part(_ rest: inout Substring, endsAtComma: Bool) -> Part? {
        func isEnd(_ character: Character) -> Bool {
            character.isWhitespace || (endsAtComma && character == ",")
        }
        guard let first = rest.first, !isEnd(first) else { return nil }
        if first == "\"" || first == "“" {
            let inside = rest.dropFirst()
            // A missing end is still being typed.
            let end = inside.firstIndex { $0 == "\"" || $0 == "”" } ?? inside.endIndex
            rest = end < inside.endIndex ? inside[inside.index(after: end)...] : inside[end...]
            return .quoted(String(inside[..<end]))
        }
        if first == "/" {
            let inside = rest.dropFirst()
            let end = inside.indices.first { index in
                guard inside[index] == "/" else { return false }
                let next = inside.index(after: index)
                return next == inside.endIndex || isEnd(inside[next])
            }
            if let end, end > inside.startIndex {
                rest = inside[inside.index(after: end)...]
                return .regex(String(inside[..<end]))
            }
        }
        let end = rest.firstIndex(where: isEnd) ?? rest.endIndex
        defer { rest = rest[end...] }
        return .plain(String(rest[..<end]))
    }

    /// SRCH-020. One saved search counts as if it were written here in brackets.
    private mutating func include(
        _ parts: [(part: Part, range: Range<String.Index>)], _ isExcluded: Bool
    ) throws {
        var queries: [SearchQuery] = []
        for (part, range) in parts {
            let name: String
            switch part {
            case .plain(let text), .quoted(let text): name = Search.fold(text)
            case .regex: throw Self.misunderstood
            }
            guard !name.isEmpty else { continue }
            if outline != nil {
                outline?.names.append((name, range))
                continue
            }
            guard let search = saved.first(where: { Search.fold($0.name) == name }) else {
                if saved.contains(where: { Search.fold($0.name).hasPrefix(name) }) { continue }
                throw Self.unknownName
            }
            guard !inside.contains(name) else { throw Self.usesItself }
            queries.append(try SearchQuery(search.text, saved: saved, inside: inside.union([name])))
        }
        if !isExcluded, queries.count == 1 {
            included.append(queries[0])
        } else if !queries.isEmpty {
            groups.append(Group(isExcluded: isExcluded, queries: queries))
        }
    }

    private mutating func merge() {
        let isAlone = included.count == 1 && !groups.contains { !$0.isExcluded }
        for query in included {
            words += query.words
            terms += query.terms
            groups += query.groups
            // With several, none of them decides.
            if isAlone { (sort, kind) = (sort ?? query.sort, kind ?? query.kind) }
        }
        included = []
    }

    private mutating func add(_ name: String, _ parts: [Part], _ isExcluded: Bool) throws {
        let texts = parts.compactMap { if case .plain(let text) = $0, !text.isEmpty { text.lowercased() } else { nil } }
        switch name {
        case "sort":
            guard let text = texts.first else { return }
            let pieces = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard let field = SearchField(rawValue: pieces[0]), let usual = field.sortsUpwards else {
                let isBeginning = SearchField.allCases.contains {
                    $0.sortsUpwards != nil && $0.rawValue.hasPrefix(pieces[0])
                }
                if isBeginning && pieces.count == 1 { return }
                throw Self.misunderstood
            }
            let direction = pieces.count > 1 ? pieces[1] : ""
            guard pieces.count <= (field == .suggested ? 1 : 2), "asc".hasPrefix(direction) || "desc".hasPrefix(direction) else {
                throw Self.misunderstood
            }
            sort = (field, direction == "asc" ? true : direction == "desc" ? false : usual)
        case "kind":
            guard let text = texts.first else { return }
            if let kind = SearchKind(rawValue: text) {
                self.kind = kind
            } else if !SearchKind.allCases.contains(where: { $0.rawValue.hasPrefix(text) }) {
                throw Self.misunderstood
            }
        default:
            guard let field = SearchField(rawValue: name) else { return }
            let values = try parts.compactMap { try Self.value($0, field) }
            if !values.isEmpty { terms.append(Term(field: field, isExcluded: isExcluded, values: values)) }
        }
    }

    private static func value(_ part: Part, _ field: SearchField) throws -> Value? {
        switch part {
        case .regex(let pattern):
            guard field.content == .text else { throw misunderstood }
            return try regex(pattern)
        case .plain(let text), .quoted(let text):
            let text = text.lowercased()
            guard !text.isEmpty else { return nil }
            switch field.content {
            case .text:
                let folded = Search.fold(text)
                return folded.isEmpty ? nil : .text(folded)
            case .flag:
                if "yes".hasPrefix(text) { return .flag(true) }
                if "no".hasPrefix(text) { return .flag(false) }
                throw misunderstood
            case .number, .age:
                if (field == .rating && text == "none") || (field == .played && text == "never") { return Value.none }
                // While typing "none" and "never".
                if (field == .rating && "none".hasPrefix(text)) || (field == .played && "never".hasPrefix(text)) {
                    return nil
                }
                return try limits(text, field).map { .number($0) }
            }
        }
    }

    private static func limits(_ typed: String, _ field: SearchField) throws -> Limits? {
        var text = typed
        // The minus of a number that is still being typed: `-`, `>-` or `-3--`.
        if field == .peak, text.last == "-", ["", ">", "<", "=", "-"].contains(text.dropLast().suffix(1)) { text.removeLast() }
        // An equals sign alone may become `=>`.
        guard !text.isEmpty, text != "=" else { return nil }
        func number(_ text: Substring) throws -> Double {
            var text = text
            // Loudness is written without its minus (SRCH-016), but it does no harm.
            if field == .il, text.first == "-" { text.removeFirst() }
            var factor = 1.0
            // A true peak can be on either side of 0.
            if field == .peak, text.first == "-" {
                factor = -1
                text.removeFirst()
            }
            if field.content == .age, let unit = text.last, !unit.isNumber {
                guard let days = ["d": 1.0, "w": 7, "m": 30.44, "y": 365.25][unit] else { throw misunderstood }
                factor = days
                text.removeLast()
            }
            guard text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let value = Double(text) else {
                throw misunderstood
            }
            return value * factor
        }
        let signs = text.prefix { "<>=".contains($0) }
        if !signs.isEmpty {
            // Both orders, because people write both.
            guard let sign = signs.first(where: { $0 != "=" }), [">", "<", ">=", "<=", "=>", "=<"].contains(signs)
            else { throw misunderstood }
            let includesEnds = signs.count == 2
            let rest = text.dropFirst(signs.count)
            guard !rest.isEmpty else { return nil }
            let value = try field == .length ? length(rest).seconds : number(rest)
            return sign == ">"
                ? Limits(from: value, includesEnds: includesEnds) : Limits(to: value, includesEnds: includesEnds)
        }
        if let dash = text.dropFirst().firstIndex(of: "-") {
            let (low, high) = (text[..<dash], text[text.index(after: dash)...])
            // In `3-5m`, the unit is for both.
            let from = try field == .length ? length(low, unit(high) ?? "m").seconds : number(low)
            guard !high.isEmpty else { return Limits(from: from) }
            let to = try field == .length ? length(high, unit(low) ?? "m").seconds : number(high)
            return Limits(from: min(from, to), to: max(from, to))
        }
        if field == .length {
            let (seconds, step) = try length(text[...])
            return Limits(from: seconds, to: seconds, step: step)
        }
        let value = try number(text[...])
        // An age such as `added:30d` means within that time.
        if field.content == .age { return Limits(to: value) }
        return Limits(from: value, to: value, step: value == value.rounded() ? 1 : nil)
    }

    private static func unit(_ text: Substring) -> Character? { text.first { "hms".contains($0) } }

    /// `45s`, `4m`, `1h`, `4m30s`, `4:30` or `1:02:03`. `usual` is the unit of a number without one.
    /// The step is a second or a minute, whichever the text is written in.
    private static func length(_ text: Substring, _ usual: Character = "m") throws -> (seconds: Double, step: Double) {
        func number(_ text: Substring) throws -> Double {
            guard text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let value = Double(text) else {
                throw misunderstood
            }
            return value
        }
        if text.contains(":") {
            var parts = text.split(separator: ":", omittingEmptySubsequences: false)
            if parts.last?.isEmpty == true { parts[parts.count - 1] = "0" }  // Still being typed.
            guard (2...3).contains(parts.count), !text.contains(".") else { throw misunderstood }
            let values = try parts.map(number)
            guard values.dropFirst().allSatisfy({ $0 < 60 }) else { throw misunderstood }
            return (values.reduce(0) { $0 * 60 + $1 }, 1)
        }
        let units: [Character] = ["h", "m", "s"], sizes = [3_600.0, 60, 1]
        var (rest, seconds, last) = (text, 0.0, nil as Int?)
        repeat {
            let digits = rest.prefix { !units.contains($0) }
            let value = try number(digits)
            rest = rest.dropFirst(digits.count)
            // In `4m30`, the seconds are still being typed.
            let unit = rest.popFirst().flatMap(units.firstIndex) ?? last.map { $0 + 1 } ?? units.firstIndex(of: usual)!
            guard unit < units.count, unit > last ?? -1 else { throw misunderstood }
            seconds += value * sizes[unit]
            last = unit
        } while !rest.isEmpty
        return (seconds, last == 2 || text.contains(".") ? 1 : 60)
    }
}
