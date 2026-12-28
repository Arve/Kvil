import Foundation
import Testing

@testable import KvilLibrary

struct ListenTests {
    private func listen(_ track: Int64, at seconds: Double = 1_000) -> AlbumListen {
        AlbumListen(
            id: UUID(), track: track, startedAt: Date(timeIntervalSince1970: seconds), start: "chosen",
            firstIndex: 0, trackCount: 3, lastIndex: 0, finishedTracks: 0)
    }

    @Test("REC-015: a listen is saved as it goes, and follows its files when they move")
    func saved() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let track = try #require(try await library.tracks().first)
        var one = listen(track.id)
        await library.saveListen(one)
        await library.saveListen(listen(track.id, at: 500))
        await library.saveListen(listen(9_999))  // Not in the library.
        (one.lastIndex, one.finishedTracks, one.ending) = (1, 1, "left")
        await library.saveListen(one)
        try folder.move("music/Rites", "music/Moved")
        await library.rescan()
        await library.waitUntilIdle()
        one.album = try await library.albums().first?.id
        let all = try await library.listens()
        #expect(all.count == 2 && all.last == one && one.album != nil)
        // It is no play: only songs that end count as that (UI-023).
        #expect(try await library.albums().first?.lastPlayed == nil)
    }

    @Test("REC-015: a library from before this is upgraded and keeps its plays")
    func upgrade() async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(at: folder.file("db"), withIntermediateDirectories: true)
        do {
            let old = try Database(path: folder.databaseURL.path)
            for sql in LibraryStore.migrations.prefix(15) { try old.script(sql) }
            try old.script(
                """
                INSERT INTO tracks (id, path, folder, size, modified, added_at) VALUES (1, '/m/1.flac', '/m', 1, 5, 0);
                INSERT INTO plays (track_id, finished_at) VALUES (1, 7);
                PRAGMA user_version = 15;
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        try await store.saveListen(listen(1))
        #expect(try await store.listens().count == 1)
        let database = try Database(path: folder.databaseURL.path)
        #expect(try database.query("SELECT count(*) FROM plays") { $0.int(0) } == [1])
    }
}
