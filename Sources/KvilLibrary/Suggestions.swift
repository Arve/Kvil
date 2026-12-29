import Foundation

/// One time an album was heard, as Home learns from it (`Specs/RECOMMENDATIONS.md`).
struct Heard: Equatable, Sendable {
    var album: Int64
    var date: Date
    /// How much of what was started played to its end, 0 to 1.
    var share: Double
    /// Stopped by the user during the first or second song (REC-015).
    var isEarlyStop = false
    /// Home suggested it, so it says less about what the user wants.
    var isFromHome = false
}

/// Chooses the albums for Home (REC-006, REC-007, REC-010, REC-015). The same history, moment and
/// `seed` always give the same row.
struct Suggestions: Sendable {
    /// Of a full row, so many are kept for albums that the user knows but has not heard for long, and
    /// so many for albums never heard. The scores have no say in these.
    static let forgotten = 4
    static let unheard = 4
    static let size = 20
    /// An album seen on so many days without being played rests for this many (REC-012).
    static let patience = 5
    static let rest = 21.0
    /// Listens around an hour before habit counts as much as knowing nothing.
    static let doubt = 20.0
    private static let day = 86_400.0

    var now: Date
    var calendar = Calendar.current
    /// The oldest first.
    var history: [Heard] = []
    /// Artists the user never wants recommended (REC-014).
    var unwantedArtists: Set<Int64> = []
    /// "Suggest less often" (REC-011), and albums that rest (REC-012).
    var lessOften: Set<Int64> = []
    var resting: Set<Int64> = []
    /// Another seed gives another row.
    var seed: UInt64 = 0
    /// The part of the network and its scores (REC-016). There is none yet.
    var networkShare = 0.0
    var network: [Int64: Double] = [:]

    // MARK: - The row

    func row(among albums: [LibraryAlbum], sounds: SimilarityIndex, limit: Int = size) -> [Int64] {
        let albums = albums.filter {
            !$0.isSingle && !resting.contains($0.id) && !($0.artistID.map(unwantedArtists.contains) ?? false)
        }
        let scores = scores(of: albums, sounds: sounds)
        var last: [Int64: Date] = [:]
        for heard in history { last[heard.album] = max(last[heard.album] ?? .distantPast, heard.date) }
        for album in albums {
            if let date = album.lastPlayed { last[album.id] = max(last[album.id] ?? .distantPast, date) }
        }

        // What the user likes among these comes first more often, whatever it sounds like.
        let reserve = albums.filter { !lessOften.contains($0.id) }
        let forgotten = reserve.filter { album in
            if let date = last[album.id] { return now.timeIntervalSince(date) > 30 * Self.day }
            return album.isFavorite || (album.rating ?? 0) >= 3
        }.sorted { place($0.id, 1, stars($0)) < place($1.id, 1, stars($1)) }
        let unheard = reserve.filter { last[$0.id] == nil && $0.rating == nil && !$0.isFavorite }
            .sorted { place($0.id, 2, 1) < place($1.id, 2, 1) }

        var taken: Set<Int64> = []
        var artists: Set<Int64> = []
        func take(_ album: LibraryAlbum) -> Bool {
            guard !taken.contains(album.id) else { return false }
            if let artist = album.artistID, !artists.insert(artist).inserted { return false }
            taken.insert(album.id)
            return true
        }
        func pick(_ count: Int, _ albums: [LibraryAlbum]) -> [Int64] {
            var result: [Int64] = []
            for album in albums where result.count < count { if take(album) { result.append(album.id) } }
            return result
        }
        let kept = pick(Self.forgotten * limit / Self.size, forgotten)
            + pick(Self.unheard * limit / Self.size, unheard)

        // One at a time, because albums nearly like those already chosen should wait.
        var waiting = albums.compactMap { album in scores[album.id].map { (album, $0) } }
            .sorted { ($0.1, $0.0.id) > ($1.1, $1.0.id) }
        var chosen: [Int64] = []
        var crowded: [Int64: Double] = [:]
        while chosen.count + kept.count < limit, !waiting.isEmpty {
            var best = 0
            var value = -Double.infinity
            for (index, (album, score)) in waiting.enumerated() {
                if score <= value { break }  // The rest are lower still.
                let own = score - 0.15 * (crowded[album.id] ?? 0)
                if own > value { (best, value) = (index, own) }
            }
            let (album, _) = waiting.remove(at: best)
            guard take(album) else { continue }
            chosen.append(album.id)
            for (id, closeness) in sounds.closeness(to: album.id) {
                crowded[id] = max(crowded[id] ?? 0, closeness)
            }
        }
        return Self.mixed(chosen, kept)
    }

