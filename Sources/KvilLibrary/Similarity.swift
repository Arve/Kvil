import Accelerate
import Foundation

/// The albums that sound most like another, nearest first, and those the user has said are not
/// similar to it (REC-001, REC-005).
public struct SimilarAlbums: Equatable, Sendable {
    public var nearest: [Int64] = []
    /// Just past the limit, nearest first. Only fill a short row.
    public var further: [Int64] = []
    public var rejected: Set<Int64> = []
    public init() {}

    /// Rows with fewer albums than this are filled up (REC-004).
    static let enough = 6

    /// The row to show, from the albums that may be shown. At most one album by each artist
    /// (REC-003), only whole albums (REC-009), no copies of the album itself, and none by artists
    /// that the user never wants recommended (REC-014).
    public func row(
        for album: LibraryAlbum, among albums: [LibraryAlbum], without unwanted: Set<Int64> = [],
        limit: Int = 10
    ) -> [LibraryAlbum] {
        let known = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
        var artists: Set<Int64> = []
        var row: [LibraryAlbum] = []
        for (place, id) in (nearest + further).enumerated() where !rejected.contains(id) {
            if row.count >= (place < nearest.count ? limit : min(limit, Self.enough)) { break }
            guard let next = known[id], id != album.id, !next.isSingle else { continue }
            if let artist = next.artistID {
                let isCopy = artist == album.artistID && next.title != nil
                    && next.title?.lowercased() == album.title?.lowercased()
                guard !isCopy, !unwanted.contains(artist), artists.insert(artist).inserted else { continue }
            }
            row.append(next)
        }
        return row
    }
}

/// Compares how albums sound (`Specs/RECOMMENDATIONS.md`). Ratings, favorites and listening have no
/// part in it (REC-013).
struct SimilarityIndex: Sendable {
    /// The sounds of the tracks of one album.
    struct Album: Sendable {
        var id: Int64
        var sounds: [Sound]
        var artist: Int64?
        var genres: [String] = []
    }

    private struct Group {
        var weight: Float
        var features: [Sound.Feature]
    }

    /// Features in one group are averaged, so that related ones do not count several times.
    private static let groups = [
        Group(weight: 1, features: [.bass, .bassSpread]),
        Group(weight: 1, features: [.attack, .punch, .flux]),
        Group(weight: 1, features: [.busy]),
        Group(weight: 1, features: [.bright, .brightSpread, .flat, .flatSpread]),
        Group(weight: 1, features: [.notes, .chordMoves, .wanders, .scale]),
        Group(
            weight: 1,
            features: [.low0, .low1, .low2, .low3, .low4, .high0, .high1, .high2, .high3, .high4]),
        Group(weight: 0.3, features: [.level]),
    ]
    private static let tempoWeight = Float(0.5)
    private static let totalWeight = groups.reduce(tempoWeight) { $0 + $1.weight }
    /// These lie close together near zero, with a long tail.
    private static let skewed: Set<Sound.Feature> = [.bass, .bassSpread, .attack, .punch, .flux, .busy]

    /// The distance to this neighbour tells how crowded it is around an album.
    static let neighbour = 10
    /// With fewer albums, even the nearest can be far away.
    static let minimum = 30

    private let ids: [Int64]
    private let places: [Int64: Int]
    /// One row for each album. The squared distance between two rows is that of the albums, without
    /// tempo.
    private let points: [Float]
    /// The squared length of each row.
    private let lengths: [Float]
    private let width: Int
    /// Share of the beat at each tempo, and what each tempo costs against that.
    private let tempos: [Float]
    private let costs: [Float]
    /// How much is known about the tempo of each album.
    private let certainty: [Float]
    /// The places of the albums by artists with more than one, and the part of each artist.
    private let catalogued: [Int]
    private let catalogues: [Range<Int>]
    /// A bit for each family, because every pair is compared.
    private let genres: [UInt16]
    /// The distance to the tenth neighbour.
    private var crowding: [Float] = []

