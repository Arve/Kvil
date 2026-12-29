import Foundation
import Testing

@testable import KvilLibrary

@Suite("What Home remembers")
struct HomeRowTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return calendar
    }()
    /// Noon on a day of January 2027, or later.
    private func day(_ number: Int, _ hour: Int = 12) -> Date {
        Self.calendar.date(from: DateComponents(year: 2027, month: 1, day: number, hour: hour))!
    }
    private func library(_ folder: TestFolder, _ albums: Int = 12) async throws -> Library {
        for i in 1...albums {
            try folder.album("music/\(i)", seed: i * 10, count: 2, title: "Album \(i)", artist: "Artist \(i)")
        }
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        return library
    }

    @Test("REC-012: an album seen on five days without being played rests for three weeks")
    func rest() {
        func isResting(_ seen: [Int], on now: Int, played: [Int] = []) -> Bool {
            Suggestions.resting(
                [1: seen.map { day($0) }],
                played.map { Heard(album: 1, date: day($0, 13), share: 0) }, now: day(now, 20)
            ) == [1]
        }
        #expect(!isResting([1, 2, 3, 4], on: 4))
        #expect(isResting([1, 2, 3, 4, 5], on: 5))
        // The days need not follow each other.
        #expect(isResting([1, 4, 9, 12, 20], on: 40))
        #expect(!isResting([1, 2, 3, 4, 5], on: 26))
        // Afterwards the count starts again.
        #expect(!isResting([1, 2, 3, 4, 5, 27, 28], on: 28))
        #expect(isResting([1, 2, 3, 4, 5, 27, 28, 29, 30, 31], on: 32))
        // Playing it, also without Home, ends the rest and the count.
        #expect(!isResting([1, 2, 3, 4, 5], on: 6, played: [5]))
        #expect(!isResting([1, 2, 3, 4, 5], on: 5, played: [3]))
        #expect(isResting([1, 2, 3, 4, 5], on: 5, played: [-20]))
    }

    @Test("REC-012: seeing an album several times in one day counts once")
    func seen() async throws {
        let folder = try TestFolder()
        let store = try await library(folder, 1).store
        let album = try #require(try await store.albums().first).id
        for (number, hour) in [(1, 8), (1, 23), (2, 0), (2, 1), (4, 9)] {
            try await store.addSuggestionsSeen([album, 9_999], at: day(number, hour), calendar: Self.calendar)
        }
        #expect(try await store.suggestionsSeen() == [album: [day(1, 8), day(2, 0), day(4, 9)]])
    }

    @Test("REC-012: an album that rests is not in the row, and nothing else changes for it")
    func restingInRow() async throws {
        let folder = try TestFolder()
        let library = try await library(folder)
        let first = try #require(await library.suggestions(now: day(9), seed: 1).first)
        for number in 1...5 { await library.suggestionsSeen([first], at: day(number)) }
        let row = await library.suggestions(now: day(9), seed: 1)
        #expect(row.count == 11 && !row.contains(first))
        #expect(await library.suggestions(now: day(60), seed: 1).count == 12)
        #expect(try await library.suggestedLess().isEmpty)
        #expect(try await library.albums().count == 12)
    }

    @Test("REC-011: 'suggest less often' survives a rescan and the merging of albums, and can be undone")
    func less() async throws {
        let folder = try TestFolder()
        let library = try await library(folder, 3)
        let albums = try await library.albums()
        let one = try #require(albums.first { $0.title == "Album 1" }).id
        let two = try #require(albums.first { $0.title == "Album 2" }).id
        for id in [one, one, 9_999] { await library.setSuggestedLess(id, true) }
        try await library.store.addSuggestionsSeen([one, two], at: day(1))
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.suggestedLess() == [one])

        // Whichever of the two is kept.
        await library.setSuggestedLess(two, true)
        await library.setSuggestedLess(one, false)
        #expect(try await library.suggestedLess() == [two])
        await library.overrideGrouping(of: [folder.file("music/1").path, folder.file("music/2").path], as: .sameAlbum)
        let merged = try #require(try await library.albums().first { $0.trackCount == 4 }).id
        #expect(try await library.store.suggestionsSeen()[merged] == [day(1)])
        #expect(try await library.suggestedLess() == [merged])
        await library.setSuggestedLess(merged, false)
        #expect(try await library.suggestedLess().isEmpty)
    }

    @Test("REC-011: albums suggested less often give way to others")
    func lessOften() async throws {
        let folder = try TestFolder()
        let library = try await library(folder, 24)
        let albums = Set(try await library.albums().prefix(4).map(\.id))
        func rows() async -> Int {
            var count = 0
            for seed in UInt64(1)...10 {
                count += Set(await library.suggestions(now: day(9), seed: seed)).intersection(albums).count
            }
            return count
        }
        #expect(await rows() > 20)
        for album in albums { await library.setSuggestedLess(album, true) }
        #expect(await rows() == 0)
    }

    @Test("REC-011, REC-012: a library from before is upgraded, and keeps its listening")
    func upgrade() async throws {
        let folder = try TestFolder()
        try folder.writeData("db/empty", Data())
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<16] { try old.script(migration) }
            try old.script(
                """
                INSERT INTO albums (id, is_compilation, is_inferred, is_single, has_number_clash)
                    VALUES (1, 0, 0, 0, 0);
                INSERT INTO tracks (id, path, folder, size, modified, added_at, album_id)
                    VALUES (7, '/m/1.flac', '/m', 1, 5, 0, 1);
                INSERT INTO ratings VALUES (1, 4);
                INSERT INTO listens VALUES ('5588F301-1FBB-448A-80F7-A98D1565D024', 7, 10, 'chosen', 0, 9, 8, 9, 'finished');
                PRAGMA user_version = 16;
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.albums().map(\.rating) == [4])
        #expect(try await store.listens().map(\.finishedTracks) == [9])
        #expect(try await store.suggestedLess().isEmpty)
        #expect(try await store.suggestionsSeen().isEmpty)
        try await store.setSuggestedLess(1, true)
        #expect(try await store.suggestedLess() == [1])
    }
}
