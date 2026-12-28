import Foundation

/// What a search can ask for. The names are the operators, the same in every language (SRCH-011).
public enum SearchField: String, CaseIterable, Sendable {
    case artist, album, title, genre, year, format
    case rating, favorite, language, played, added
    case bpm, length, dynamics, range, il, attenuation, bass, brightness, hardness, busyness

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
        case .bpm, .dynamics, .range, .il, .attenuation, .bass, .brightness, .hardness, .busyness: true
        default: false
        }
    }
    /// The direction of `sort` when none is given (SRCH-018). Nil if the field cannot be sorted by.
    var sortsUpwards: Bool? {
        switch self {
        case .artist, .album, .title, .bpm, .length, .il, .played, .added: true
        case .year, .rating, .dynamics, .range, .attenuation, .bass, .brightness, .hardness, .busyness: false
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
        /// Numbers, and ages in days.
        case number(Limits)
        /// The value is known to be missing, such as `played:never`.
        case none
        case flag(Bool)
    }
    struct Limits {
        var from = -Double.infinity
        var to = Double.infinity
        var includesEnds = true
        /// Asks for one number, so decimals do not matter.
        var isExact = false

        func contains(_ value: Double) -> Bool {
            let value = isExact ? value.rounded() : value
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

    var words: [Words] = []
    var terms: [Term] = []
    var sort: (field: SearchField, isUpwards: Bool)?
    var kind: SearchKind?

    /// Plain words together, for ranking.
    var plainText: String {
        words.compactMap {
            if case .text(let text) = $0.value, !$0.isExcluded, !$0.isPhrase { text } else { nil }
        }.joined(separator: " ")
    }
    var needsMeasurements: Bool { terms.contains { $0.field.isMeasured } || sort?.field.isMeasured == true }
    /// Numbers to show beside what is found.
    var shownFields: [SearchField] {
        var fields: [SearchField] = []
        for field in terms.filter({ !$0.isExcluded }).map(\.field) + [sort?.field].compactMap(\.self)
        where field.content == .number && !fields.contains(field) { fields.append(field) }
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

    /// What the user has not finished typing, such as `genre:`, is left out.
    init(_ text: String) throws {
        try parse(text)
        // Loose signs, as in "this & that", are no words, unless they are all there is ("!!!").
        let isSign = { (word: Words) in
            if case .text(let text) = word.value { !word.isPhrase && !text.contains { $0.isLetter || $0.isNumber } } else { false }
        }
        if !terms.isEmpty || sort != nil || kind != nil || !words.allSatisfy(isSign) { words.removeAll(where: isSign) }
    }

    private mutating func parse(_ text: String) throws {
        var rest = Substring(text)
        while true {
            rest = rest.drop(while: \.isWhitespace)
            guard !rest.isEmpty else { return }
            var isExcluded = false
            if rest.first == "-", let next = rest.dropFirst().first, !next.isWhitespace {
                isExcluded = true
                rest.removeFirst()
            }
            if let colon = rest.firstIndex(where: { !$0.isASCII || !$0.isLetter }), rest[colon] == ":" {
                let name = rest[..<colon].lowercased()
                let isKnown = SearchField(rawValue: name) != nil || name == "sort" || name == "kind"
                if isKnown {
                    rest = rest[rest.index(after: colon)...]
                    try add(name, Self.values(&rest), isExcluded)
                    continue
                }
            }
            if let part = Self.part(&rest, endsAtComma: false) {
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

    private static func values(_ rest: inout Substring) -> [Part] {
        var parts: [Part] = []
        while true {
            if let part = part(&rest, endsAtComma: true) { parts.append(part) }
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
            guard pieces.count <= 2, "asc".hasPrefix(direction) || "desc".hasPrefix(direction) else {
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

    private static func limits(_ text: String, _ field: SearchField) throws -> Limits? {
        func number(_ text: Substring) throws -> Double {
            var text = text
            // Loudness is written without its minus (SRCH-016), but it does no harm.
            if field == .il, text.first == "-" { text.removeFirst() }
            var factor = 1.0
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
        if let sign = text.first, sign == ">" || sign == "<" {
            let rest = text.dropFirst()
            guard !rest.isEmpty else { return nil }
            let value = try number(rest)
            return sign == ">"
                ? Limits(from: value, includesEnds: false) : Limits(to: value, includesEnds: false)
        }
        if let dash = text.dropFirst().firstIndex(of: "-") {
            let (low, high) = (text[..<dash], text[text.index(after: dash)...])
            let from = try number(low)
            guard !high.isEmpty else { return Limits(from: from) }
            let to = try number(high)
            return Limits(from: min(from, to), to: max(from, to))
        }
        let value = try number(text[...])
        // An age such as `added:30d` means within that time.
        if field.content == .age { return Limits(to: value) }
        return Limits(from: value, to: value, isExact: value == value.rounded())
    }
}
