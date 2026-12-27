import Foundation
import Testing

@testable import KvilLibrary

struct RatingTests {
    private func rated(_ folder: TestFolder) async throws -> Library {
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        return library
    }

    @Test("UI-044: an album is rated, another star changes it, and the current star removes it")
    func rating() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try await rated(folder)
        let album = try #require(try await library.albums().first)
        #expect(album.rating == nil)
        for (star, expected) in [(3, 3), (5, 5), (2, 2), (2, nil), (3, 3), (3, nil)] as [(Int, Int?)] {
            await library.toggleRating(album.id, star)
            #expect(try await library.albums().first?.rating == expected)
        }
        await library.toggleRating(album.id, 0)
        await library.toggleRating(album.id, 6)
        #expect(try await library.albums().first?.rating == nil)
        #expect(try await library.albums().first?.isFavorite == false)
    }

    @Test("UI-044, LIB-006: a rating survives a move, a rescan and the merging of albums")
    func survival() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, count: 4)
        try folder.album("music/Two", seed: 20, count: 2, title: "Other")
        let library = try await rated(folder)
        let small = try #require(try await library.albums().first { $0.title == "Other" })
        await library.toggleRating(small.id, 4)
        try folder.move("music/Two", "music/Moved")
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.albums().first { $0.title == "Other" }?.rating == 4)

        await library.overrideGrouping(
            of: [folder.file("music/One").path, folder.file("music/Moved").path], as: .sameAlbum)
        let albums = try await library.albums()
        #expect(albums.count == 1 && albums[0].id != small.id && albums[0].rating == 4)
    }

    @Test("UI-044: a library from before ratings is upgraded, with nothing rated and favorites kept")
    func upgrade() async throws {
        let folder = try TestFolder()
        try folder.writeData("db/empty", Data())
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<8] { try old.script(migration) }
            try old.script(
                """
                INSERT INTO albums (id, is_compilation, is_inferred, is_single, has_number_clash)
                    VALUES (1, 0, 0, 0, 0);
                INSERT INTO tracks (path, folder, size, modified, added_at, album_id)
                    VALUES ('/m/1.flac', '/m', 1, 5, 0, 1);
                INSERT INTO favorites VALUES (1, 1);
                PRAGMA user_version = 8;
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.albums().map(\.isFavorite) == [true])
        #expect(try await store.albums().map(\.rating) == [nil])
        try await store.toggleRating(1, 5)
        #expect(try await store.albums().map(\.rating) == [5])
    }
}
