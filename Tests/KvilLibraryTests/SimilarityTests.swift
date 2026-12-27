import Foundation
import Testing

@testable import KvilLibrary

/// Pretends that a track was analysed. `style` moves every feature, `variation` tells tracks apart.
private func sound(_ style: Float, _ variation: Float = 0, tempo: Float = 0) -> Sound {
    var sound = Sound()
    for (i, feature) in Sound.Feature.allCases.enumerated() {
        sound[feature] = 1 + style * (i % 2 == 0 ? 1 : -0.4) + variation * 0.05
    }
    (sound[.seconds], sound[.tempo], sound[.beat]) = (240, tempo, 0.5)
    return sound
}

/// Forty albums from calm (1) to intense (40), with ids in that order.
private func scale(_ count: Int = 40) -> [SimilarityIndex.Album] {
    (1...count).map { i in
        SimilarityIndex.Album(id: Int64(i), sounds: (0..<4).map { sound(Float(i) / 40, Float($0)) })
    }
}

private func album(
    _ id: Int64, _ title: String? = nil, artist: Int64? = nil, isSingle: Bool = false
) -> LibraryAlbum {
    LibraryAlbum(
        id: id, title: title ?? "Album \(id)", artist: artist.map { "Artist \($0)" },
        isCompilation: artist == nil, isInferred: false, isSingle: isSingle, hasNumberClash: false,
        trackCount: 1, genres: [], isFavorite: false, artistID: artist)
}

struct SimilarityIndexTests {
    @Test("REC-001: the nearest in sound come first, and the far ones not at all")
    func order() {
        let index = SimilarityIndex(scale())
        let nearest = index.nearest(to: 20)
        #expect(Set(nearest.prefix(4)) == [18, 19, 21, 22])
        #expect(!nearest.contains(20) && !nearest.contains(1) && !nearest.contains(40))
        #expect(index.nearest(to: 999).isEmpty)
    }

    @Test("REC-004: an album unlike all others has no row, and a small library has none")
    func nothing() {
        var albums = scale()
        var odd = sound(0.5)
        for (i, feature) in Sound.Feature.allCases.enumerated() where i % 3 == 0 { odd[feature] = 30 }
        odd[.seconds] = 240
        albums.append(.init(id: 100, sounds: [odd, odd]))
        #expect(SimilarityIndex(albums).nearest(to: 100).isEmpty)
        #expect(SimilarityIndex(scale(29)).nearest(to: 10).isEmpty)
        #expect(SimilarityIndex([]).nearest(to: 1).isEmpty)
    }

    @Test("REC-002: tempo counts, but half and double are the same")
    func tempo() {
        // The same sound throughout, so that only the tempo differs.
        let albums = (1...40).map { i in
            let tempo: Float = i <= 12 ? 70 : i <= 24 ? 140 : 100
            return SimilarityIndex.Album(
                id: Int64(i), sounds: (0..<4).map { sound(Float(i % 4) / 40, Float($0), tempo: tempo) })
        }
        let nearest = SimilarityIndex(albums).nearest(to: 1)
        #expect(nearest.contains { (13...24).contains($0) })
        #expect(!nearest.contains { $0 > 24 })
    }

    @Test("REC-003, REC-009: one album by each artist, no singles, no copies and none that were removed")
    func row() {
        var similar = SimilarAlbums()
        similar.nearest = Array(2...20)
        similar.rejected = [5]
        let albums = [
            album(1, "Rites", artist: 1), album(2, "rites", artist: 1),  // The same album again
            album(3, artist: 1), album(4, artist: 1), album(5, artist: 5), album(6, artist: 6),
            album(7, artist: 6), album(8, isSingle: true), album(9), album(10),
        ]
        let row = similar.row(for: albums[0], among: albums)
        #expect(row.map(\.id) == [3, 6, 9, 10])
        #expect(similar.row(for: albums[0], among: albums, limit: 2).map(\.id) == [3, 6])
    }
}

extension SimilarityIndexTests {
    @Test("REC-004: a short row is filled up to six with albums just past the limit, and no other row is")
    func filled() {
        let albums = (1...30).map { album($0, artist: $0) }
        func row(_ near: ClosedRange<Int64>, _ limit: Int = 10, rejected: Set<Int64> = []) -> [Int64] {
            var similar = SimilarAlbums()
            (similar.nearest, similar.further, similar.rejected) = (Array(near), Array(20...30), rejected)
            return similar.row(for: albums[0], among: albums, limit: limit).map(\.id)
        }
        #expect(row(2...3) == [2, 3, 20, 21, 22, 23])
        #expect(row(2...3, rejected: [3, 20]) == [2, 21, 22, 23, 24, 25])
        #expect(row(2...7) == Array(2...7) && row(2...9) == Array(2...9))
        #expect(row(2...15) == Array(2...11))
        #expect(row(2...3, 1) == [2])
    }

    @Test("REC-004: those that fill a row come after the nearest, and are not far away")
    func margin() {
        let index = SimilarityIndex(scale())
        for id in Int64(1)...40 {
            let (nearest, further) = index.matches(to: id)
            #expect(nearest == index.nearest(to: id))
            #expect(Set(nearest).isDisjoint(with: further) && !further.contains(id))
            // In a scale from calm to intense, further away in the list is further away in sound.
            let reach = nearest.map { abs($0 - id) }.max() ?? 0
            #expect(further.allSatisfy { abs($0 - id) <= reach + 3 })
        }
    }

