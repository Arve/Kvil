import Foundation

/// One search in the index.
final class SearchRun {
    /// What a search asks of an album or a track, made ready.
    private struct Filter {
        let plain: PlainMatcher?
        /// Phrases, regular expressions and what is excluded. Most searches have none.
        let otherWords: [SearchQuery.Words]
        let terms: [SearchQuery.Term]
        let albumTerms: [SearchQuery.Term]
        let trackTerms: [SearchQuery.Term]
        /// Each leaves out the albums that it would find without its minus.
        let excludedTrackTerms: [SearchQuery.Term]
        /// Saved searches: any of these.
        let groups: [(isExcluded: Bool, filters: [Filter])]

        init(_ query: SearchQuery) {
            let plainText = query.plainText
            plain = plainText.isEmpty ? nil : PlainMatcher(plainText)
            otherWords = query.words.filter { $0.isPhrase || $0.isExcluded || $0.isRegex }
            terms = query.terms
            albumTerms = terms.filter { !$0.field.isOfTracks }
            trackTerms = terms.filter { $0.field.isOfTracks && !$0.isExcluded }
            excludedTrackTerms = terms.filter { $0.field.isOfTracks && $0.isExcluded }.map {
                var term = $0
                term.isExcluded = false
                return term
            }
            groups = query.groups.map { ($0.isExcluded, $0.queries.map(Filter.init)) }
        }
    }

    private let query: SearchQuery
    private let filter: Filter
    private let index: SearchIndex
    private let measurements: [Int64: TrackMeasurements]
    private let target: Double
    private let now: Date
    /// Only when the search asks for it, because the calendar takes time.
    private let suggested: SuggestedOrder?

    /// What was picked for this search, or for a shorter or longer form of it.
    private var remembered: [String: Int] = [:]

    private var albums: [Int64: LibraryAlbum] = [:]
    private var tracks: [Int64: [SearchIndex.Entry]] = [:]
    private var folded: [String: [UInt8]] = [:]
    private var languageNames: [String: [String]] = [:]
    /// Every spelling of an artist, by its ID.
    private var spellings: [Int64: [String]] = [:]

    init(
        query: SearchQuery, text: String, index: SearchIndex, choices: [SearchChoice],
        measurements: [Int64: TrackMeasurements], target: Double, now: Date,
        suggested: SuggestedOrder?
    ) {
        (self.query, self.index, self.measurements) = (query, index, measurements)
        (self.target, self.now, self.suggested) = (target, now, suggested)
        filter = Filter(query)
        for choice in choices where choice.query.hasPrefix(text) || text.hasPrefix(choice.query) {
            remembered[choice.item, default: 0] += choice.count * (choice.query == text ? 1_000 : 1)
        }
        guard query.hasConditions || query.sort != nil || query.kind != nil else { return }
        for entry in index.artists {
            if case .artist(let id?, _) = entry.hit { spellings[id] = [entry.name] + entry.others }
        }
        for entry in index.albums { if case .album(let album) = entry.hit { albums[album.id] = album } }
        for entry in index.tracks {
            if case .track(let track) = entry.hit, let album = track.albumID { tracks[album, default: []].append(entry) }
        }
    }

