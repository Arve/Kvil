import Foundation
import Testing

@testable import KvilLibrary

/// A library of 200 albums from calm (1) to intense (200), and listeners that are made up.
private struct Listener {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return calendar
    }()
    static let sounds = SimilarityIndex(
        (1...200).map { i in
            SimilarityIndex.Album(
                id: Int64(i),
                sounds: (0..<4).map { track in
                    var sound = Sound()
                    for (n, feature) in Sound.Feature.allCases.enumerated() {
                        sound[feature] = 1 + Float(i) / 200 * (n % 2 == 0 ? 1 : -0.4) + Float(track) * 0.05
                    }
                    (sound[.seconds], sound[.tempo], sound[.beat]) = (240, 0, 0.5)
                    return sound
                })
        })
    var albums = (1...200).map { i in
        LibraryAlbum(
            id: Int64(i), title: "Album \(i)", artist: "Artist \(i)", isCompilation: false, isInferred: false,
            isSingle: false, hasNumberClash: false, trackCount: 10, genres: [], isFavorite: false,
            artistID: Int64(i))
    }
    var history: [Heard] = []

    static func time(_ daysAgo: Int, _ hour: Int) -> Date {
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28))!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: -daysAgo, to: today)!)!
    }
    /// Every day for `days`, one of the albums at the hour. Which one is drawn in turn.
    mutating func plays(_ albums: ClosedRange<Int64>, at hour: Int, days: ClosedRange<Int> = 1...60) {
        for day in days {
            let album = albums.lowerBound + Int64(day * 7) % Int64(albums.count)
            history.append(Heard(album: album, date: Self.time(day, hour), share: 1))
        }
        history.sort { $0.date < $1.date }
    }
    func method(at hour: Int, seed: UInt64 = 1) -> Suggestions {
        var method = Suggestions(now: Self.time(0, hour), calendar: Self.calendar)
        (method.history, method.seed) = (history, seed)
        return method
    }
    func row(at hour: Int, seed: UInt64 = 1, _ change: (inout Suggestions) -> Void = { _ in }) -> [Int64] {
        var method = method(at: hour, seed: seed)
        change(&method)
        return method.row(among: albums, sounds: Self.sounds)
    }
    /// The mean fit of some albums at an hour, from 0 to 1.
    func fit(_ albums: ClosedRange<Int64>, at hour: Int) -> Double {
        let fit = method(at: hour).habit(Self.sounds).fit
        return albums.map { fit[$0] ?? 0.5 }.reduce(0, +) / Double(albums.count)
    }
}

@Suite("Suggestions for Home")
struct SuggestionsTests {
    private let calm: ClosedRange<Int64> = 1...50
    private let loud: ClosedRange<Int64> = 151...200
    private func share(_ row: [Int64], _ albums: ClosedRange<Int64>) -> Double {
        Double(row.count(where: albums.contains)) / Double(row.count)
    }

