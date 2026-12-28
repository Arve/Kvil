import Foundation
import Testing

@testable import KvilLibrary

@Suite("Suggested order")
struct SuggestedOrderTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return calendar
    }()
    private func order(_ text: String, heard: [Int64: Date] = [:]) throws -> SuggestedOrder {
        let date = try Date(text + ":00+01:00", strategy: .iso8601)
        var order = SuggestedOrder(now: date, calendar: Self.calendar)
        order.heard = heard
        return order
    }

    private func album(_ id: Int64, _ change: (inout LibraryAlbum) -> Void = { _ in }) -> LibraryAlbum {
        var album = LibraryAlbum(
            id: id, title: "\(id)", artist: "Artist \(id)", isCompilation: false, isInferred: false, isSingle: false,
            hasNumberClash: false, trackCount: 1, genres: ["Rock"], isFavorite: false)
        change(&album)
        return album
    }
    private func ids(_ albums: [LibraryAlbum], _ order: SuggestedOrder) -> [Int64] {
        albums.sorted { order.place(of: $0) < order.place(of: $1) }.map(\.id)
    }

    @Test("SRCH-021: the order is the same from four in the morning to four the next morning")
    func day() throws {
        let albums = (1...500).map { album($0) }
        let first = try ids(albums, order("2026-12-28T04:00"))
        #expect(try ids(albums, order("2026-12-28T18:30")) == first)
        #expect(try ids(albums, order("2026-12-29T03:59")) == first)
        #expect(try ids(albums, order("2026-12-29T04:00")) != first)
        #expect(try order("2026-12-29T03:59").start == Date("2026-12-28T04:00:00+01:00", strategy: .iso8601))
    }

    @Test("SRCH-021: a seventh of the albums get a new place each day, and all of them in a week")
    func slowly() throws {
        let albums = (1...2_100).map { album($0) }
        let days = try (10...17).map { try order("2026-12-\($0)T12:00") }
        var moved: Set<Int64> = []
        for (yesterday, today) in zip(days, days.dropFirst()) {
            let changed = albums.filter { yesterday.place(of: $0) != today.place(of: $0) }.map(\.id)
            #expect((230...370).contains(changed.count))
            #expect(moved.isDisjoint(with: changed))
            moved.formUnion(changed)
        }
        #expect(moved.count == albums.count)
    }

    @Test("SRCH-021: what the user likes and has not heard for long comes up more often, and nothing is left out")
    func weights() throws {
        let now = try order("2026-12-28T12:00").start
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        // Ten kinds, 100 albums of each.
        let kinds: [(String, (inout LibraryAlbum) -> Void, Double?)] = [
            ("plain", { _ in }, nil), ("five", { $0.rating = 5 }, nil), ("one", { $0.rating = 1 }, nil),
            ("favorite", { $0.isFavorite = true }, nil), ("today", { _ in }, 0.1), ("month", { _ in }, 30),
            ("year", { _ in }, 400), ("three", { $0.rating = 3 }, nil), ("four", { $0.rating = 4 }, nil),
            ("two", { $0.rating = 2 }, nil),
        ]
        let albums = (0..<1_000).map { album(Int64($0 + 1), kinds[$0 % 10].1) }
        let heard = Dictionary(
            uniqueKeysWithValues: (0..<1_000).compactMap { i in kinds[i % 10].2.map { (Int64(i + 1), ago($0)) } })
        var top: [String: Int] = [:]
        for week in 0..<40 {
            var order = SuggestedOrder(now: now.addingTimeInterval(Double(week) * 7 * 86_400), calendar: Self.calendar)
            // As many days since as in the first week.
            order.heard = heard.mapValues { $0.addingTimeInterval(Double(week) * 7 * 86_400) }
            let all = ids(albums, order)
            #expect(Set(all).count == 1_000)
            for id in all.prefix(100) { top[kinds[Int(id - 1) % 10].0, default: 0] += 1 }
        }
        func times(_ kind: String) -> Double { Double(top[kind] ?? 0) / Double(top["plain"]!) }
        #expect((1.6...2.3).contains(times("five")) && (1.2...1.8).contains(times("four")))
        #expect((1.2...1.8).contains(times("favorite")) && (1.2...1.8).contains(times("year")))
        #expect((0.8...1.2).contains(times("three")) && (0.8...1.2).contains(times("month")))
        #expect((0.1...0.4).contains(times("one")) && (0.1...0.4).contains(times("today")))
        #expect((0.35...0.65).contains(times("two")))
    }

    @Test("SRCH-021: the same artist does not come again within four places, when others are near")
    func spread() {
        let artists = ["a", "a", "a", "b", "a", "c", "d", "b", "e", "f", "a"]
        let order = SuggestedOrder.spread(Array(artists.indices), limit: 50) { artists[$0] }
        #expect(order.sorted() == Array(artists.indices))
        #expect(order.map { artists[$0] }.prefix(8) == ["a", "b", "c", "d", "a", "b", "e", "f"])
        // With one artist, or none known, the order is kept.
        #expect(SuggestedOrder.spread(Array(0..<200), limit: 200) { _ in "a" } == Array(0..<200))
        #expect(SuggestedOrder.spread(Array(0..<9), limit: 5) { _ in nil } == Array(0..<5))
    }

    @Test("SRCH-021: a search uses the order, without numbers and without a best match")
    func search() async throws {
        let albums = (1...30).map { album($0) }
        let index = await SearchIndex.build(albums, [])
        let today = try order("2026-12-28T12:00")
        func run(_ text: String, saved: [SavedSearch] = []) async throws -> SearchResults {
            try await Search.run(text, in: index, choices: [], saved: saved, suggested: today)
        }
        let results = try await run("genre:rock sort:suggested")
        let expected = ids(albums, today).map { "album:\($0)" }
        #expect(results.albums.map(\.key) == expected && results.top == nil && results.fields.isEmpty)
        // Artists follow their albums.
        #expect(results.artists.map(\.key) == ids(albums, today).map { "artist:artist \($0)" })
        let saved = [SavedSearch(id: 1, name: "Rock", text: "genre:rock sort:suggested")]
        #expect(try await run("saved:rock", saved: saved).albums.map(\.key) == expected)
        #expect(try await run("artist sort:sugg").isSorted == false)
        await #expect(throws: SearchQuery.misunderstood) { try await run("sort:suggested.desc") }
        // It is not something to search for.
        #expect(try await run("suggested:1").isEmpty)
    }

    @Test("SRCH-021: playing an album moves it the next day, not at once")
    func playing() async throws {
        let folder = try TestFolder()
        try folder.album("music/Blue", seed: 10, title: "Blue")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let store = try LibraryStore(path: folder.databaseURL.path)
        let track = try #require(try await library.tracks().first)
        let (today, tomorrow) = (try order("2026-12-28T12:00"), try order("2026-12-29T12:00"))
        try await store.addPlay(track.id, at: today.start.addingTimeInterval(-86_400))
        try await store.addPlay(track.id, at: today.start.addingTimeInterval(3_600))
        let id = try #require(track.albumID)
        #expect(try await store.lastHeard(before: today.start) == [id: today.start.addingTimeInterval(-86_400)])
        #expect(try await store.lastHeard(before: tomorrow.start) == [id: today.start.addingTimeInterval(3_600)])
    }

    @Test(
        "SRCH-021: the order is a visible part of the search",
        arguments: [
            ("genre:rock", "genre:rock sort:suggested"), ("sort:year.asc  genre:rock", "genre:rock sort:suggested"),
            ("genre:\"hard  rock\" sort:year bpm:0 ", "genre:\"hard  rock\" bpm:0 sort:suggested"), ("", "sort:suggested"),
            ("genre:rock sort:", "genre:rock sort: sort:suggested"), ("\"sort:year\"", "\"sort:year\" sort:suggested"),
        ])
    func text(_ text: String, _ varied: String) {
        #expect(!SearchOutline.isVaried(text) && SearchOutline.setVaried(true, text) == varied)
        #expect(SearchOutline.isVaried(varied) && SearchOutline.setVaried(true, varied) == varied)
        #expect(!SearchOutline.isVaried(SearchOutline.setVaried(false, varied)))
    }

    @Test("SRCH-021: varying is suggested for searches with only operators and no order")
    func suits() {
        for text in ["genre:rock", "bpm:73-113 -genre:rock", "kind:album rating:5"] { #expect(SearchOutline.suitsVarying(text)) }
        for text in ["blue", "blue genre:rock", "genre:rock sort:year", "saved:rock genre:jazz", "", "genre:"] {
            #expect(!SearchOutline.suitsVarying(text))
        }
    }
}
