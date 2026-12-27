import Foundation
import Testing

@testable import KvilLibrary

/// The database alone, with albums that have an artist name.
private struct Shelf {
    let db: Database

    init() throws {
        db = try Database(path: ":memory:")
        for migration in LibraryStore.migrations { try db.script(migration) }
    }
    func add(_ names: String?..., isCompilation: Bool = false) throws {
        for name in names {
            try db.run(
                """
                INSERT INTO albums (title, artist, is_compilation, is_inferred, is_single,
                    has_number_clash) VALUES ('Same Title', ?, ?, 0, 0, 0)
                """, name, isCompilation)
        }
        try assign()
    }
    func assign() throws { try LibraryStore.assignArtists(db) }
    func rename(_ album: Int, _ name: String) throws {
        try db.run("UPDATE albums SET artist = ? WHERE id = ?", name, album)
    }
    /// The artist of each album, in the order they were added.
    func artists() throws -> [Int64?] {
        try db.query("SELECT artist_id FROM albums ORDER BY id") { $0.optionalInt64(0) }
    }
    func names() throws -> [String] {
        try db.query("SELECT name FROM artists ORDER BY id") { $0.string(0) }
    }
    func favor(_ artist: Int64?) throws {
        try db.run("INSERT INTO favorite_artists VALUES (?, 0)", artist)
    }
    func favorites() throws -> [Int64] {
        try db.query("SELECT artist_id FROM favorite_artists ORDER BY artist_id") { $0.int64(0) }
    }
}

struct ArtistTests {
    @Test("META-020: every spelling is an artist of its own until the user joins them")
    func spellings() throws {
        let shelf = try Shelf()
        try shelf.add(
            "AC/DC", "ac/dc", "AC / DC", "AC\u{2215}DC", "ACDC", "AC DC", "Bjork",
            "Klaus Schulze", "Klaus Schulze & Rainer Bloss", "Pete Namlook & Klaus Schulze",
            "Pete Namlook & Klaus Schulze & Bill Laswell")
        #expect(try Set(shelf.artists()).count == 11)
        // These look the same, so nobody could tell them apart.
        try shelf.add("Bjo\u{308}rk", "Bj\u{F6}rk", " AC/DC ")
        let artists = try shelf.artists()
        #expect(artists[11] == artists[12] && artists[11] != artists[6])
        #expect(artists[13] == artists[0])
    }

    @Test("META-019: compilations and unknown artists have no artist")
    func none() throws {
        let shelf = try Shelf()
        try shelf.add("Various Artists", isCompilation: true)
        try shelf.add(nil, "  ")
        #expect(try shelf.artists() == [nil, nil, nil])
        #expect(try shelf.names().isEmpty)
    }

    @Test("META-019: an artist with a new name stays the same one, and the old name is free again")
    func renamed() throws {
        let shelf = try Shelf()
        try shelf.add("Mispeled", "Mispeled", "Eno")
        let before = try shelf.artists()
        try shelf.favor(before[0])
        try shelf.rename(1, "Misspelled")
        try shelf.rename(2, "Misspelled")
        try shelf.assign()
        #expect(try shelf.artists() == before)
        #expect(try shelf.names() == ["Misspelled", "Eno"])
        #expect(try shelf.favorites() == [before[0]!])
        try shelf.add("Mispeled")
        #expect(try shelf.artists()[3] != before[0])
    }

    @Test("META-019: correcting albums one by one takes the favorite along with the last one")
    func renamedInSteps() throws {
        let shelf = try Shelf()
        try shelf.add("Mispeled", "Mispeled")
        let old = try #require(try shelf.artists()[0])
        try shelf.favor(old)
        try shelf.rename(1, "Misspelled")
        try shelf.assign()
        #expect(try shelf.favorites() == [old])
        try shelf.rename(2, "Misspelled")
        try shelf.assign()
        let new = try #require(try shelf.artists()[0])
        #expect(try shelf.artists() == [new, new] && shelf.favorites() == [new])
        #expect(try shelf.names() == ["Misspelled"])
    }