    init(_ albums: [Album]) {
        let albums = albums.filter { !$0.sounds.isEmpty }
        ids = albums.map(\.id)
        places = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let sounds = albums.flatMap(\.sounds)
        // Long tracks count more, but not in full.
        let weights = sounds.map { min($0[.seconds], 600).squareRoot() }
        var ranges: [Range<Int>] = []
        for album in albums {
            let start = ranges.last?.upperBound ?? 0
            ranges.append(start..<start + album.sounds.count)
        }

        width = Self.groups.reduce(0) { $0 + $1.features.count } * 2
        var points = [Float](repeating: 0, count: albums.count * width)
        var column = 0
        for group in Self.groups {
            let scale = (group.weight / Float(group.features.count) / Self.totalWeight).squareRoot()
            for feature in group.features {
                let values = Self.standardized(sounds.map { $0[feature] }, isSkewed: Self.skewed.contains(feature))
                let summaries = ranges.map { range -> (mean: Float, variance: Float) in
                    let (values, weights) = (values[range], weights[range])
                    let sum = weights.reduce(0, +)
                    let mean = zip(values, weights).reduce(0) { $0 + $1.0 * $1.1 } / sum
                    return (mean, zip(values, weights).reduce(0) {
                        $0 + ($1.0 - mean) * ($1.0 - mean) * $1.1
                    } / sum)
                }
                // With few tracks, the variation is drawn towards what is typical.
                let typical = zip(ranges, summaries).filter { $0.0.count > 1 }.map(\.1.variance).median
                for (row, summary) in summaries.enumerated() {
                    let count = Float(ranges[row].count)
                    let variance = (count * summary.variance + 5 * typical) / (count + 5)
                    points[row * width + column] = summary.mean * scale
                    points[row * width + column + 1] = variance.squareRoot() * scale
                }
                column += 2
            }
        }
        self.points = points
        lengths = stride(from: 0, to: points.count, by: width).map { [width] in
            vDSP.sumOfSquares(points[$0..<$0 + width])
        }
        (tempos, costs, certainty) = Self.tempos(sounds, weights, ranges)

        var catalogued: [Int] = []
        var catalogues: [Range<Int>] = []
        for (artist, places) in Dictionary(grouping: albums.indices, by: { albums[$0].artist })
        where artist != nil && places.count > 1 {
            catalogues.append(catalogued.count..<catalogued.count + places.count)
            catalogued += places
        }
        (self.catalogued, self.catalogues) = (catalogued, catalogues)
        // Many albums share a few tags.
        var known: [String: UInt16] = [:]
        genres = albums.map { album in
            album.genres.reduce(0) { bits, genre in
                if let family = known[genre] { return bits | family }
                let family = GenreFamily.families(of: [genre]).reduce(UInt16(0)) { $0 | 1 << $1.rawValue }
                known[genre] = family
                return bits | family
            }
        }

        let enough = ids.count > Self.neighbour
        crowding = ids.indices.map { row in
            guard enough else { return 1 }
            var others = distances(from: row)
            others[row] = .infinity
            return max(Self.smallest(Self.neighbour, of: others), 1e-6)
        }
    }

    /// How much an artist's albums on average count beside the album itself. Otherwise, one untypical
    /// album among many is enough for an artist to turn up everywhere.
    private static let artistShare = Float(0.15)
    /// How much nearer albums of the same kind come, and how much further away others are (REC-002).
    private static let genreShare = Float(0.1)

    private func genreFactor(_ a: Int, _ b: Int) -> Float {
        if genres[a] == 0 || genres[b] == 0 { return 1 }
        return genres[a] & genres[b] == 0 ? 1 + Self.genreShare : 1 - Self.genreShare
    }

    /// How far past the limit an album may be to fill a short row.
    private static let margin = Float(1.1)

    /// Albums that are similar enough, nearest first. An album far from all others has none (REC-004).
    func nearest(to album: Int64) -> [Int64] { matches(to: album).nearest }

