import Foundation
import Testing

@testable import KvilLibrary

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func album(
    _ id: Int64, _ title: String, _ artist: String, _ genres: [String] = [], year: String? = nil,
    change: (inout LibraryAlbum) -> Void = { _ in }
) -> LibraryAlbum {
    var album = LibraryAlbum(
        id: id, title: title, artist: artist, isCompilation: false, isInferred: false, isSingle: false,
        hasNumberClash: false, trackCount: 1, genres: genres, date: year, isFavorite: false)
    change(&album)
    return album
}

private func track(
    _ id: Int64, _ title: String, on album: Int64, minutes: Double = 4, format: String = "FLAC", genre: String? = nil
) -> LibraryTrack {
    LibraryTrack(
        id: id, path: "/m/\(id).flac", title: title, artist: nil, album: "Album \(album)", genre: genre,
        trackNumber: Int(id), format: format, isLossless: format == "FLAC", duration: minutes * 60, albumID: album,
        taggingFidelity: .tagged, fidelityReason: "", isMeasured: true)
}

@Suite("Search operators")
struct SearchOperatorTests {
    private let albums = [
        album(1, "Kind of Blue", "Miles Davis", ["Jazz"], year: "1959") {
            ($0.rating, $0.isFavorite) = (5, true)
            $0.lastPlayed = now.addingTimeInterval(-10 * 86_400)
            $0.languages = AlbumLanguages("zxx")
        },
        album(2, "Blue Rock", "The Band", ["Rock", "Blues"], year: "1997") {
            $0.originalDate = "1970"
            $0.addedAt = now.addingTimeInterval(-3 * 86_400)
            $0.languages = AlbumLanguages("en")
        },
        album(3, "Of Blue Kind", "Someone") { $0.addedAt = now.addingTimeInterval(-60 * 86_400) },
        album(4, "Loud", "The Band", ["Hard Rock"], year: "2005") { $0.rating = 2 },
    ]
    private let tracks = [
        track(1, "One", on: 1, minutes: 9), track(2, "Two", on: 1, minutes: 12),
        track(3, "Three", on: 2, format: "MP3", genre: "Blues"), track(4, "Four", on: 2, genre: "Rock"),
        track(5, "Five", on: 3, format: "MP3"),
        track(6, "Six", on: 4), track(7, "Seven", on: 4), track(8, "Eight", on: 4),
    ]
    private let measurements: [Int64: TrackMeasurements] = [
        1: .init(bpm: 0, dynamics: 14, range: 12, il: 22, bass: 10),
        2: .init(bpm: 60, dynamics: 16, range: 14, il: 24, bass: 20),
        3: .init(bpm: 73, dynamics: 10, range: 6, il: 14, bass: 50),
        4: .init(bpm: 113.4, dynamics: 12, range: 7, il: 12, bass: 60),
        6: .init(bpm: 140, dynamics: 5, range: 3, il: 7, bass: 90),
        7: .init(bpm: 150, dynamics: 6, range: 3, il: 8, bass: 95),
        8: .init(bpm: 80, dynamics: 7, range: 3, il: 9, bass: 85),
    ]

    private func search(_ text: String, saved: [SavedSearch] = []) async throws -> SearchResults {
        try await Search.run(
            text, in: await SearchIndex.build(albums, tracks), choices: [], measurements: measurements, target: -16,
            now: now, saved: saved)
    }
    private func found(_ text: String, _ kind: SearchKind = .album) async throws -> [Int] {
        try await search(text)[kind].map { Int($0.key.split(separator: ":")[1])! }
    }