    @Test("REC-006: without history there is a varied row, and the hour changes nothing")
    func nothingKnown() {
        let listener = Listener()
        let row = listener.row(at: 0)
        #expect(row.count == 20 && Set(row).count == 20)
        for hour in 1..<24 { #expect(listener.row(at: hour) == row) }
        // Nothing is assumed: over many rows, no kind of music comes up more than others.
        let rows = (0..<100).flatMap { listener.row(at: 1, seed: $0) }
        for kind in stride(from: Int64(1), to: 200, by: 50) {
            #expect((0.2...0.3).contains(share(rows, kind...(kind + 49))))
        }
    }

    @Test("REC-006: listeners with opposite habits get opposite suggestions at the same hour")
    func opposites() {
        var (one, other) = (Listener(), Listener())
        one.plays(calm, at: 7)
        one.plays(loud, at: 22)
        other.plays(loud, at: 7)
        other.plays(calm, at: 22)
        for (listener, morning, evening) in [(one, calm, loud), (other, loud, calm)] {
            for (hour, wanted, unwanted) in [(7, morning, evening), (22, evening, morning)] {
                let rows = (0..<20).flatMap { listener.row(at: hour, seed: $0) }
                #expect(share(rows, wanted) > 2.5 * share(rows, unwanted))
            }
        }
    }

    @Test("REC-006: habits count little at first, and more as the history grows")
    func gradually() {
        var last = 0.0
        for days in [0, 3, 10, 40, 160] {
            var listener = Listener()
            if days > 0 { listener.plays(calm, at: 7, days: 1...days) }
            let share = listener.method(at: 7).habit(Listener.sounds).share
            #expect(share >= last && share < 1)
            if days == 3 { #expect(share < 0.15) }
            if days == 40 { #expect(share > 0.6) }
            last = share
        }
    }

    @Test("An hour is near the hours around it, also across midnight, and far from the rest of the day")
    func hours() {
        var listener = Listener()
        listener.plays(calm, at: 23)
        func share(_ hour: Int) -> Double { listener.method(at: hour).habit(Listener.sounds).share }
        #expect(share(0) == share(22) && share(0) > 0.6 && share(23) > share(0) && share(1) < share(0))
        #expect(share(6) < 0.05)
    }

    @Test("Someone who plays two unlike kinds of music gets both, and not what lies between")
    func twoKinds() {
        var listener = Listener()
        listener.plays(1...20, at: 20)
        listener.plays(181...200, at: 20)
        let middle = listener.fit(91...110, at: 20)
        #expect(listener.fit(1...20, at: 20) > middle + 0.3 && listener.fit(181...200, at: 20) > middle + 0.3)
    }

    @Test("When the hours of the history are mixed at random, the time of day no longer matters")
    func mixedHours() {
        var listener = Listener()
        listener.plays(calm, at: 7, days: 1...120)
        listener.plays(loud, at: 22, days: 1...120)
        #expect(listener.fit(calm, at: 7) - listener.fit(calm, at: 22) > 0.4)
        var random = SystemRandomNumberGenerator()
        listener.history = listener.history.map {
            Heard(album: $0.album, date: $0.date.addingTimeInterval(Double.random(in: 0..<86_400, using: &random)), share: 1)
        }.sorted { $0.date < $1.date }
        #expect(abs(listener.fit(calm, at: 7) - listener.fit(calm, at: 22)) < 0.3)
    }

    @Test("Someone who changes habits gets the new ones")
    func newHabits() {
        var listener = Listener()
        listener.plays(calm, at: 20, days: 200...300)
        listener.plays(loud, at: 20, days: 1...60)
        #expect(listener.fit(loud, at: 20) > listener.fit(calm, at: 20) + 0.2)
    }

    @Test("REC-015: an early stop counts more as the user listens to other albums, until it is opened again")
    func earlyStop() {
        var listener = Listener()
        listener.history = [Heard(album: 100, date: Listener.time(50, 12), share: 0, isEarlyStop: true)]
        func liking() -> Double {
            listener.method(at: 12).liking(of: listener.albums, sounds: Listener.sounds)[100]!
        }
        // It has just happened, so nothing can be told yet.
        #expect(liking() == 0.5)
        var last = 0.5
        for days in [40...49, 20...39, 1...19] {
            listener.plays(1...20, at: 12, days: days)
            #expect(liking() < last)
            last = liking()
        }
        #expect(last < 0.2)
        listener.history.append(Heard(album: 100, date: Listener.time(0, 9), share: 0.5))
        #expect(liking() >= 0.5)
    }

    @Test("REC-010: ratings and favorites lift an album, and one without a rating is not disliked")
    func liking() {
        var listener = Listener()
        for (id, rating) in [(10, 1), (60, 2), (110, 4), (160, 5)] { listener.albums[id - 1].rating = rating }
        listener.albums[34].isFavorite = true
        let liking = listener.method(at: 12).liking(of: listener.albums, sounds: Listener.sounds)
        #expect(liking[10]! < liking[60]! && liking[60]! < liking[85]! && liking[85]! < liking[110]!)
        #expect(liking[110]! < liking[160]! && liking[35]! > liking[85]!)
        // What sounds like it is touched only a little.
        #expect(liking[161]! > liking[11]! && abs(liking[161]! - 0.5) < 0.15 && abs(liking[11]! - 0.5) < 0.15)
    }

    @Test("REC-007, REC-010: some places are for forgotten and for unheard albums, whatever the habits are")
    func keptPlaces() {
        var listener = Listener()
        listener.plays(calm, at: 7, days: 1...25)
        for id in 101...130 { listener.albums[id - 1].lastPlayed = Listener.time(200, 7) }
        for seed in UInt64(0)..<20 {
            let row = listener.row(at: 7, seed: seed)
            #expect(row.count == 20)
            #expect(row.count { (101...130).contains($0) } >= 4)
            let heard = Set(listener.history.map(\.album)).union(101...130)
            #expect(row.count { !heard.contains($0) } >= 4)
        }
    }

    @Test("REC-009, REC-011, REC-012, REC-014: singles, unwanted artists and resting albums are left out")
    func leftOut() {
        var listener = Listener()
        listener.albums = Array(listener.albums.prefix(60))
        listener.albums[0].isSingle = true
        listener.albums[3].artistID = 5  // Two by the same artist
        let rows = (0..<200).map { seed in
            listener.row(at: 7, seed: seed) {
                $0.unwantedArtists = [2]
                $0.resting = [3]
                $0.lessOften = [6]
            }
        }
        let count = rows.joined().reduce(into: [Int64: Int]()) { $0[$1, default: 0] += 1 }
        #expect(count[1] == nil && count[2] == nil && count[3] == nil)
        #expect(count[6, default: 0] * 10 < count[7]!)
        for row in rows { #expect(!(row.contains(4) && row.contains(5))) }
    }

    @Test("The same history and seed give the same row, and another seed another one")
    func steady() {
        var listener = Listener()
        listener.plays(calm, at: 7)
        #expect(listener.row(at: 7) == listener.row(at: 7))
        #expect(listener.row(at: 7) != listener.row(at: 7, seed: 2))
    }

    @Test("REC-016: the network has no part until it is given one")
    func network() {
        var listener = Listener()
        listener.plays(calm, at: 7)
        let network = Dictionary(uniqueKeysWithValues: loud.map { ($0, 1.0) })
        #expect(listener.row(at: 7) { $0.network = network } == listener.row(at: 7))
        let row = listener.row(at: 7) { ($0.network, $0.networkShare) = (network, 0.9) }
        #expect(share(row, loud) > share(listener.row(at: 7), loud))
    }

    @Test("A small library, or one that is not analysed, still gets a row")
    func small() {
        var listener = Listener()
        listener.albums = Array(listener.albums.prefix(5))
        listener.plays(1...5, at: 7)
        let row = listener.method(at: 7).row(among: listener.albums, sounds: SimilarityIndex([]))
        #expect(Set(row) == [1, 2, 3, 4, 5])
        #expect(listener.method(at: 7).row(among: [], sounds: SimilarityIndex([])).isEmpty)
    }

    @Test("The library puts together plays from before and listens, and tells an early stop from others")
    func history() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, count: 4)
        try folder.album("music/Two", seed: 20, count: 4, title: "Other")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let tracks = try await library.tracks()
        let other = try #require(try await library.albums().first { $0.title == "Other" }).id
        let (one, two) = (tracks.filter { $0.albumID != other }, tracks.filter { $0.albumID == other })
        func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + minutes * 60) }
        for (i, track) in one.prefix(2).enumerated() { await library.recordPlay(track.id, at: at(Double(i) * 5)) }
        await library.recordPlay(one[0].id, at: at(300))
        func listen(_ minutes: Double, first: Int = 0, last: Int, finished: Int, ending: String?) async {
            await library.saveListen(
                AlbumListen(
                    id: UUID(), track: two[first].id, startedAt: at(minutes), start: "chosen", firstIndex: first,
                    trackCount: 4, lastIndex: last, finishedTracks: finished, ending: ending))
        }
        await listen(400, last: 1, finished: 1, ending: "left")
        await library.recordPlay(two[0].id, at: at(404))  // The same song, told both ways.
        await listen(500, last: 1, finished: 0, ending: "interrupted")
        await listen(600, last: 3, finished: 4, ending: "finished")
        await listen(700, first: 1, last: 1, finished: 0, ending: "left")
        await listen(800, last: 0, finished: 0, ending: nil)
        let history = try await library.store.history()
        #expect(history.map(\.album) == [one[0].albumID, one[0].albumID, other, other, other, other, other])
        #expect(history.map(\.share) == [0.5, 0.25, 0.25, 0, 1, 0, 0])
        #expect(history.map(\.isEarlyStop) == [false, false, true, false, false, false, true])
        let row = await library.suggestions(now: at(900))
        #expect(row.count == 1)  // Both are by the same artist.
    }
}