    @Test("UI-019: a favorite waits for music that is gone, other artists do not")
    func gone() throws {
        let shelf = try Shelf()
        try shelf.add("Eno", "Abba")
        let eno = try #require(try shelf.artists()[0])
        try shelf.favor(eno)
        try shelf.db.run("DELETE FROM albums")
        try shelf.assign()
        #expect(try shelf.names() == ["Eno"])
        try shelf.add("Eno")
        #expect(try shelf.artists() == [eno])
    }

    @Test("META-021: the user can join artists with different names, and separate them again")
    func joined() throws {
        let shelf = try Shelf()
        try shelf.add("FooBar", "FooBar", "Foo Bar")
        let before = try shelf.artists()
        let (first, second) = (try #require(before[0]), try #require(before[2]))
        try shelf.favor(second)
        // What a "same artist" command will do.
        try shelf.db.run(
            "UPDATE artist_spellings SET artist_id = ?, by_user = 1 WHERE artist_id = ?", first, second)
        try shelf.assign()
        try shelf.add("Foo Bar")
        #expect(try shelf.artists() == [first, first, first, first])
        #expect(try shelf.names() == ["FooBar"] && shelf.favorites() == [first])
        // Changing the main name keeps the decision.
        for album in 1...2 { try shelf.rename(album, "The FooBars") }
        try shelf.assign()
        #expect(try shelf.artists()[2] == first)
        // And undoing it.
        try shelf.db.run("INSERT INTO artists (name) VALUES ('Foo Bar')")
        let new = shelf.db.lastInsertID
        try shelf.db.run(
            "UPDATE artist_spellings SET artist_id = ? WHERE spelling = 'Foo Bar'", new)
        try shelf.assign()
        #expect(try shelf.artists()[2...] == [new, new])
        #expect(try shelf.artists()[0] != new)
    }

    @Test("META-021: the user can keep two artists with the same name apart")
    func namesakes() throws {
        let shelf = try Shelf()
        try shelf.add("Nirvana", "Nirvana")
        let first = try #require(try shelf.artists()[0])
        try shelf.db.run("INSERT INTO artists (name) VALUES ('Nirvana')")
        let second = shelf.db.lastInsertID
        try shelf.db.run("UPDATE albums SET artist_id = ?, artist_by_user = 1 WHERE id = 2", second)
        try shelf.assign()
        try shelf.add("Nirvana")
        #expect(try shelf.artists() == [first, second, first])
        #expect(try shelf.names() == ["Nirvana", "Nirvana"])
    }

    @Test("PERF-003: nothing is written when nothing changed")
    func idle() throws {
        let shelf = try Shelf()
        try shelf.add("Eno", "AC/DC", "AC / DC", nil)
        let changes = shelf.db.totalChanges
        try shelf.assign()
        #expect(shelf.db.totalChanges == changes)
    }

    @Test("META-022, UI-019: versions of an album stay apart, and an artist can be a favorite")
    func library() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites 1998", seed: 10, artist: "AC/DC")
        try folder.album("music/Rites Remaster", seed: 20, artist: "AC/DC")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let albums = try await library.albums()
        #expect(albums.count == 2 && albums[0].id != albums[1].id)
        let artist = try #require(albums[0].artistID)
        #expect(albums[1].artistID == artist)
        await library.setFavorite(artist: artist, true)
        #expect(try await library.artists().map(\.isFavorite) == [true])
        #expect(try await library.albums().allSatisfy { !$0.isFavorite })
        let found = try await library.search("ac/dc")
        #expect(found.artists == [.artist(artist, name: try await library.artists()[0].name)])

        let tracks = try await library.tracks().map(\.id)
        await library.correct(tracks, [.albumArtist: .value("Acca Dacca")])
        #expect(try await library.artists() == [LibraryArtist(id: artist, name: "Acca Dacca", isFavorite: true)])
        await library.setFavorite(artist: artist, false)
        #expect(try await library.artists().map(\.isFavorite) == [false])
    }