    /// Also those just past the limit.
    func matches(to album: Int64) -> (nearest: [Int64], further: [Int64]) {
        guard ids.count >= Self.minimum, let row = places[album] else { return ([], []) }
        let distances = distances(from: row)
        var close: [(Int64, Float)] = []
        for place in ids.indices where place != row {
            let distance = relative(distances[place], place, row)
            if distance < Self.margin { close.append((ids[place], distance)) }
        }
        let sorted = close.sorted { ($0.1, $0.0) < ($1.1, $1.0) }
        let count = sorted.prefix { $0.1 < 1 }.count
        return (sorted[..<count].map(\.0), sorted[count...].map(\.0))
    }

    /// Divided by how crowded it is around both, so that albums in the middle of everything do not
    /// resemble them all.
    private func relative(_ distance: Float, _ place: Int, _ row: Int) -> Float {
        distance / (crowding[place] * crowding[row]).squareRoot() * genreFactor(place, row)
    }

    /// How close every album is to one, from 1 for itself to nearly 0. At the limit for similar albums
    /// it is 0.37. Empty if the album has not been analysed, or the library is small.
    func closeness(to album: Int64) -> [(id: Int64, closeness: Double)] {
        guard ids.count >= Self.minimum, let row = places[album] else { return [] }
        let distances = distances(from: row)
        return ids.indices.map { place in
            guard place != row else { return (ids[place], 1) }
            let distance = relative(distances[place], place, row)
            return (ids[place], Double(exp(-distance * distance)))
        }
    }

    private func distances(from row: Int) -> [Float] {
        var result = [Float](repeating: 0, count: ids.count)
        points.withUnsafeBufferPointer { points in
            vDSP_mmul(
                points.baseAddress!, 1, points.baseAddress! + row * width, 1, &result, 1,
                vDSP_Length(ids.count), 1, vDSP_Length(width))
        }
        for other in ids.indices {
            result[other] = max(0, lengths[row] + lengths[other] - 2 * result[other])
        }
        // The mean distance between the tempos of every pair of tracks.
        var tempo = [Float](repeating: 0, count: ids.count)
        costs.withUnsafeBufferPointer { costs in
            vDSP_mmul(
                tempos, 1, costs.baseAddress! + row * Self.steps, 1, &tempo, 1, vDSP_Length(ids.count), 1,
                vDSP_Length(Self.steps))
        }
        for other in ids.indices {
            let isKnown = certainty[row] * certainty[other] > 20
            let squared = isKnown ? tempo[other] * tempo[other] : 1
            result[other] += squared * Self.tempoWeight / Self.totalWeight
        }
        result.withUnsafeMutableBufferPointer { result in
            // The page's own artist too, or its albums would be nearer than they are to all others.
            catalogued.withUnsafeBufferPointer { places in
                for range in catalogues {
                    var sum: Float = 0
                    for i in range { sum += result[places[i]] }
                    let mean = sum / Float(range.count)
                    for i in range { result[places[i]] += (mean - result[places[i]]) * Self.artistShare }
                }
            }
            for other in result.indices { result[other] = result[other].squareRoot() }
        }
        return result
    }

    /// The value that `count` of the others do not exceed. Faster than sorting them all.
    private static func smallest(_ count: Int, of values: [Float]) -> Float {
        var kept = [Float](repeating: .infinity, count: count)  // In order.
        for value in values where value < kept[count - 1] {
            var place = count - 1
            while place > 0, kept[place - 1] > value {
                kept[place] = kept[place - 1]
                place -= 1
            }
            kept[place] = value
        }
        return kept[count - 1]
    }

    /// Against the library, so that every feature counts equally, and none more than three spreads.
    private static func standardized(_ values: [Float], isSkewed: Bool) -> [Float] {
        let values = isSkewed ? values.map { log($0 + 0.01) } : values
        let (median, deviation) = values.medianAndDeviation
        let spread = 1.4826 * deviation
        return values.map { max(-3, min(3, ($0 - median) / (spread > 0 ? spread : 1))) }
    }

    // MARK: - Tempo

    /// From 45 to 200 BPM in steps of 1/24 octave.
    private static let steps = 53
    private static func step(_ tempo: Float) -> Int {
        max(0, min(steps - 1, Int((log2(tempo / 45) * 24).rounded())))
    }