    /// The kept places are spread through the row, after the first two.
    private static func mixed(_ chosen: [Int64], _ kept: [Int64]) -> [Int64] {
        guard !kept.isEmpty else { return chosen }
        // Forgotten and unheard albums in turn.
        let half = (kept.count + 1) / 2
        let kept = (0..<half).flatMap { i in [kept[i]] + (i + half < kept.count ? [kept[i + half]] : []) }
        let step = max(1, Double(chosen.count - 1) / Double(kept.count))
        var result: [Int64] = []
        var next = 0
        for (index, id) in chosen.enumerated() {
            result.append(id)
            while next < kept.count, Double(index) >= 1 + Double(next) * step {
                result.append(kept[next])
                next += 1
            }
        }
        return result + kept[next...]
    }

    /// Albums that have been suggested long enough for now. Playing one, from anywhere, starts the count
    /// anew, and so does a rest. `seen` has at most one time for each day, the oldest first.
    static func resting(_ seen: [Int64: [Date]], _ history: [Heard], now: Date) -> Set<Int64> {
        var last: [Int64: Date] = [:]
        for heard in history { last[heard.album] = max(last[heard.album] ?? .distantPast, heard.date) }
        return Set(seen.compactMap { album, dates in
            let dates = dates.filter { $0 > last[album] ?? .distantPast }
            // Nothing is shown during a rest, so every fifth time begins one.
            guard dates.count >= patience, dates.count.isMultiple(of: patience), let date = dates.last,
                now.timeIntervalSince(date) < rest * day
            else { return nil }
            return album
        })
    }

    // MARK: - Scores

    /// The simple method, and as much of the network as it has earned.
    func scores(of albums: [LibraryAlbum], sounds: SimilarityIndex) -> [Int64: Double] {
        let habit = habit(sounds)
        let liking = liking(of: albums, sounds: sounds)
        let freshness = freshness(of: albums)
        return Dictionary(uniqueKeysWithValues: albums.map { album in
            let id = album.id
            let fit = (1 - habit.share) * 0.5 + habit.share * (habit.fit[id] ?? 0.5)
            var score = 0.45 * fit + 0.25 * liking[id, default: 0.5] + 0.2 * freshness[id, default: 1]
                + 0.1 * random(id, 3)
            if lessOften.contains(id) { score *= 0.3 }
            if networkShare > 0, let other = network[id] {
                score = (1 - networkShare) * score + networkShare * other
            }
            return (id, score)
        })
    }