    @Test("REC-014: artists that are never recommended leave the row, and the next ones follow")
    func unwanted() {
        var similar = SimilarAlbums()
        similar.nearest = Array(2...20)
        let albums = [
            album(1, artist: 1), album(2, artist: 2), album(3, artist: 3), album(4, artist: 2), album(5),
            album(6, artist: 1), album(7, artist: 7),
        ]
        #expect(similar.row(for: albums[0], among: albums, limit: 3).map(\.id) == [2, 3, 5])
        #expect(similar.row(for: albums[0], among: albums, without: [2], limit: 3).map(\.id) == [3, 5, 6])
        // Also on the artist's own page, where others are still shown.
        #expect(similar.row(for: albums[0], among: albums, without: [1, 2]).map(\.id) == [3, 5, 7])
    }
}

struct SimilarAlbumsTests {
    /// Forty albums with two tracks each, as if they had been scanned and analysed.
    private func library(_ folder: TestFolder) async throws -> Library {
        let library = try folder.library()
        try await library.store.fill(scale())
        return library
    }

    @Test("REC-005: Not Similar removes the pair in both directions, and can be undone")
    func rejecting() async throws {
        let folder = try TestFolder()
        let library = try await library(folder)
        #expect(await library.similarAlbums(to: 20).nearest.contains(21))
        await library.setNotSimilar(21, 20, true)
        await library.setNotSimilar(20, 21, true)
        #expect(await library.similarAlbums(to: 20).rejected == [21])
        #expect(await library.similarAlbums(to: 21).rejected == [20])
        #expect(await library.similarAlbums(to: 19).rejected.isEmpty)
        // It is still there after a restart.
        #expect(await (try folder.library()).similarAlbums(to: 20).rejected == [21])
        await library.setNotSimilar(20, 21, false)
        #expect(await library.similarAlbums(to: 21).rejected.isEmpty)
        await library.setNotSimilar(20, 20, true)
        await library.setNotSimilar(20, 999, true)
        #expect(await library.similarAlbums(to: 20).rejected.isEmpty)
    }

    @Test("REC-005: Not Similar survives a rescan and the merging of albums")
    func merging() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, count: 4)
        try folder.album("music/Two", seed: 20, count: 2, title: "Other")
        try folder.album("music/Three", seed: 30, count: 3, title: "Third")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        func id(_ title: String) async throws -> Int64 {
            try #require(try await library.albums().first { $0.title == title }).id
        }
        let (one, two, three) = (try await id("Rites"), try await id("Other"), try await id("Third"))
        await library.setNotSimilar(two, three, true)
        await library.setNotSimilar(one, two, true)
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.similarAlbums(to: two).rejected == [one, three])

        await library.overrideGrouping(
            of: [folder.file("music/One").path, folder.file("music/Two").path], as: .sameAlbum)
        #expect(try await library.albums().count == 2)
        #expect(await library.similarAlbums(to: three).rejected == [one])
        #expect(await library.similarAlbums(to: one).rejected == [three])
    }

    @Test("REC-013: ratings, favorites and listening do not change what is similar")
    func independent() async throws {
        let folder = try TestFolder()
        let library = try await library(folder)
        let before = await library.similarAlbums(to: 20).nearest
        await library.toggleRating(21, 1)
        await library.setFavorite(35, true)
        await library.recordPlay(3)
        #expect(await library.similarAlbums(to: 20).nearest == before)
        #expect(await (try folder.library()).similarAlbums(to: 20).nearest == before)
    }

    @Test("REC-001: albums count when half of their tracks are analysed, and new ones join")
    func progress() async throws {
        let folder = try TestFolder()
        let library = try await library(folder)
        try await library.store.script("DELETE FROM sounds WHERE track_id IN (1901, 1902, 2101)")
        let some = await library.similarAlbums(to: 20).nearest
        #expect(!some.contains(19) && some.contains(21))
        #expect(await library.similarAlbums(to: 19).nearest.isEmpty)
        try await library.store.script(
            "INSERT INTO sounds SELECT 1901, features FROM sounds WHERE track_id = 2001")
        #expect(await library.similarAlbums(to: 20).nearest.contains(19))
    }
}

extension LibraryStore {
    fileprivate func script(_ sql: String) throws { try db.script(sql) }

    /// Tracks are numbered from a hundred times the album.
    fileprivate func fill(_ albums: [SimilarityIndex.Album]) throws {
        try db.transaction {
            for album in albums {
                try db.run(
                    """
                    INSERT INTO albums (id, title, is_compilation, is_inferred, is_single, has_number_clash)
                    VALUES (?, 'Album', 0, 0, 0, 0)
                    """, album.id)
                for (i, sound) in album.sounds.prefix(2).enumerated() {
                    let track = album.id * 100 + Int64(i) + 1
                    try db.run(
                        """
                        INSERT INTO tracks (id, path, folder, size, modified, added_at, album_id)
                        VALUES (?, ?, '/m', 1, 1, 0, ?)
                        """, track, "/m/\(track).flac", album.id)
                    try db.run("INSERT INTO sounds VALUES (?, ?)", track, sound.data)
                }
            }
        }
    }
}