    /// Half and double tempo count as close, because they are easily confused.
    private static func cost(_ a: Int, _ b: Int) -> Float {
        let distance = Float(abs(a - b)) / 24
        let part = distance.truncatingRemainder(dividingBy: 1)
        let folded = min(part, 1 - part) + 0.15 * distance.rounded()
        return min(1, folded / 0.25) * 1.5
    }

    private static func tempos(
        _ sounds: [Sound], _ weights: [Float], _ ranges: [Range<Int>]
    ) -> (tempos: [Float], costs: [Float], certainty: [Float]) {
        var tempos = [Float](repeating: 0, count: ranges.count * steps)
        var certainty = [Float](repeating: 0, count: ranges.count)
        for (row, range) in ranges.enumerated() {
            for track in range where sounds[track][.tempo] > 0 {
                let weight = weights[track] * min(1, sounds[track][.beat] / 0.4)
                tempos[row * steps + step(sounds[track][.tempo])] += weight
                certainty[row] += weight
            }
            if certainty[row] > 0 {
                for i in 0..<steps { tempos[row * steps + i] /= certainty[row] }
            }
        }
        let table = (0..<steps * steps).map { cost($0 / steps, $0 % steps) }
        var costs = [Float](repeating: 0, count: tempos.count)
        if !ranges.isEmpty {
            vDSP_mmul(
                tempos, 1, table, 1, &costs, 1, vDSP_Length(ranges.count), vDSP_Length(steps),
                vDSP_Length(steps))
        }
        return (tempos, costs, certainty)
    }
}

extension [Float] {
    var median: Float {
        guard !isEmpty else { return 0 }
        var sorted = self
        vDSP.sort(&sorted, sortOrder: .ascending)
        return (sorted[(count - 1) / 2] + sorted[count / 2]) / 2
    }

    /// The median, and the median distance from it. Sorts only once.
    var medianAndDeviation: (median: Float, deviation: Float) {
        guard !isEmpty else { return (0, 0) }
        var sorted = self
        vDSP.sort(&sorted, sortOrder: .ascending)
        let median = (sorted[(count - 1) / 2] + sorted[count / 2]) / 2
        // The nearest are in the middle. Take them in order, from either side.
        var above = sorted.firstIndex { $0 >= median } ?? count
        var below = above - 1
        var (previous, last): (Float, Float) = (0, 0)
        for _ in 0...count / 2 {
            previous = last
            if above >= count || (below >= 0 && median - sorted[below] < sorted[above] - median) {
                last = median - sorted[below]
                below -= 1
            } else {
                last = sorted[above] - median
                above += 1
            }
        }
        return (median, count % 2 == 0 ? (previous + last) / 2 : last)
    }
}

// MARK: - In the library

extension Library {
    /// Albums that sound like this one, among those analysed so far (REC-001).
    public func similarAlbums(to album: Int64) async -> SimilarAlbums {
        var result = SimilarAlbums()
        await attempt {
            result.rejected = try await store.notSimilar(to: album)
            (result.nearest, result.further) = try await similarityIndex().matches(to: album)
        }
        return result
    }

    /// Kept until tracks have been analysed or regrouped.
    func similarityIndex() async throws -> SimilarityIndex {
        let state = try await store.soundState()
        if let known = similarity, known.state == state { return await known.index.value }
        let store = store
        let task = Task(priority: .userInitiated) { await Self.index(store) }
        similarity = (state, task)
        return await task.value
    }

    @concurrent
    private static func index(_ store: LibraryStore) async -> SimilarityIndex {
        SimilarityIndex((try? await store.albumSounds()) ?? [])
    }

    /// REC-005. Concerns only this pair, in both directions.
    public func setNotSimilar(_ album: Int64, _ other: Int64, _ isNotSimilar: Bool) async {
        await attempt { try await store.setNotSimilar(album, other, isNotSimilar) }
    }
}

