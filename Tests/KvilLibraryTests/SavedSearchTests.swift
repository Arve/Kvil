import Foundation
import Testing

@testable import KvilLibrary

@Suite("Saved searches")
struct SavedSearchTests {
    @Test("SRCH-014: searches are saved, changed and deleted, in the order of their names")
    func stored() async throws {
        let folder = try TestFolder()
        let library = try folder.library()
        let rock = try await library.saveSearch(nil, name: " Rock ", text: "genre:rock ")
        let jazz = try await library.saveSearch(nil, name: "jazz", text: "genre:jazz")
        #expect(try await library.savedSearches() == [jazz, rock] && rock.name == "Rock" && rock.text == "genre:rock")
        let changed = try await library.saveSearch(rock.id, name: "Hard", text: "genre:metal")
        // Read again from the disk.
        #expect(try await folder.library().savedSearches() == [changed, jazz])
        await library.deleteSavedSearch(changed.id)
        #expect(try await library.savedSearches() == [jazz])
    }

    @Test("SRCH-014: a name is used once, and a search that does not work is not saved")
    func refused() async throws {
        let folder = try TestFolder()
        let library = try folder.library()
        let rock = try await library.saveSearch(nil, name: "Rock", text: "genre:rock")
        await #expect(throws: SearchQuery.takenName) { try await library.saveSearch(nil, name: "rock!", text: "x") }
        await #expect(throws: SearchQuery.misunderstood) { try await library.saveSearch(nil, name: "A", text: "bpm:fast") }
        await #expect(throws: SearchQuery.unknownName) { try await library.saveSearch(nil, name: "A", text: "saved:ro") }
        await #expect(throws: SearchQuery.usesItself) { try await library.saveSearch(rock.id, name: "Rock", text: "saved:rock") }
        let both = try await library.saveSearch(nil, name: "Both", text: "saved:rock,rock")
        await #expect(throws: SearchQuery.usesItself) { try await library.saveSearch(rock.id, name: "Rock", text: "saved:both") }
        #expect(try await library.savedSearches() == [both, rock])
        // Its own name is not taken.
        _ = try await library.saveSearch(rock.id, name: "ROCK", text: "genre:rock")
    }

    @Test("SRCH-020: searches that include a saved search follow its new name and content")
    func renamed() async throws {
        let folder = try TestFolder()
        try folder.album("music/Blue", seed: 10, title: "Blue")
        try folder.album("music/Green", seed: 20, title: "Green")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let first = try await library.saveSearch(nil, name: "First", text: "album:blue")
        _ = try await library.saveSearch(nil, name: "Zero", text: "nothing")
        let user = try await library.saveSearch(nil, name: "User", text: "kind:album -saved:zero,first saved:\"first\" \"saved:first\"")
        #expect(user.uses(first) && !first.uses(user))
        await #expect(throws: SearchQuery.unknownName) { try await library.search("saved:none") }
        #expect(try await library.search("SAVED:first").albums.count == 1)
        _ = try await library.saveSearch(first.id, name: "Late “night”", text: "album:green,blue")
        let text = try await library.savedSearches().first { $0.name == "User" }?.text
        #expect(text == "kind:album -saved:zero,\"Late night\" saved:\"Late night\" \"saved:first\"")
        #expect(try await library.search("saved:\"late night\"").albums.count == 2)
    }

    @Test("A library from an earlier version keeps its content")
    func migration() async throws {
        let folder = try TestFolder()
        try folder.writeData("db/empty", Data())
        do {
            let db = try Database(path: folder.databaseURL.path)
            for sql in LibraryStore.migrations.prefix(14) { try db.script(sql) }
            try db.script("INSERT INTO search_choices VALUES ('blue', 'album:1', 2); PRAGMA user_version = 14;")
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.savedSearches().isEmpty)
        #expect(try await store.searchChoices().count == 1)
        _ = try await store.saveSearch(nil, name: "A", text: "b")
        #expect(try await store.savedSearches().count == 1)
    }
}
