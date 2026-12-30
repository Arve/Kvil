import Foundation
import Testing

@testable import KvilLibrary
@testable import KvilUI

@MainActor
struct ResultsTableTests {
    private func album(_ id: Int64, _ title: String) -> LibraryAlbum {
        LibraryAlbum(
            id: id, title: title, artist: "Jan", isCompilation: false, isInferred: false, isSingle: false,
            hasNumberClash: false, trackCount: 1, genres: [], date: nil, isFavorite: false)
    }
    private func track(_ id: Int64, _ title: String) -> LibraryTrack {
        LibraryTrack(
            id: id, path: "/m/\(id).flac", title: title, artist: "Jan", album: "Alpha", genre: nil, trackNumber: 1,
            format: "FLAC", isLossless: true, duration: 270, albumID: 1, taggingFidelity: .tagged, fidelityReason: "",
            isMeasured: true)
    }
    private func text(_ results: SearchResults, top count: Int = 100) -> String {
        ResultsTable.text(results, top: count) { _ in 3 }
    }

    @Test("SRCH-022: the values that are shown get a column each, and a missing one an empty cell")
    func values() {
        var results = SearchResults()
        results.kind = .album
        results.albums = [.album(album(1, "Alpha")), .album(album(2, "Beta")), .album(album(3, "Gamma"))]
        results.fields = [.dynamics, .year, .played]
        results.values = [
            results.albums[0].id: [13.444, 1984, 1_234], results.albums[1].id: [nil, 1990, nil],
        ]
        // Decimals with a point, and no space in large numbers.
        #expect(text(results) == """
            Album\tArtist\tdynamics\tyear\tplayed
            Alpha\tJan\t13.44\t1984\t1234
            Beta\tJan\t\t1990\t
            Gamma\tJan\t\t\t

            """)
        #expect(text(results, top: 1).split(separator: "\n").count == 2)
        #expect(text(results, top: 0).split(separator: "\n").count == 1)
    }

    @Test("SRCH-022: measured values have two decimals, and what is counted has none")
    func precision() {
        var results = SearchResults()
        results.kind = .album
        results.albums = [.album(album(1, "Alpha"))]
        let measured: [SearchField] = [
            .bpm, .dynamics, .range, .il, .peak, .attenuation, .bass, .brightness, .hardness, .busyness,
        ]
        results.fields = measured + [.year, .rating, .length, .added]
        results.values = [results.albums[0].id: measured.map { _ in -1.256 } + [1984, 4, 270, 12.4]]
        let cells = text(results).split(separator: "\n")[1].split(separator: "\t").dropFirst(2)
        #expect(Array(cells) == measured.map { _ in "-1.26" } + ["1984", "4", "4:30", "12"])
        // The page itself is easier to read.
        #expect(HitValues.text([.peak, .bpm], [-1.256, 113.42]) == "peak -1.3 · bpm 113")
    }

    @Test("SRCH-022: without a kind there is a table for each, in the order of the page")
    func kinds() {
        var results = SearchResults()
        #expect(text(results).isEmpty)
        results.tracks = [.track(track(1, "One")), .track(track(2, "Two"))]
        results.artists = [.artist(1, name: "Jan"), .artist(nil, name: "Eva")]
        #expect(text(results, top: 1) == "Title\tArtist\tAlbum\tLength\nOne\tJan\tAlpha\t4:30\n\nArtist\tAlbums\nJan\t3\n")
        results.kind = .genre
        results.genres = [.genre("Jazz")]
        #expect(text(results) == "Genre\tAlbums\nJazz\t3\n")
    }

    @Test("SRCH-022: a length that was asked for is there once, and a tag cannot move the table")
    func cells() {
        var results = SearchResults()
        results.kind = .track
        results.tracks = [.track(track(1, "A\tB\r\nC\u{0}\u{2028}D"))]
        results.fields = [.length]
        results.values = [results.tracks[0].id: [270]]
        #expect(text(results) == "Title\tArtist\tAlbum\tlength\nA B C D\tJan\tAlpha\t4:30\n")
    }
}