    func results(isLimited: Bool = true) throws -> SearchResults {
        var results = SearchResults()
        (results.kind, results.isSorted, results.fields) = (query.kind, query.sort != nil, query.shownFields)

        // Albums that fit all operators, whatever they are called.
        var fitting: Set<Int64>?
        var unknown: [Int64: Set<SearchField>] = [:]
        if query.hasConditions {
            var found: Set<Int64> = []
            for entry in index.albums {
                guard case .album(let album) = entry.hit else { continue }
                try Task.checkCancellation()
                switch check(album, entry, filter) {
                case (.yes, _): found.insert(album.id)
                case (.unknown, let fields): unknown[album.id] = fields
                case (.no, _): break
                }
            }
            fitting = found
        }

        func wants(_ kind: SearchKind) -> Bool { query.kind.map { $0 == kind } ?? (kind != .genre) }
        var best: [Scored] = []
        func add(_ kind: SearchKind, _ found: [Scored]) {
            let sorted = query.sort == nil ? found.sorted() : inOrder(found, fitting)
            if let first = sorted.first { best.append(first) }
            results.counts[kind] = found.count
            let limit = !isLimited ? .max : query.kind == nil ? Search.limit : Search.kindLimit
            let hits =
                query.sort?.field == .suggested
                ? SuggestedOrder.spread(sorted.map(\.hit), limit: limit, artist: artist)
                : sorted.prefix(limit).map(\.hit)
            switch kind {
            case .artist: results.artists = hits
            case .album: results.albums = hits
            case .track: results.tracks = hits
            case .genre: results.genres = hits
            }
        }

        if wants(.artist) {
            let artists = fitting.map { ids in Set(albums.values.filter { ids.contains($0.id) }.map(ArtistKey.init)) }
            add(.artist, try matches(index.artists) { entry in
                guard let artists, case .artist(let id, let name) = entry.hit else { return true }
                return artists.contains(id.map { .id($0) } ?? .name(Search.fold(name)))
            })
        }
        if wants(.album) {
            add(.album, try matches(index.albums) { entry in
                guard let fitting, case .album(let album) = entry.hit else { return true }
                return fitting.contains(album.id)
            })
        }
        if wants(.track) {
            add(.track, try matches(index.tracks) { entry in
                guard query.hasConditions, case .track(let track) = entry.hit else { return true }
                return check(track, entry, filter) == .yes
            })
        }
        if wants(.genre) {
            var names: [String: String] = [:]
            for album in index.albums {
                guard case .album(let album) = album.hit, fitting?.contains(album.id) ?? true else { continue }
                for genre in album.genres where names[genre.lowercased()] == nil { names[genre.lowercased()] = genre }
            }
            add(.genre, try matches(names.values.map { SearchIndex.Entry(.genre($0), $0, [], bonus: 0) }) { _ in true })
        }

        if query.kind == nil, query.sort == nil, query.words.contains(where: { !$0.isExcluded }) {
            results.top = best.min()?.hit
        }
        if !unknown.isEmpty {
            let named = try matches(index.albums) { entry in
                if case .album(let album) = entry.hit { unknown[album.id] != nil } else { false }
            }
            results.unknownAlbums = named.count
            let fields = named.reduce(into: Set<SearchField>()) { fields, found in
                if case .album(let album) = found.hit { fields.formUnion(unknown[album.id] ?? []) }
            }
            results.unknownFields = SearchField.allCases.filter(fields.contains)
        }
        if !results.fields.isEmpty {
            for hit in results.albums + results.tracks {
                results.values[hit.id] = results.fields.map { number($0, of: hit) }
            }
        }
        return results
    }

    /// For spreading. Artists and genres are there once.
    private func artist(_ hit: SearchHit) -> String? {
        switch hit {
        case .album(let album): album.isCompilation ? nil : album.artistID.map(String.init) ?? album.artist
        case .track(let track): track.artist ?? track.albumID.flatMap { albums[$0]?.artist }
        case .artist, .genre: nil
        }
    }

    // MARK: - Names

    private func matches(
        _ entries: [SearchIndex.Entry], where fits: (SearchIndex.Entry) -> Bool
    ) throws -> [Scored] {
        var found: [Scored] = []
        let filter = filter
        for entry in entries {
            try Task.checkCancellation()
            guard let score = score(entry, filter), fits(entry) else { continue }
            found.append(
                Scored(
                    hit: entry.hit, memory: remembered.isEmpty ? 0 : remembered[entry.hit.key] ?? 0,
                    score: score + entry.bonus, name: entry.name))
        }
        return found
    }

    /// Nil unless every word is found in the name or the other fields.
    private func score(_ entry: SearchIndex.Entry, _ filter: Filter) -> Int? {
        var lowest = 100
        if let plain = filter.plain {
            guard let score = plain.score(entry) else { return nil }
            lowest = score
        }
        if filter.otherWords.isEmpty { return lowest }
        for word in filter.otherWords {
            let place: Int? =
                switch word.value {
                case .text(let text):
                    if Search.contains(entry.foldedName, Array((" " + text).utf8)[...]) { 60 }
                    else if Search.contains(entry.foldedAll, Array((" " + text).utf8)[...]) { 20 }
                    else { nil }
                case .regex(let regex):
                    if entry.name.contains(regex) { 60 }
                    else if entry.others.contains(where: { $0.contains(regex) }) { 20 }
                    else { nil }
                default: nil
                }
            if word.isExcluded {
                if place != nil { return nil }
            } else {
                guard let place else { return nil }
                lowest = min(lowest, place)
            }
        }
        return lowest
    }