    @Test("REC-014: an artist that is never recommended stays so after a rescan, a new name and a restart")
    func neverRecommended() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10, artist: "Jan")
        try folder.album("music/Other", seed: 20, artist: "Eva")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        func unwanted(_ library: Library) async throws -> [String] {
            try await library.artists().filter(\.isNeverRecommended).map(\.name)
        }
        let jan = try #require(try await library.artists().first { $0.name == "Jan" }).id
        await library.setNeverRecommended(artist: jan, true)
        await library.setNeverRecommended(artist: jan, true)
        await library.setNeverRecommended(artist: 999, true)
        #expect(try await unwanted(library) == ["Jan"])
        #expect(try await library.artists().allSatisfy { !$0.isFavorite })

        let tracks = try await library.tracks().filter { $0.artist == "Jan" }.map(\.id)
        await library.correct(tracks, [.albumArtist: .value("Jan Garnet")])
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await unwanted(library) == ["Jan Garnet"])
        #expect(try await unwanted(try folder.library()) == ["Jan Garnet"])

        // The choice waits for music that is gone for a while.
        try FileManager.default.moveItem(at: folder.file("music/Rites"), to: folder.file("away"))
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.albums().count == 1)
        try FileManager.default.moveItem(at: folder.file("away"), to: folder.file("music/Rites"))
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.albums().count == 2)
        #expect(try await unwanted(library) == ["Jan Garnet"])
        await library.setNeverRecommended(artist: jan, false)
        #expect(try await unwanted(library).isEmpty)
    }

    @Test("A library from before artists had an identity is upgraded when it is opened")
    func upgrade() async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(at: folder.file("db"), withIntermediateDirectories: true)
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<5] { try old.script(migration) }
            try old.script(
                """
                PRAGMA user_version = 5;
                INSERT INTO albums (id, title, artist, is_compilation, is_inferred, is_single,
                    has_number_clash) VALUES (7, 'A', 'Eno', 0, 0, 0, 0), (8, 'B', 'Eno', 0, 0, 0, 0);
                INSERT INTO favorites VALUES (8, 1);
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.artists().count == 1)
        let db = try Database(path: folder.databaseURL.path)
        #expect(try db.query("SELECT album_id FROM favorites") { $0.int64(0) } == [8])
        #expect(try db.query("SELECT DISTINCT artist_id FROM albums") { $0.int64(0) }.count == 1)
    }

    @Test("META-020: artists joined by an earlier version are separated, and a favorite is kept")
    func separated() async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(at: folder.file("db"), withIntermediateDirectories: true)
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<6] { try old.script(migration) }
            try old.script(
                """
                PRAGMA user_version = 6;
                INSERT INTO artists (id, name) VALUES (3, 'AC/DC'), (4, 'Gone');
                INSERT INTO artist_spellings VALUES ('ac/dc', 3, 0), ('gone', 4, 0);
                INSERT INTO favorite_artists VALUES (3, 1), (4, 1);
                INSERT INTO albums (id, title, artist, is_compilation, is_inferred, is_single,
                    has_number_clash, artist_id) VALUES (1, 'A', 'AC/DC', 0, 0, 0, 0, 3),
                    (2, 'B', 'AC/DC', 0, 0, 0, 0, 3), (3, 'C', 'AC / DC', 0, 0, 0, 0, 3);
                """)
        }
        let artists = try await LibraryStore(path: folder.databaseURL.path).artists()
        #expect(artists.map(\.name) == ["AC/DC", "Gone", "AC / DC"])
        #expect(artists.map(\.isFavorite) == [true, true, false])
        let db = try Database(path: folder.databaseURL.path)
        let links = try db.query("SELECT artist_id FROM albums ORDER BY id") { $0.int64(0) }
        #expect(links == [3, 3, artists[2].id])
        try db.run("DELETE FROM albums")
        try db.run(
            """
            INSERT INTO albums (title, artist, is_compilation, is_inferred, is_single,
                has_number_clash) VALUES ('D', 'Gone', 0, 0, 0, 0)
            """)
        try LibraryStore.assignArtists(db)
        #expect(try db.query("SELECT artist_id FROM albums") { $0.int64(0) } == [4])
    }
}