    @Test(
        "SRCH-011, SRCH-013, SRCH-016: albums by operators",
        arguments: [
            // Text, with any of several, and without what is left out.
            ("genre:rock", [2, 4]), ("GENRE:Rock", [2, 4]), ("genre:rock,jazz", [1, 2, 4]), ("genre:,rock", [2, 4]), ("genre:\"hard rock\"", [4]),
            ("-genre:rock", [1, 3]), ("artist:band blue", [2]), ("artist:band -album:loud", [2]),
            ("genre:rock genre:blues", [2]), ("genre:/^rock$/", [2]), ("title:six", []), ("title:one", [1]),
            // Numbers. The original year counts.
            ("year:1970", [2]), ("year:1959-1970", [1, 2]), ("year:1970-1959", [1, 2]), ("year:>1970", [4]),
            ("year:<1970", [1]), ("year:1959,2005", [1, 4]), ("-year:>1960", [1, 3]),
            // What the user has said.
            ("rating:5", [1]), ("rating:none", [2, 3]), ("rating:>1", [1, 4]), ("-rating:5", [2, 3, 4]),
            ("favorite:yes", [1]), ("favorite:no", [2, 3, 4]), ("language:english", [2]), ("language:instrumental", [1]),
            ("played:never", [2, 3, 4]), ("played:2w", [1]), ("played:<1w", []), ("added:<1w", [2]), ("added:>1m", [3]),
            ("-played:never", [1]),
            // Half of the tracks is enough, and less is not.
            ("format:mp3", [2, 3]), ("format:lossless", [1, 2, 4]), ("length:>8", [1]), ("bpm:>113", [2, 4]),
            ("bpm:80", []), ("bpm:73-113", [2]), ("bpm:140-160", [4]), ("bpm:>113 bpm:<120", [2]),
            // No clear beat is not a slow one.
            ("bpm:0", [1]), ("bpm:<73", [1]), ("-bpm:0", [2, 3, 4]), ("-format:mp3", [1, 4]), ("-bpm:>100", [1, 3]),
            // The album's own loudness and dynamics. A higher number is quieter.
            ("il:>15", [1]), ("il:<12", [4]), ("il:-7", [4]), ("attenuation:>8", [4]), ("attenuation:0", [1]),
            ("dynamics:15", [1]), ("dynamics:<11.1", [2, 4]), ("dynamics:<11", [4]), ("bass:>80", [4]), ("range:>10", [1]),
        ])
    func albums(_ text: String, _ expected: [Int]) async throws {
        #expect(try await found(text).sorted() == expected)
    }

    @Test(
        "SRCH-011: lengths are written in seconds, minutes and hours",
        arguments: [
            ("<45s", [40]), ("45s", [45]), (">1m", [209, 210, 269, 270, 300, 600, 4_000]), ("<1m", [40, 45]), (">1h", [4_000]),
            (">4:30", [300, 600, 4_000]), (">4m30s", [300, 600, 4_000]), (">4m30", [300, 600, 4_000]), (">1:06:39", [4_000]),
            ("1h6m40s", [4_000]), ("1:06:40", [4_000]), ("3m-5m", [209, 210, 269, 270, 300]), ("3-5m", [209, 210, 269, 270, 300]),
            ("5m-3", [209, 210, 269, 270, 300]), ("40-45s", [40, 45]), ("40s-1m", [40, 45, 60]), ("5m-", [300, 600, 4_000]),
            // To the nearest minute, or to the second.
            ("4m", [210, 269]), ("4", [210, 269]), ("4:30", [270]), ("4.5", [270]), ("4.5m", [270]), ("1m,45s", [40, 45, 60]),
            // As before, a number alone is in minutes.
            (">5", [600, 4_000]), ("3-5", [209, 210, 269, 270, 300]), (">4:", [269, 270, 300, 600, 4_000]),
        ])
    func lengths(_ text: String, _ expected: [Int]) async throws {
        let lengths = [40.0, 45.4, 60, 209, 210, 269, 270.4, 300, 600, 4_000]
        let tracks = lengths.map { track(Int64($0.rounded()), "Song", on: 1, minutes: $0 / 60) }
        let index = await SearchIndex.build([album(1, "Songs", "Someone")], tracks)
        let results = try await Search.run("kind:track length:" + text, in: index, choices: [], measurements: [:], target: -16, now: now, saved: [])
        #expect(results[.track].map { Int($0.key.split(separator: ":")[1])! }.sorted() == expected)
        #expect(results.fields == [.length] && results.values.values.allSatisfy { $0.first??.rounded() == $0.first ?? nil })
    }

    @Test("SRCH-012: lengths that cannot be understood are reported", arguments: [
        "4x", "4s30", "30s4m", "4:75", "4:3.5", "1:2:3:4", ":30", "m", "4mm", "3m-x", "1h2h",
    ])
    func wrongLengths(_ text: String) async {
        await #expect(throws: SearchQuery.misunderstood) { try await search("length:" + text) }
    }

    @Test("SRCH-011: m is still months for an age")
    func months() async throws {
        #expect(try await found("added:>1m") == [3])
        await #expect(throws: SearchQuery.misunderstood) { try await search("added:>45s") }
    }