    private enum ArtistKey: Hashable {
        case id(Int64)
        case name(String)
        init(_ album: LibraryAlbum) {
            self = album.artistID.map { .id($0) } ?? .name(Search.fold(album.artist ?? ""))
        }
    }

    // MARK: - Operators

    private enum Fit { case yes, no, unknown }

    /// A saved search among the conditions also asks for its words.
    private func check(
        _ groups: [(isExcluded: Bool, filters: [Filter])], _ unknown: inout Set<SearchField>, _ entry: SearchIndex.Entry,
        _ check: (Filter) -> (Fit, Set<SearchField>)
    ) -> Bool {
        for group in groups {
            var (isFound, lacks): (Bool, Set<SearchField>) = (false, [])
            for filter in group.filters where !isFound && score(entry, filter) != nil {
                let (fit, fields) = check(filter)
                if fit == .yes { isFound = true }
                if fit == .unknown { lacks.formUnion(fields) }
            }
            if group.isExcluded {
                if isFound { return false }
            } else if !isFound {
                if lacks.isEmpty { return false }
                unknown.formUnion(lacks)
            }
        }
        return true
    }

    private func check(
        _ album: LibraryAlbum, _ entry: SearchIndex.Entry, _ filter: Filter
    ) -> (Fit, Set<SearchField>) {
        var unknown: Set<SearchField> = []
        for term in filter.albumTerms {
            switch check(term, texts: texts(term.field, of: album), number: number(term.field, of: album)) {
            case .no: return (.no, [])
            case .unknown: unknown.insert(term.field)
            case .yes: break
            }
        }
        let tracks = tracks[album.id] ?? []
        for term in filter.excludedTrackTerms where !tracks.isEmpty {
            let count = tracks.count { if case .track(let track) = $0.hit { check(track, [term]).0 == .yes } else { false } }
            if count * 2 >= tracks.count { return (.no, []) }
        }
        if !filter.trackTerms.isEmpty {
            var (fitting, possible) = (0, 0)
            var fields: Set<SearchField> = []
            for entry in tracks {
                guard case .track(let track) = entry.hit else { continue }
                let (fit, lacks) = check(track, filter.trackTerms)
                if fit == .yes { fitting += 1 }
                if fit == .unknown {
                    possible += 1
                    fields.formUnion(lacks)
                }
            }
            if tracks.isEmpty || (fitting + possible) * 2 < tracks.count { return (.no, []) }
            if fitting * 2 < tracks.count { unknown.formUnion(fields) }
        }
        guard check(filter.groups, &unknown, entry, { check(album, entry, $0) }) else { return (.no, []) }
        return (unknown.isEmpty ? .yes : .unknown, unknown)
    }

    private func check(_ track: LibraryTrack, _ entry: SearchIndex.Entry, _ filter: Filter) -> Fit {
        let fit = check(track, filter.terms).0
        guard fit != .no, !filter.groups.isEmpty else { return fit }
        var unknown: Set<SearchField> = []
        guard check(filter.groups, &unknown, entry, { filter in
            let fit = check(track, entry, filter)
            return (fit, fit == .unknown ? Set(filter.terms.map(\.field)) : [])
        }) else { return .no }
        return unknown.isEmpty ? fit : .unknown
    }

    private func check(_ track: LibraryTrack, _ terms: [SearchQuery.Term]) -> (Fit, Set<SearchField>) {
        var unknown: Set<SearchField> = []
        for term in terms {
            switch check(term, texts: texts(term.field, of: track), number: number(term.field, of: track)) {
            case .no: return (.no, [])
            case .unknown: unknown.insert(term.field)
            case .yes: break
            }
        }
        return (unknown.isEmpty ? .yes : .unknown, unknown)
    }

    private func check(
        _ term: SearchQuery.Term, texts: @autoclosure () -> [String], number: @autoclosure () -> Double?
    ) -> Fit {
        var fit = Fit.no
        switch term.field.content {
        case .text:
            let texts = texts()
            if texts.isEmpty { fit = .unknown } else if term.values.contains(where: { matches($0, texts) }) { fit = .yes }
        case .number, .age, .flag:
            let number = number()
            for value in term.values {
                switch value {
                case .none: if number == nil { fit = .yes }
                case .flag(let flag): if (number == 1) == flag { fit = .yes }
                case .number(let limits):
                    guard let number else { continue }
                    // 0 stands for no clear beat, which is not a slow one.
                    if term.field == .bpm, number == 0, limits.from != 0 { continue }
                    if limits.contains(number) { fit = .yes }
                default: break
                }
            }
            let asksForNone = term.values.contains { if case .none = $0 { true } else { false } }
            if number == nil, fit == .no, !asksForNone { fit = .unknown }
        }
        // What is not known is not left out.
        return term.isExcluded ? (fit == .yes ? .no : .yes) : fit
    }

