import Foundation
import Testing

@testable import MusicaLibrary

private func album(_ id: Int64, _ title: String, _ artist: String) -> LibraryAlbum {
    LibraryAlbum(
        id: id, title: title, artist: artist, isCompilation: false, isInferred: false,
        isSingle: false, hasNumberClash: false, trackCount: 1, genres: [], isFavorite: false)
}

private func track(_ id: Int64, _ title: String, _ artist: String, _ album: String) -> LibraryTrack {
    LibraryTrack(
        id: id, path: "/m/\(id).flac", title: title, artist: artist, album: album,
        isLossless: true, albumID: 1, taggingFidelity: .tagged, fidelityReason: "",
        isMeasured: false)
}

struct SearchTests {
    private let albums = [
        album(1, "Kind of Blue", "Miles Davis"), album(2, "Blue Train", "John Coltrane"),
        album(3, "Blue", "Joni Mitchell"), album(4, "Début", "Björk"),
        album(5, "Back in Black", "AC/DC"),
    ]
    private let tracks = [
        track(1, "Blue in Green", "Miles Davis", "Kind of Blue"),
        track(2, "So What", "Miles Davis", "Kind of Blue"),
    ]

    private func search(
        _ text: String, regex: Bool = false, _ choices: [SearchChoice] = []
    ) async throws -> SearchResults {
        try await Search.run(
            text, usesRegex: regex, in: await SearchIndex.build(albums, tracks), choices: choices)
    }
    private func ids(_ hits: [SearchHit]) -> [String] { hits.map(\.key) }

    @Test("SRCH-001: exact names come first, then beginnings, then words")
    func ranking() async throws {
        let results = try await search("blue")
        #expect(ids(results.albums) == ["album:3", "album:2", "album:1"])
        #expect(ids(results.tracks) == ["track:1", "track:2"])
        #expect(results.top == .album(albums[2]))
    }

    @Test("SRCH-001: case, accents, punctuation and word order do not matter",
        arguments: [("DEBUT", 4), ("bjork deb", 4), ("ac dc", 5), ("davis kind", 1), ("lue tra", 2)])
    func folding(_ text: String, _ id: Int) async throws {
        #expect(ids(try await search(text).albums) == ["album:\(id)"])
    }

    @Test("Nothing is found for blank or unknown text")
    func nothing() async throws {
        #expect(try await search("  ").isEmpty)
        #expect(try await search("zzz").isEmpty)
    }

    @Test("SRCH-002: a remembered choice beats a stricter match, also for shorter and longer text")
    func memory() async throws {
        let choice = [SearchChoice(query: "blue", item: "album:1", count: 1)]
        for text in ["blue", "blu", "blue "] {
            #expect(try await search(text, choice).top == .album(albums[0]))
        }
        // It must still match what is typed.
        #expect(ids(try await search("blue train", choice).albums) == ["album:2"])
        // A choice for exactly this text beats many for a longer one.
        let both = choice + [SearchChoice(query: "blue t", item: "album:2", count: 50)]
        #expect(try await search("blue", both).top == .album(albums[0]))
    }

    @Test("SRCH-003: regular expressions ignore case, and invalid ones are explained")
    func regex() async throws {
        #expect(ids(try await search("^blue$", regex: true).albums) == ["album:3"])
        #expect(ids(try await search("^b.*k$", regex: true).albums) == ["album:5", "album:4"])
        await #expect(throws: SearchError.self) { try await search("(", regex: true) }
    }

    @Test("SRCH-002: choices are stored, and results follow changes in the library")
    func stored() async throws {
        let folder = try TestFolder()
        try folder.album("music/Blue", seed: 10, title: "Blue")
        try folder.album("music/Blue Train", seed: 20, title: "Blue Train")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let results = try await library.search("blue")
        #expect(results.albums.count == 2)
        await library.rememberChoice(results.albums[1], for: "Blue")
        #expect(try await library.search("blue").top == results.albums[1])

        try folder.album("music/Blue Note", seed: 30, title: "Blue Note")
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.search("blue").albums.count == 3)
    }

    @Test("PERF-002: search stays quick with 100,000 tracks")
    func speed() async throws {
        let many = (0..<100_000).map {
            track(Int64($0), "Track \($0) of nothing", "Artist \($0 % 3_000)", "Album \($0 % 10_000)")
        }
        let index = await SearchIndex.build(albums, many)
        let start = ContinuousClock.now
        let results = try await Search.run("nothing 777", usesRegex: false, in: index, choices: [])
        #expect(!results.tracks.isEmpty)
        // Generous, because tests run unoptimised and beside each other.
        #expect(start.duration(to: .now) < .seconds(5))
        print("Search in 100,000 tracks took \(start.duration(to: .now))")
    }

    @Test("KEY-001: typing finds the closest name")
    func closest() {
        let names = ["ABBA", "Björk", "The Beatles", "Miles Davis"]
        #expect(closestMatch("bj", in: names) == 1)
        #expect(closestMatch("bea", in: names) == 2)
        #expect(closestMatch("bz", in: names) == 2)
        #expect(closestMatch("zz", in: names) == 3)
        #expect(closestMatch("", in: names) == nil)
        #expect(closestMatch("a", in: []) == nil)
    }
}