    /// How well albums suit this hour, from 0 to 1, going by what the user plays around it, and how
    /// much that is to be trusted. Without history, nothing is known and nothing is assumed (REC-006).
    func habit(_ sounds: SimilarityIndex) -> (share: Double, fit: [Int64: Double]) {
        var weights: [Int64: Double] = [:]
        var count = 0.0
        for heard in history where heard.date <= now {
            let near = nearness(heard.date) * heard.share * (heard.isFromHome ? 0.5 : 1)
            guard near > 0.01 else { continue }
            count += near
            let days = now.timeIntervalSince(heard.date) / Self.day
            weights[heard.album, default: 0] += near * pow(0.5, days / 90)
        }
        guard !weights.isEmpty else { return (0, [:]) }
        // Each album played counts by itself: the average of jazz and metal is something that the user
        // never plays.
        var sums: [Int64: Double] = [:]
        for (album, weight) in weights.sorted(by: { ($0.value, $0.key) > ($1.value, $1.key) }).prefix(300) {
            for (id, closeness) in sounds.closeness(to: album) { sums[id, default: 0] += weight * closeness }
        }
        // By rank, so that a few near copies do not make all others look alike.
        let order = sums.sorted { ($0.value, $0.key) < ($1.value, $1.key) }
        let last = Double(max(1, order.count - 1))
        let fit = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.key, Double($0) / last) })
        return (count / (count + Self.doubt), fit)
    }

    /// 1 for the same time of day, a half an hour and a half away, and next to nothing after four.
    private func nearness(_ date: Date) -> Double {
        func hour(_ date: Date) -> Double {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
        }
        let apart = abs(hour(date) - hour(now))
        let distance = min(apart, 24 - apart)
        return exp(-0.693 * (distance / 1.5) * (distance / 1.5))
    }

    /// From 0 to 1. An album that nothing is known about is in the middle (REC-010).
    func liking(of albums: [LibraryAlbum], sounds: SimilarityIndex) -> [Int64: Double] {
        let rated = albums.compactMap { album in album.rating.map { (album.id, Double($0 - 1) / 4) } }
        var near: [Int64: (weight: Double, sum: Double)] = [:]
        for (album, value) in rated.suffix(300) {
            for (id, closeness) in sounds.closeness(to: album) {
                near[id, default: (0, 0)].weight += closeness
                near[id, default: (0, 0)].sum += closeness * value
            }
        }
        let average = rated.isEmpty ? 0.5 : rated.reduce(0) { $0 + $1.1 } / Double(rated.count)
        let played = history.reduce(into: [Int64: Double]()) { $0[$1.album, default: 0] += $1.share }
        let stops = abandoned()
        return Dictionary(uniqueKeysWithValues: albums.map { album in
            var value = 0.5
            if let rating = album.rating {
                value = Double(rating - 1) / 4
            } else if let near = near[album.id] {
                // Similar sound does not mean equally good, so this counts only a little.
                value += 0.2 * ((near.sum + 3 * average) / (near.weight + 3) - average)
            }
            if album.isFavorite { value += 0.2 }
            value += 0.15 * (1 - exp(-(played[album.id] ?? 0) / 3))
            value -= 0.5 * (stops[album.id] ?? 0)
            return (album.id, min(1, max(0, value)))
        })
    }

    /// Albums stopped early and not opened again since, from 0 to 1 (REC-015). It takes other listening
    /// to know that the user has not come back.
    func abandoned() -> [Int64: Double] {
        var result: [Int64: Double] = [:]
        var since = 0.0
        var seen: Set<Int64> = []
        for heard in history.reversed() {
            if seen.insert(heard.album).inserted, heard.isEarlyStop { result[heard.album] = since / (since + 10) }
            since += heard.share
        }
        return result
    }

    /// From 0 just after listening to 1 after two months.
    private func freshness(of albums: [LibraryAlbum]) -> [Int64: Double] {
        var last: [Int64: Date] = [:]
        // A stop during the first songs does not make an album less fresh.
        for heard in history where heard.share > 0 { last[heard.album] = heard.date }
        return Dictionary(uniqueKeysWithValues: albums.map { album in
            guard let date = [last[album.id], album.lastPlayed].compactMap({ $0 }).max() else { return (album.id, 0.8) }
            return (album.id, min(1, max(0, now.timeIntervalSince(date) / Self.day / 60)))
        })
    }

    // MARK: - Chance

    private func stars(_ album: LibraryAlbum) -> Double {
        let weights: [Double] = [0.1, 0.3, 1, 2, 3]
        let weight = album.rating.map { weights[min(max($0, 1), 5) - 1] } ?? 1
        return weight * (album.isFavorite ? 2 : 1)
    }
    /// Lower comes first, and a higher weight makes a low number more likely.
    private func place(_ id: Int64, _ kind: UInt64, _ weight: Double) -> Double {
        -log(max(random(id, kind), 1e-12)) / weight
    }
    private func random(_ id: Int64, _ kind: UInt64) -> Double {
        let bits = SuggestedOrder.mixed(
            SuggestedOrder.mixed(UInt64(bitPattern: id) &* 4 &+ kind) ^ SuggestedOrder.mixed(seed))
        return Double(bits >> 11) / Double(1 << 53)
    }
}

// MARK: - In the library

extension Library {
    /// The albums for the row in Home, best first. `seed` changes when a new row is wanted.
    public func suggestions(
        _ filter: LibraryFilter = LibraryFilter(), now: Date = .now, seed: UInt64 = 0
    ) async -> [Int64] {
        var row: [Int64] = []
        await attempt {
            var method = Suggestions(now: now)
            method.seed = seed
            method.history = try await store.history()
            method.lessOften = try await store.suggestedLess()
            method.resting = Suggestions.resting(try await store.suggestionsSeen(), method.history, now: now)
            method.unwantedArtists = Set(try await store.artists().filter(\.isNeverRecommended).map(\.id))
            let albums = try await store.albums(filter)
            row = await Self.row(method, albums, try await similarityIndex())
        }
        return row
    }