    @Test(
        "SRCH-003, SRCH-012: words, phrases, minus and regular expressions",
        arguments: [
            ("kind blue", [1, 3]), ("\"kind of blue\"", [1]), ("“kind of blue”", [1]), ("blue -kind", [2]),
            ("blue -\"kind of\"", [2, 3]), ("/^of/", [3]), ("blue /^kind/", [1]), ("blue -/^kind/", [2, 3]),
            ("blue & rock", [2]), ("& kind", [1, 3]),
            // Unknown operators and lone signs are ordinary text.
            ("mood:blue", []), ("blue - rock", [2]), ("\"davis kind\"", []),
        ])
    func words(_ text: String, _ expected: [Int]) async throws {
        #expect(try await found(text).sorted() == expected)
    }

    @Test(
        "What is not finished being typed changes nothing",
        arguments: [
            "blue genre:", "blue -", "blue bpm:>", "blue -genre:", "blue rating:no", "blue played:nev", "blue sort:",
            "blue sort:dyn", "blue kind:", "blue kind:alb", "blue genre:,", "blue genre: &",
        ])
    func unfinished(_ text: String) async throws {
        let (typed, before) = (try await search(text), try await search("blue"))
        #expect(typed.albums == before.albums && typed.top == before.top)
    }

    @Test(
        "SRCH-012: values that cannot be understood are reported",
        arguments: [
            "bpm:fast", "bpm:73-x", "played:3q", "sort:genre", "sort:nothing", "sort:bpm.up", "kind:band", "favorite:7",
            "bpm:/a/",
        ])
    func errors(_ text: String) async {
        await #expect(throws: SearchQuery.misunderstood) { try await search(text) }
    }