    private func matches(_ value: SearchQuery.Value, _ texts: [String]) -> Bool {
        switch value {
        case .text(let wanted):
            let part = Array(wanted.utf8)
            return texts.contains { Search.contains(fold($0), part[...]) }
        case .regex(let regex): return texts.contains { $0.contains(regex) }
        default: return false
        }
    }
    /// Names come again and again.
    private func fold(_ text: String) -> [UInt8] {
        if let known = folded[text] { return known }
        let new = Array(Search.fold(text).utf8)
        folded[text] = new
        return new
    }

    // MARK: - Values

    private func texts(_ field: SearchField, of album: LibraryAlbum) -> [String] {
        switch field {
        case .artist: [album.artist].compactMap(\.self) + (album.artistID.flatMap { spellings[$0] } ?? [])
        case .album, .title: [album.title].compactMap(\.self)
        case .genre: album.genres
        case .language: album.allLanguages.flatMap(names)
        default: []
        }
    }

    private func texts(_ field: SearchField, of track: LibraryTrack) -> [String] {
        let album = track.albumID.flatMap { albums[$0] }
        return switch field {
        case .artist: [track.artist].compactMap(\.self) + (album.map { texts(.artist, of: $0) } ?? [])
        case .album: [album?.title ?? track.album].compactMap(\.self)
        case .title: [track.title ?? (track.path as NSString).lastPathComponent]
        case .genre: genres(of: track, on: album)
        case .format: [track.format, track.isLossless ? "lossless" : "lossy"].compactMap(\.self)
        case .language: (track.languages.codes.isEmpty ? album?.languages.codes ?? [] : track.languages.codes).flatMap(names)
        default: []
        }
    }

    /// On an album with several genres, the track's own is the one that counts.
    private func genres(of track: LibraryTrack, on album: LibraryAlbum?) -> [String] {
        guard let album else { return [track.genre].compactMap(\.self) }
        if let own = track.genre, album.genres.contains(own) { return [own] }
        return album.genres
    }

    /// A language is found by its code, and by its name in English or the language of the interface.
    private func names(_ code: String) -> [String] {
        if let known = languageNames[code] { return known }
        var names = [code]
        if code == AlbumLanguages.instrumental { names.append("instrumental") }
        for locale in ["en", Bundle.main.preferredLocalizations.first ?? "en"] {
            if let name = Locale(identifier: locale).localizedString(forLanguageCode: code) { names.append(name) }
        }
        languageNames[code] = names
        return names
    }

    private func number(_ field: SearchField, of hit: SearchHit) -> Double? {
        switch hit {
        case .album(let album): number(field, of: album)
        case .track(let track): number(field, of: track)
        case .artist, .genre: nil
        }
    }

    private func age(_ date: Date?) -> Double? { date.map { max(0, now.timeIntervalSince($0) / 86_400) } }

    private func number(_ field: SearchField, of album: LibraryAlbum) -> Double? {
        switch field {
        case .year: return (album.originalYear ?? album.year).flatMap(Double.init)
        case .rating: return album.rating.map(Double.init)
        case .favorite: return album.isFavorite ? 1 : 0
        case .played: return age(album.lastPlayed)
        case .added: return age(album.addedAt)
        case .suggested: return suggested?.place(of: album)
        case .artist, .album, .title, .genre, .format, .language: return nil
        case .bpm, .length, .dynamics, .range, .il, .peak, .attenuation, .bass, .brightness, .hardness, .busyness: break
        }
        var values = (tracks[album.id] ?? []).compactMap { entry -> Double? in
            if case .track(let track) = entry.hit { number(field, of: track) } else { nil }
        }
        if field == .bpm, values.contains(where: { $0 > 0 }) { values.removeAll { $0 == 0 } }
        guard !values.isEmpty else { return nil }
        switch field {
        case .dynamics: return values.reduce(0, +) / Double(values.count)
        case .il: return values.min()  // The loudest track counts, as when Kvil sets the level.
        case .peak, .attenuation: return values.max()
        default: return values.sorted()[values.count / 2]
        }
    }

