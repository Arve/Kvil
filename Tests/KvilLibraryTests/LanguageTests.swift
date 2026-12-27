import Foundation
import Testing

@testable import KvilLibrary

struct LanguageTests {
    private func library(_ folder: TestFolder) async throws -> Library {
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        return library
    }

    @Test("META-026: an album has several languages or is instrumental, and the tag can be cleared")
    func album() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try await library(folder)
        let id = try #require(try await library.albums().first).id
        #expect(try await library.albums().first?.languages.codes == [])
        for (change, expected) in [
            (.add("nb"), ["nb"]), (.add("en"), ["nb", "en"]), (.add("nb"), ["nb", "en"]),
            (.remove("nb"), ["en"]), (.add(AlbumLanguages.instrumental), ["zxx"]), (.add("se"), ["se"]),
            (.clear, []),
        ] as [(LanguageChange, [String])] {
            await library.setLanguage(change, of: [id], isOwn: true)
            #expect(try await library.albums().first?.languages.codes == expected)
        }
    }

    @Test("META-026: tagging many leaves an album that was tagged by itself alone, until it is cleared")
    func many() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, title: "One")
        try folder.album("music/Two", seed: 20, title: "Two")
        let library = try await library(folder)
        let albums = try await library.albums()
        let ids = Set(albums.map(\.id))
        let own = try #require(albums.first { $0.title == "Two" }).id
        func codes() async throws -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: try await library.albums().map { ($0.title ?? "", $0.languages.codes) })
        }
        await library.setLanguage(.add("sv"), of: [own], isOwn: true)
        await library.setLanguage(.add("nb"), of: ids, isOwn: false)
        #expect(try await codes() == ["One": ["nb"], "Two": ["sv"]])
        #expect(try await library.albums().first { $0.id == own }?.languages.isOwn == true)
        await library.setLanguage(.clear, of: ids, isOwn: false)
        #expect(try await codes() == ["One": [], "Two": ["sv"]])
        await library.setLanguage(.clear, of: [own], isOwn: true)
        await library.setLanguage(.add("nb"), of: ids, isOwn: false)
        #expect(try await codes() == ["One": ["nb"], "Two": ["nb"]])
    }

    @Test("META-026, META-002, LIB-006: a language survives a move, a rescan and the merging of albums")
    func survival() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, count: 4)
        try folder.album("music/Two", seed: 20, count: 2, title: "Other")
        let library = try await library(folder)
        let small = try #require(try await library.albums().first { $0.title == "Other" })
        await library.setLanguage(.add("nn"), of: [small.id], isOwn: true)
        try folder.move("music/Two", "music/Moved")
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.albums().first { $0.title == "Other" }?.languages.codes == ["nn"])
        await library.overrideGrouping(
            of: [folder.file("music/One").path, folder.file("music/Moved").path], as: .sameAlbum)
        #expect(try await library.albums().map(\.languages.codes) == [["nn"]])
    }

    @Test("META-026: a library with ratings is upgraded, and keeps them")
    func upgrade() async throws {
        let folder = try TestFolder()
        try folder.writeData("db/empty", Data())
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<9] { try old.script(migration) }
            try old.script(
                """
                INSERT INTO albums (id, is_compilation, is_inferred, is_single, has_number_clash)
                    VALUES (1, 0, 0, 0, 0);
                INSERT INTO tracks (path, folder, size, modified, added_at, album_id)
                    VALUES ('/m/1.flac', '/m', 1, 5, 0, 1);
                INSERT INTO ratings VALUES (1, 5);
                PRAGMA user_version = 9;
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.albums().map(\.rating) == [5])
        #expect(try await store.albums().map(\.languages.codes) == [[]])
    }

    @Test("META-027: a track follows its album until it has a language, which survives a move and tagging the album")
    func tracks() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, count: 3)
        let library = try await library(folder)
        let album = try #require(try await library.albums().first).id
        let ids = try await library.tracks().map(\.id)
        await library.setLanguage(.add("nb"), of: [album], isOwn: true)
        #expect(try await library.tracks().allSatisfy { $0.languages.codes.isEmpty })
        await library.setLanguage(.add("en"), ofTracks: [ids[0]])
        await library.setLanguage(.add("sv"), ofTracks: [ids[0], ids[1]])
        try folder.move("music/One", "music/Moved")
        await library.rescan()
        await library.waitUntilIdle()
        await library.setLanguage(.clear, of: [album], isOwn: true)
        let tracks = Dictionary(uniqueKeysWithValues: try await library.tracks().map { ($0.id, $0.languages.codes) })
        #expect(tracks == [ids[0]: ["en", "sv"], ids[1]: ["sv"], ids[2]: []])
        #expect(try await library.albums().first?.languages.codes == [])
        #expect(try await library.albums().first?.allLanguages == ["en", "sv"])
        await library.setLanguage(.clear, ofTracks: Set(ids))
        #expect(try await library.albums().first?.allLanguages == [])
    }

    @Test("META-026: the first language chosen for an album replaces the one from its artist, and later ones are added")
    func firstChoice() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10)
        let library = try await library(folder)
        let id = try #require(try await library.albums().first).id
        for (change, isOwn, expected) in [
            (.add("en"), false, ["en"]), (.add("sv"), false, ["en", "sv"]), (.add("nb"), true, ["nb"]),
            (.add("en"), true, ["nb", "en"]), (.add("sv"), false, ["nb", "en"]), (.clear, true, []),
            (.add("en"), false, ["en"]), (.add("sv"), false, ["en", "sv"]), (.remove("en"), true, ["sv"]),
            (.add("fi"), false, ["sv"]),
        ] as [(LanguageChange, Bool, [String])] {
            await library.setLanguage(change, of: [id], isOwn: isOwn)
            #expect(try await library.albums().first?.languages.codes == expected)
        }
    }
}