    /// Albums that the user wants suggested less often (REC-011).
    public func suggestedLess() async throws -> Set<Int64> { try await store.suggestedLess() }

    public func setSuggestedLess(_ album: Int64, _ isLess: Bool) async {
        await attempt { try await store.setSuggestedLess(album, isLess) }
    }

    /// The user has seen these among the suggestions in Home (REC-012). Stays on this Mac.
    public func suggestionsSeen(_ albums: Set<Int64>, at date: Date = .now) async {
        await attempt { try await store.addSuggestionsSeen(albums, at: date) }
    }

    @concurrent
    private static func row(
        _ method: Suggestions, _ albums: [LibraryAlbum], _ sounds: SimilarityIndex
    ) async -> [Int64] {
        method.row(among: albums, sounds: sounds)
    }
}

extension LibraryStore {
    func suggestedLess() throws -> Set<Int64> {
        Set(try db.query("SELECT album_id FROM suggested_less") { $0.int64(0) })
    }

    func setSuggestedLess(_ album: Int64, _ isLess: Bool) throws {
        if isLess {
            try db.run("INSERT OR IGNORE INTO suggested_less SELECT id FROM albums WHERE id = ?", album)
        } else {
            try db.run("DELETE FROM suggested_less WHERE album_id = ?", album)
        }
    }

    /// The oldest first.
    func suggestionsSeen() throws -> [Int64: [Date]] {
        var result: [Int64: [Date]] = [:]
        for (album, time) in try db.query(
            "SELECT album_id, seen_at FROM suggestions_seen ORDER BY seen_at", row: { ($0.int64(0), $0.double(1)) })
        { result[album, default: []].append(Date(timeIntervalSince1970: time)) }
        return result
    }

    /// Only the first time each day is kept.
    func addSuggestionsSeen(_ albums: Set<Int64>, at date: Date, calendar: Calendar = .current) throws {
        let day = calendar.startOfDay(for: date).timeIntervalSince1970
        try db.transaction {
            for album in albums.sorted() {
                try db.run(
                    """
                    INSERT INTO suggestions_seen SELECT id, ?2 FROM albums WHERE id = ?1
                        AND NOT EXISTS (SELECT 1 FROM suggestions_seen WHERE album_id = ?1 AND seen_at >= ?3)
                    """, album, date.timeIntervalSince1970, day)
            }
        }
    }

    /// Everything heard, the oldest first. From before listens were kept, songs of the same album within
    /// an hour of each other are one.
    func history() throws -> [Heard] {
        let listens = try listens()
        let counts = Dictionary(
            uniqueKeysWithValues: try db.query(
                "SELECT album_id, count(*) FROM tracks WHERE album_id IS NOT NULL GROUP BY album_id") {
                    ($0.int64(0), $0.int(1))
                })
        var heard: [Heard] = []
        var songs = 0
        var last = -Double.infinity
        for (album, time) in try db.query(
            """
            SELECT t.album_id, p.finished_at FROM plays p JOIN tracks t ON t.id = p.track_id
            WHERE t.album_id IS NOT NULL AND p.finished_at < ? ORDER BY p.finished_at
            """, listens.first?.startedAt.timeIntervalSince1970 ?? .greatestFiniteMagnitude,
            row: { ($0.int64(0), $0.double(1)) })
        {
            if heard.last?.album == album, time - last < 3_600 {
                songs += 1
            } else {
                songs = 1
                heard.append(Heard(album: album, date: Date(timeIntervalSince1970: time), share: 0))
            }
            heard[heard.count - 1].share = min(1, Double(songs) / Double(max(1, counts[album] ?? 1)))
            last = time
        }
        return heard + listens.compactMap { listen in listen.album.map { Heard(listen, album: $0) } }
    }
}

extension Heard {
    init(_ listen: AlbumListen, album: Int64) {
        self.album = album
        date = listen.startedAt
        share = min(1, Double(listen.finishedTracks) / Double(max(1, listen.trackCount - listen.firstIndex)))
        // Without an end, Kvil was closed first. Going on with it later is a new listen. The second of
        // three songs is not early.
        isEarlyStop = listen.firstIndex == 0 && listen.lastIndex <= 1 && listen.trackCount >= 4
            && (listen.ending == "left" || listen.ending == nil)
        isFromHome = listen.start == "home"
    }
}