    private func number(_ field: SearchField, of track: LibraryTrack) -> Double? {
        let measured = measurements[track.id]
        switch field {
        case .year, .rating, .favorite, .played, .added:
            return track.albumID.flatMap { albums[$0] }.flatMap { number(field, of: $0) }
        case .suggested: return suggested?.place(of: track, on: track.albumID.flatMap { albums[$0] })
        case .length: return track.duration.map { $0.rounded() }  // As it is shown.
        case .bpm: return measured?.bpm
        case .dynamics: return measured?.dynamics
        case .range: return measured?.range
        case .il: return measured?.il
        case .peak: return measured?.peak
        case .attenuation: return measured?.il.map { max(0, -$0 - target) }
        case .bass: return measured?.bass
        case .brightness: return measured?.brightness
        case .hardness: return measured?.hardness
        case .busyness: return measured?.busyness
        case .artist, .album, .title, .genre, .format, .language: return nil
        }
    }

    // MARK: - Order

    private struct Place {
        var number: Double?
        var text: String?
        var isMissing: Bool { number == nil && text == nil }
    }

    /// SRCH-018. What lacks the value comes last in both directions.
    private func inOrder(_ found: [Scored], _ fitting: Set<Int64>?) -> [Scored] {
        guard let (field, isUpwards) = query.sort else { return found }
        // An artist or a genre has the place of the first of its albums.
        var firsts: [String: Double] = [:]
        if field.content != .text {
            for album in albums.values where fitting?.contains(album.id) ?? true {
                guard let number = sortNumber(field, .album(album)) else { continue }
                let artist = SearchHit.artist(album.artistID, name: album.artist ?? "").id
                for key in [artist] + album.genres.map({ SearchHit.genre($0).id }) {
                    firsts[key] = firsts[key].map { isUpwards ? min($0, number) : max($0, number) } ?? number
                }
            }
        }
        func place(_ found: Scored) -> Place {
            guard field.content == .text else {
                return switch found.hit {
                case .artist, .genre: Place(number: firsts[found.hit.id])
                default: Place(number: sortNumber(field, found.hit))
                }
            }
            return switch (found.hit, field) {
            case (.album(let album), .artist): Place(text: album.artist)
            case (.track(let track), .artist): Place(text: track.artist)
            case (.track(let track), .album): Place(text: track.album)
            default: Place(text: found.name.isEmpty ? nil : found.name)
            }
        }
        return found.map { (place($0), $0) }.sorted { a, b in
            if a.0.isMissing != b.0.isMissing { return b.0.isMissing }
            if let one = a.0.number, let other = b.0.number, one != other { return isUpwards ? one < other : one > other }
            if let one = a.0.text, let other = b.0.text {
                let order = one.localizedStandardCompare(other)
                if order != .orderedSame { return (order == .orderedAscending) == isUpwards }
            }
            return Self.isBefore(a.1, b.1)
        }.map(\.1)
    }

    private func sortNumber(_ field: SearchField, _ hit: SearchHit) -> Double? {
        let number = number(field, of: hit)
        return field == .bpm && number == 0 ? nil : number
    }

    /// Tracks of one album stay together, in their order.
    private static func isBefore(_ a: Scored, _ b: Scored) -> Bool {
        if case .track(let one) = a.hit, case .track(let other) = b.hit {
            let (left, right) = (one.album ?? "", other.album ?? "")
            if left != right { return left < right }
            let (first, second) = ((one.disc ?? 1, one.trackNumber ?? .max), (other.disc ?? 1, other.trackNumber ?? .max))
            if first != second { return first < second }
        }
        return a.name != b.name ? a.name < b.name : a.hit.id < b.hit.id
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

    private struct PlainMatcher {
        private let query: [UInt8]
        private let words: [[UInt8]]

        init(_ query: String) {
            self.query = Array((" " + query).utf8)
            words = query.split(separator: " ").map { Array((" " + $0).utf8) }
        }

        func score(_ entry: SearchIndex.Entry) -> Int? {
            let name = entry.foldedName
            if name == query { return 100 }
            if name.starts(with: query) { return 80 }
            if words.allSatisfy({ Search.contains(name, $0[...]) }) { return 60 }
            if Search.contains(name, query.dropFirst()) { return 40 }
            if words.allSatisfy({ Search.contains(entry.foldedAll, $0[...]) }) { return 20 }
            return nil
        }
    }
}

extension SearchQuery.Words {
    var isRegex: Bool { if case .regex = value { true } else { false } }
}
