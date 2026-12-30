import Foundation
import Testing

@testable import KvilLibrary

@Suite("Searching for true peak")
struct PeakSearchTests {
    private static let peaks: [Int64: Double] = [1: -6.2, 2: -3, 3: -1, 4: 0, 5: 1.4]

    /// Each album has the track with its own number, and two that are much lower.
    private func search(_ text: String) async throws -> SearchResults {
        let albums = (1...6).map { id in
            LibraryAlbum(
                id: id, title: "Album \(id)", artist: "Jan", isCompilation: false, isInferred: false, isSingle: false,
                hasNumberClash: false, trackCount: 3, genres: [], date: nil, isFavorite: false)
        }
        func track(_ id: Int64, _ album: Int64) -> LibraryTrack {
            LibraryTrack(
                id: id, path: "/m/\(id).flac", title: "Song", artist: nil, album: nil, genre: nil, trackNumber: 1,
                format: "FLAC", isLossless: true, duration: 60, albumID: album, taggingFidelity: .tagged,
                fidelityReason: "", isMeasured: true)
        }
        let tracks = albums.flatMap { [track($0.id, $0.id), track($0.id + 10, $0.id), track($0.id + 20, $0.id)] }
        var stored = Self.peaks.map { StoredMeasurement(track: $0, loudness: -14, truePeak: $1) }
        stored += Self.peaks.keys.flatMap { id in
            [10, 20].map { StoredMeasurement(track: id + $0, loudness: -20, truePeak: -20) }
        }
        return try await Search.run(
            text, in: await SearchIndex.build(albums, tracks), choices: [],
            measurements: await TrackMeasurements.all(stored), target: -18, now: Date(), saved: [])
    }
    private func albums(_ text: String) async throws -> [Int64] {
        try await search(text).albums.map { hit in if case .album(let album) = hit { album.id } else { 0 } }
    }

    @Test(
        "SRCH-011, SRCH-013: a peak is on either side of 0, and the highest of an album counts",
        arguments: [
            ("peak:>0", [5]), ("peak:<0", [1, 2, 3]), ("peak:<-1", [1, 2]), ("peak:>-1", [4, 5]), ("peak:-1", [3]),
            ("peak:0", [4]), ("peak:-3--1", [2, 3]), ("peak:-1--3", [2, 3]), ("peak:-3-0", [2, 3, 4]),
            ("peak:-1-2", [3, 4, 5]), ("peak:0-2", [4, 5]), ("peak:-3-", [2, 3, 4, 5]), ("peak:-6.5--6", [1]),
            ("-peak:>0", [1, 2, 3, 4, 6]), ("peak:<-3,>0", [1, 5]),
        ] as [(String, [Int64])])
    func finding(_ text: String, _ expected: [Int64]) async throws {
        #expect(try await albums(text).sorted() == expected)
    }

    @Test("SRCH-018: the highest peak comes first, and the value is told")
    func sorting() async throws {
        let results = try await search("sort:peak")
        #expect(results.albums.map { $0.key } == [5, 4, 3, 2, 1, 6].map { "album:\($0)" })
        #expect(results.fields == [.peak])
        #expect(results.albums.map { results.values[$0.id]?.first ?? nil } == [1.4, 0, -1, -3, -6.2, nil])
        #expect(try await albums("sort:peak.asc") == [1, 2, 3, 4, 5, 6])
    }

    @Test("What is not finished being typed changes nothing", arguments: ["peak:", "peak:-", "peak:>", "peak:>-", "peak:<-"])
    func unfinished(_ text: String) async throws {
        #expect(try await albums("album " + text).count == 6)
    }

    @Test("A range that is not finished has no end yet")
    func unfinishedRange() async throws {
        #expect(try await albums("peak:-3--").sorted() == [2, 3, 4, 5])
    }

    @Test("Values that cannot be understood are reported", arguments: ["peak:loud", "peak:--1", "peak:>--1", "peak:-x", "peak:1-2-3"])
    func errors(_ text: String) async {
        await #expect(throws: SearchQuery.misunderstood) { try await search(text) }
    }
}