extension LibraryStore {
    /// Changes when tracks have been analysed or belong to other albums, when albums belong to other
    /// artists, and when genres may have changed, in files or by the user, or tempos by the user.
    func soundState() throws -> [String] {
        // Nothing has been written since the last time, so going through all tracks is not needed.
        let changes = try db.query("SELECT total_changes()") { $0.int64(0) }.first
        if let checkedSounds, checkedSounds.changes == changes { return checkedSounds.state }
        let state = try db.query(
            """
            SELECT count(*) || ' ' || total(t.album_id * t.id % 1000003) || ' ' || total(t.modified)
                || ' ' || total(t.sound_version)
            FROM sounds s JOIN tracks t ON t.id = s.track_id WHERE \(Self.visible)
            UNION ALL SELECT total(id * ifnull(artist_id, 0) % 1000003) FROM albums
            UNION ALL SELECT ifnull(group_concat(track_id || ifnull(value, '')), '')
            FROM track_corrections WHERE field = 'genre'
            UNION ALL SELECT ifnull(group_concat(track_id || ' ' || tempo), '') FROM chosen_tempos
            """) { $0.optionalString(0) ?? "" }
        checkedSounds = (changes, state)
        return state
    }

    /// Whole albums where at least half of the tracks have been analysed. The rest could sound
    /// different.
    func albumSounds() throws -> [SimilarityIndex.Album] {
        var sounds: [Int64: [Sound]] = [:]
        for (album, sound) in try db.query(
            """
            SELECT t.album_id, s.features, c.tempo FROM sounds s JOIN tracks t ON t.id = s.track_id
                JOIN albums a ON a.id = t.album_id LEFT JOIN chosen_tempos c ON c.track_id = t.id
            WHERE NOT a.is_single AND \(Self.visible) ORDER BY t.id
            """, row: { ($0.int64(0), Sound($0.data(1))?.with(tempo: $0.optionalDouble(2))) })
        {
            if let sound { sounds[album, default: []].append(sound) }
        }
        let counts = Dictionary(
            uniqueKeysWithValues: try db.query(
                """
                SELECT t.album_id, count(*) FROM tracks t
                WHERE t.album_id IS NOT NULL AND \(Self.visible) GROUP BY t.album_id
                """) { ($0.int64(0), $0.int(1)) })
        let artists = Dictionary(
            uniqueKeysWithValues: try db.query("SELECT id, artist_id FROM albums WHERE artist_id IS NOT NULL") {
                ($0.int64(0), $0.int64(1))
            })
        let genres = try genres()
        return sounds.filter { $0.value.count * 2 >= counts[$0.key] ?? 0 }
            .map {
                SimilarityIndex.Album(
                    id: $0.key, sounds: $0.value, artist: artists[$0.key], genres: genres[$0.key] ?? [])
            }
            .sorted { $0.id < $1.id }
    }

    func notSimilar(to album: Int64) throws -> Set<Int64> {
        Set(
            try db.query(
                """
                SELECT other_id FROM not_similar WHERE album_id = ?1
                UNION SELECT album_id FROM not_similar WHERE other_id = ?1
                """, album) { $0.int64(0) })
    }

    func setNotSimilar(_ album: Int64, _ other: Int64, _ isNotSimilar: Bool) throws {
        guard album != other else { return }
        let (first, second) = (min(album, other), max(album, other))
        if isNotSimilar {
            try db.run(
                """
                INSERT OR IGNORE INTO not_similar SELECT a.id, b.id FROM albums a, albums b
                WHERE a.id = ? AND b.id = ?
                """, first, second)
        } else {
            try db.run("DELETE FROM not_similar WHERE album_id = ? AND other_id = ?", first, second)
        }
    }

    /// When albums are merged, the new one is not similar to what its parts were not similar to.
    func mergeNotSimilar(_ old: Int64, into new: Int64) throws {
        try db.run(
            """
            INSERT OR IGNORE INTO not_similar SELECT min(?1, other), max(?1, other) FROM (
                SELECT other_id AS other FROM not_similar WHERE album_id = ?2
                UNION SELECT album_id FROM not_similar WHERE other_id = ?2) WHERE other <> ?1
            """, new, old)
    }
}