    @Test("An invalid regular expression between slashes is explained")
    func invalidRegex() async {
        await #expect(throws: SearchError(message: "This is not a valid regular expression.")) {
            try await search("/(/")
        }
    }

    private static let saved: [SavedSearch] = [
        ("Rock", "genre:rock sort:year.asc"), ("Old Jazz", "genre:jazz kind:album"), ("Bass", "bass:>50"),
        ("Named", "blue -kind"), ("Mixed", "saved:rock,\"old jazz\""), ("Not loud", "-title:six"),
        ("Fast", "bpm:>113"), ("Loose", "album:loud"),
    ].enumerated().map { SavedSearch(id: Int64($0), name: $1.0, text: $1.1) }

    @Test(
        "SRCH-020: a saved search in a search, as in brackets",
        arguments: [
            ("saved:rock", [2, 4]), ("saved:ROCK rating:none", [2]), ("saved:\"old jazz\"", [1]), ("saved:named", [2]),
            ("saved:rock,\"old jazz\"", [1, 2, 4]), ("saved:mixed rating:5", [1]), ("-saved:rock", [1, 3]),
            ("blue -saved:named", [1, 3]), ("-saved:rock,\"old jazz\"", [3]), ("saved:rock saved:bass", [2, 4]),
            ("saved:rock saved:\"old jazz\"", []), ("saved:named,loose", [2, 4]),
            // One saved search joins the rest, so the same tracks must match all of it.
            ("saved:fast bass:>55", [2, 4]), ("saved:fast bass:<55", []), ("saved:\"not loud\" genre:rock", [2, 4]),
            // Not finished yet.
            ("blue saved:", [1, 2, 3]), ("blue saved:old", [1, 2, 3]), ("blue saved:\"old ja", [1, 2, 3]),
        ])
    func saved(_ text: String, _ expected: [Int]) async throws {
        let found = try await search(text, saved: Self.saved).albums
        #expect(found.map { Int($0.key.split(separator: ":")[1])! }.sorted() == expected)
    }

    @Test("SRCH-020: tracks are judged by themselves, and lacking information is told")
    func savedTracks() async throws {
        #expect(try await search("saved:fast,loose", saved: Self.saved).tracks.count == 4)
        #expect(try await search("-saved:fast", saved: Self.saved).tracks.count == 5)
        let results = try await search("blue saved:bass,rock", saved: Self.saved)
        #expect(results.albums.count == 1 && results.unknownAlbums == 1 && results.unknownFields == [.genre, .bass])
    }

    @Test("SRCH-020: the order and kind of a single saved search are used, unless the search has its own")
    func savedOrder() async throws {
        func albums(_ text: String) async throws -> [String] {
            try await search(text, saved: Self.saved).albums.map(\.key)
        }
        #expect(try await albums("saved:rock") == ["album:2", "album:4"])
        #expect(try await albums("saved:rock sort:year") == ["album:4", "album:2"])
        #expect(try await search("saved:rock -saved:named", saved: Self.saved).isSorted)
        #expect(try await search("saved:rock saved:bass", saved: Self.saved).isSorted == false)
        #expect(try await search("saved:\"old jazz\"", saved: Self.saved).kind == .album)
        #expect(try await search("saved:\"old jazz\" kind:track", saved: Self.saved).kind == .track)
    }

    @Test("SRCH-020: an unknown name, and a search that includes itself, are explained")
    func savedErrors() async {
        await #expect(throws: SearchQuery.unknownName) { try await search("saved:folk", saved: Self.saved) }
        let circle = [SavedSearch(id: 1, name: "A", text: "saved:b"), SavedSearch(id: 2, name: "B", text: "-saved:a")]
        await #expect(throws: SearchQuery.usesItself) { try await search("saved:a", saved: circle) }
    }

    @Test("SRCH-013: tracks match by themselves, and artists by their albums")
    func kindsOfHits() async throws {
        #expect(try await found("bpm:<100", .track).sorted() == [2, 3, 8])
        #expect(try await found("genre:rock", .track).sorted() == [4, 6, 7, 8])
        #expect(try await search("genre:jazz").artists.map(\.key) == ["artist:miles davis"])
        #expect(try await search("bass:>80").artists.map(\.key) == ["artist:the band"])
    }

    @Test("Matches that lack something are counted, not shown")
    func missing() async throws {
        var results = try await search("blue genre:rock")
        #expect(results.unknownAlbums == 1 && results.unknownFields == [.genre])
        results = try await search("bass:>1")
        #expect(results.unknownAlbums == 1 && results.unknownFields == [.bass])
        // Not when something else rules the album out, or nothing is lacking.
        #expect(try await search("loud genre:jazz").unknownAlbums == 0)
        #expect(try await search("bass:>1 artist:band").unknownAlbums == 0)
        #expect(try await search("-genre:rock").unknownAlbums == 0)
        #expect(try await search("rating:none").unknownAlbums == 0)
    }

    @Test(
        "SRCH-018: sorting, with what lacks the value last in both directions",
        arguments: [
            ("sort:dynamics", [1, 2, 4, 3]), ("sort:dynamics.asc", [4, 2, 1, 3]), ("sort:year", [4, 2, 1, 3]),
            ("sort:year.asc", [1, 2, 4, 3]), ("sort:il", [4, 2, 1, 3]), ("sort:attenuation", [4, 2, 1, 3]),
            ("sort:album", [2, 1, 4, 3]), ("sort:album.desc", [3, 4, 1, 2]), ("sort:artist", [1, 3, 2, 4]),
            ("sort:bass", [4, 2, 1, 3]), ("sort:rating", [1, 4, 2, 3]), ("sort:length", [2, 4, 3, 1]),
            ("genre:rock sort:bass.asc", [2, 4]), ("blue sort:year", [2, 1, 3]),
            ("sort:bpm", [1, 2, 4, 3]), ("sort:added", [2, 3, 1, 4]),
        ])
    func sorting(_ text: String, _ expected: [Int]) async throws {
        #expect(try await found(text) == expected)
    }

    @Test("SRCH-018: every group is sorted by itself, and none is the best")
    func sortedGroups() async throws {
        let results = try await search("sort:bass")
        #expect(results.top == nil && results.isSorted && results.genres.isEmpty)
        #expect(try await found("sort:bass", .track) == [7, 6, 8, 4, 3, 2, 1, 5])
        #expect(results.artists.map(\.key) == ["artist:the band", "artist:miles davis", "artist:someone"])
        // A track without a clear beat has no place among tempos.
        #expect(try await found("album:kind sort:bpm.asc", .track) == [2, 1, 5])
    }

    @Test("SRCH-019: genres that differ only in punctuation are separate results, each with its own place")
    func similarGenres() async throws {
        let albums = [
            album(1, "Low", "A", ["Hip Hop/Rap"]), album(2, "High", "B", ["Hip-Hop/Rap"]), album(3, "Middle", "C", ["Jazz"]),
            album(4, "Lowest", "D", ["jazz"]),
        ]
        let index = await SearchIndex.build(albums, (1...4).map { track($0, "Song", on: $0) })
        let genres = try await Search.run(
            "kind:genre sort:bass.desc", in: index, choices: [],
            measurements: [1: .init(bass: 10), 2: .init(bass: 90), 3: .init(bass: 50), 4: .init(bass: 5)], now: now
        ).genres
        // Capital letters make no difference, as in Genres in the sidebar.
        #expect(genres == [.genre("Hip-Hop/Rap"), .genre("Jazz"), .genre("Hip Hop/Rap")])
        #expect(Set(genres.map(\.id)).count == 3)
        #expect(SearchHit.genre("Jazz").id == SearchHit.genre("jazz").id)
    }

    @Test("SRCH-019: one kind of result, with the values that were asked for")
    func kinds() async throws {
        let genres = try await search("kind:genre")
        #expect(genres.genres.map(\.key).sorted() == ["genre:blues", "genre:hard rock", "genre:jazz", "genre:rock"])
        #expect(genres.albums.isEmpty && genres.top == nil && genres.counts == [.genre: 4])
        #expect(try await search("kind:genre rock sort:bass").genres.map(\.key) == ["genre:hard rock", "genre:rock"])
        let tracks = try await search("kind:track bass:>80 bpm:>90 sort:bass.desc")
        #expect(tracks.tracks.map(\.key) == ["track:7", "track:6"] && tracks.albums.isEmpty && tracks.artists.isEmpty)
        #expect(tracks.fields == [.bass, .bpm] && tracks.values["track:7"] == [95, 150])
        #expect(try await search("kind:artist genre:rock").artists.count == 1)
        #expect(try await search("bass:>80").top == nil)
        #expect(try await search("blue bass:<80").top != nil)
    }

    @Test("SRCH-011: sound is ranked within the library, and equal tracks share a place")
    func ranks() async throws {
        let stored = (0..<5).map { index in
            var sound = Sound()
            sound[.bass] = [1, 2, 2, 3, 9][index]
            (sound[.tempo], sound[.beat]) = (100, index == 0 ? 0.14 : 0.15)
            return StoredMeasurement(track: Int64(index), loudness: -20, sound: sound)
        }
        let result = await TrackMeasurements.all(stored + [StoredMeasurement(track: 9, loudness: -8)])
        #expect((0..<5).map { result[$0]?.bass } == [0, 37.5, 37.5, 75, 100])
        #expect(result[0]?.bpm == 0 && result[1]?.bpm == 100 && result[0]?.il == 20)
        #expect(result[9]?.il == 8 && result[9]?.bass == nil && result[9]?.bpm == nil)
    }

    @Test("SRCH-017: the dynamics score compares the peak with the loudest fifth")
    func dynamics() async throws {
        var blocks = LoudnessBlocks()
        #expect(LoudnessBlocks.loudestFifth(in: blocks.data) == nil)
        for _ in 0..<20 { blocks.add(-10) }
        for _ in 0..<80 { blocks.add(-40) }
        let loudest = try #require(LoudnessBlocks.loudestFifth(in: blocks.data))
        #expect(abs(loudest + 10) < 0.06)
        // Twice as long a loud part changes nothing, and half as long lowers it by 3 dB.
        for _ in 0..<100 { blocks.add(-40) }
        #expect(abs(try #require(LoudnessBlocks.loudestFifth(in: blocks.data)) + 13) < 0.1)
        let stored = StoredMeasurement(track: 1, loudness: -14, truePeak: -1, loudestFifth: loudest)
        let score = await TrackMeasurements.all([stored])[1]?.dynamics
        #expect(abs(try #require(score) - 8.56) < 0.06)
    }

    @Test("PERF-002: operators stay quick with 100,000 tracks")
    func speed() async throws {
        let many = (0..<10_000).map { album(Int64($0), "Album \($0)", "Artist \($0 % 3_000)", ["Rock"]) }
        let songs = (0..<100_000).map { track(Int64($0), "Track \($0)", on: Int64($0 / 10)) }
        let index = await SearchIndex.build(many, songs)
        let measured = Dictionary(
            uniqueKeysWithValues: songs.map { ($0.id, TrackMeasurements(bpm: Double($0.id % 200), bass: 50)) })
        let start = ContinuousClock.now
        let results = try await Search.run(
            "genre:rock bpm:>90 sort:bpm", in: index, choices: [], measurements: measured)
        #expect(!results.albums.isEmpty)
        // Generous, because tests run unoptimised and beside each other.
        #expect(start.duration(to: .now) < .seconds(10))
        print("Operators in 100,000 tracks took \(start.duration(to: .now))")
    }
}
