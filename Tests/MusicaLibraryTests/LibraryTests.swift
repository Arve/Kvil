import Foundation
import Testing

@testable import MusicaLibrary

/// Scans the synthetic folder `name` and waits for the result.
private func scan(_ folder: TestFolder, _ library: Library, _ name: String = "music") async {
    await library.addRoot(folder.file(name))
    await library.waitUntilIdle()
}

private func rescan(_ library: Library) async {
    await library.rescan()
    await library.waitUntilIdle()
}

struct LibraryTests {
    @Test("LIB-001, LIB-004, PROD-006: scanning finds albums and leaves files untouched")
    func scanning() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.album("music/Other", seed: 20, title: "Other")
        try folder.writeData("music/Rites/cover.jpg", Data([1, 2, 3]))
        let before = try folder.contents("music")

        let library = try folder.library()
        await scan(folder, library)
        await rescan(library)

        #expect(try await library.albums().map(\.title) == ["Other", "Rites"])
        #expect(try await library.tracks().count == 6)
        #expect(try await library.tracks().map(\.isMeasured).contains(true) == false)
        #expect(try folder.contents("music") == before)
    }

    @Test("PERF-002: listing many nested folders in parallel finds every file once")
    func parallelListing() async throws {
        let folder = try TestFolder()
        for i in 0..<150 { try folder.writeData("music/A\(i % 7)/B\(i)/x.flac", Data([1])) }
        try folder.writeData("music/.hidden/x.flac", Data([1]))
        try FileManager.default.createSymbolicLink(
            at: folder.file("music/link"), withDestinationURL: folder.file("music/A0"))
        let walk = await FolderWalk(folder.file("music").path)
        #expect(walk.files.count == 150)
        #expect(walk.unreadable.isEmpty)
        let absent = await FolderWalk(folder.file("absent").path)
        #expect(absent.unreadable.count == 1)
    }

    @Test("PERF-003: rescanning unchanged files writes no tracks")
    func idleRescan() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library()
        await scan(folder, library)
        let before = await library.store.totalChanges
        await rescan(library)
        // Only the scan-pending flag is set and cleared.
        #expect(await library.store.totalChanges - before == 2)
    }

    @Test("LIB-003: a rescan picks up new, retagged and deleted files")
    func changes() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library()
        await scan(folder, library)
        let ids = try await library.tracks().map(\.id)

        try folder.write(
            "music/Rites/01.aiff", audio: 11,
            tags: ["TALB": "Rites", "TPE2": "Jan", "TIT2": "Renamed track", "TRCK": "1"])
        try FileManager.default.removeItem(at: folder.file("music/Rites/03.aiff"))
        try folder.write(
            "music/Rites/04.aiff", audio: 14, tags: ["TALB": "Rites", "TPE2": "Jan", "TRCK": "4"])
        await rescan(library)

        let tracks = try await library.tracks()
        #expect(tracks.map(\.trackNumber) == [1, 2, 4])
        #expect(tracks[0].title == "Renamed track")
        #expect(tracks[0].id == ids[0])
    }

    @Test("LIB-005, META-002: corrections win, survive rescans and never reach the file")
    func corrections() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let before = try folder.contents("music")
        let library = try folder.library()
        await scan(folder, library)
        let track = try #require(try await library.tracks().first)

        await library.correct(track.id, .album, to: "Corrected")
        await library.correct(track.id, .title, to: nil)
        await rescan(library)
        var corrected = try #require(try await library.tracks().first { $0.id == track.id })
        #expect(corrected.album == "Corrected")
        #expect(corrected.title == nil)
        #expect(try await library.albums().map(\.title) == ["Corrected", "Rites"])
        #expect(try folder.contents("music") == before)

        await library.removeCorrection(track.id, .album)
        corrected = try #require(try await library.tracks().first { $0.id == track.id })
        #expect(corrected.album == "Rites")
    }

    @Test("LIB-006, LIB-007, UI-014: a moved folder keeps tracks, album, corrections and rules")
    func moves() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.album("music/Other", seed: 20, title: "Other")
        try folder.album("second/Third", seed: 30, title: "Third")
        let library = try folder.library()
        await scan(folder, library)
        await scan(folder, library, "second")
        await library.overrideGrouping(
            of: [folder.file("music/Rites").path, folder.file("music/Other").path], as: .sameAlbum)
        let album = try #require(try await library.albums().first { $0.trackCount == 6 })
        let tracks = try await library.tracks(album: album.id)
        await library.correct(tracks[0].id, .title, to: "Mine")

        // To another root, with another name.
        try folder.move("music/Rites", "second/Moved/Rites 2")
        await rescan(library)

        let after = try await library.tracks(album: album.id)
        #expect(Set(after.map(\.id)) == Set(tracks.map(\.id)))
        #expect(after.first { $0.id == tracks[0].id }?.title == "Mine")
        #expect(try await library.store.moves().count == 3)
    }

    @Test("LIB-006, LIB-013: a copy is not a move and stays separate")
    func copies() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library()
        await scan(folder, library)
        try FileManager.default.copyItem(
            at: folder.file("music/Rites"), to: folder.file("music/Copy"))
        await rescan(library)
        #expect(try await library.tracks().count == 6)
        #expect(try await library.albums().map(\.trackCount) == [3, 3])
        #expect(try await library.store.moves().isEmpty)
    }

    @Test("UI-018: an offline root keeps its tracks and recovers")
    func offline() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.album("other/Copy", seed: 10)
        let library = try folder.library()
        await scan(folder, library)
        let ids = try await library.tracks().map(\.id)

        try folder.move("music", "unplugged")
        await library.refreshRoots()
        await rescan(library)
        #expect(try await library.store.roots().map(\.isOnline) == [false])
        #expect(try await library.tracks().map(\.id) == ids)

        // The same audio elsewhere is not a move while the original is offline.
        await scan(folder, library, "other")
        #expect(try await library.store.moves().isEmpty)

        try folder.move("unplugged", "music")
        await library.refreshRoots()
        await library.waitUntilIdle()
        #expect(try await library.store.roots().map(\.isOnline) == [true, true])
        #expect(try await library.tracks().count == 6)
    }

    @Test("UI-017: nested roots index each file once, and removing one keeps the other")
    func nestedRoots() async throws {
        let folder = try TestFolder()
        try folder.album("music/Jazz/Rites", seed: 10)
        try folder.album("music/Rock/Other", seed: 20, title: "Other")
        let library = try folder.library()
        await scan(folder, library)
        await scan(folder, library, "music/Jazz")
        await scan(folder, library)
        #expect(try await library.tracks().count == 6)
        #expect(try await library.store.roots().map(\.trackCount) == [6, 3])

        let outer = try #require(try await library.store.roots().first)
        await library.removeRoot(outer.id)
        #expect(try await library.albums().map(\.title) == ["Rites"])
    }

    @Test("LIB-005: adding a removed folder again restores its corrections")
    func removeAndReturn() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library()
        await scan(folder, library)
        let tracks = try await library.tracks()
        await library.correct(tracks[0].id, .title, to: "Mine")
        await library.removeRoot(try await library.store.roots()[0].id)
        #expect(try await library.tracks().isEmpty)
        await scan(folder, library)
        #expect(try await library.tracks().map(\.id) == tracks.map(\.id))
        #expect(try await library.tracks()[0].title == "Mine")
    }

    @Test("Section 9.2: an unreadable file is reported with a reason, then recovers")
    func issues() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.writeData("music/Rites/04.aiff", Data("broken".utf8))
        let library = try folder.library()
        await scan(folder, library)
        var snapshot = try await library.store.snapshot()
        #expect(snapshot.issueCount == 1)
        #expect(snapshot.issues.first?.reason.isEmpty == false)
        #expect(snapshot.trackCount == 3)

        try folder.write("music/Rites/04.aiff", audio: 14, tags: ["TALB": "Rites", "TPE2": "Jan"])
        await rescan(library)
        snapshot = try await library.store.snapshot()
        #expect(snapshot.issueCount == 0)
        #expect(snapshot.trackCount == 4)
    }

    @Test("AUD-017: rates above 384 kHz are reported and left out, also when indexed before")
    func sampleRateLimit() async throws {
        let folder = try TestFolder()
        let tags = ["TALB": "Rites", "TPE2": "Jan"]
        for (name, rate) in [("1", 352_800), ("2", 384_000), ("3", 705_600), ("4", 768_000)] {
            try folder.writeData("music/\(name).aiff", aiff(seed: rate, tags: tags, sampleRate: rate))
        }
        let library = try folder.library()
        await scan(folder, library)
        let snapshot = try await library.store.snapshot()
        #expect(snapshot.trackCount == 2 && snapshot.issueCount == 2)
        #expect(snapshot.issues.contains { $0.reason.contains("705.6 kHz") })

        let path = folder.file("music/1.aiff").path
        #expect(try await library.store.knownFiles(under: folder.path)[path]?.isOutdated == false)
        let db = try Database(path: folder.databaseURL.path)
        try db.run("UPDATE tracks SET sample_rate = 768000 WHERE path = ?", path)
        #expect(try await library.store.knownFiles(under: folder.path)[path]?.isOutdated == true)
    }

    @Test("PERF-002: an interrupted scan keeps finished work and resumes on the next start")
    func resume() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 100, count: 60)
        do {
            let library = try folder.library(batchSize: 1)
            await library.addRoot(folder.file("music"))
            while try await library.store.knownFiles(under: folder.path).count < 3 {
                try await Task.sleep(for: .milliseconds(1))
            }
            await library.stopScanning()
            let partial = try await library.store.knownFiles(under: folder.path).count
            #expect((3..<60).contains(partial))
            #expect(try await library.store.roots().map(\.isScanPending) == [true])
        }
        let library = try folder.library()
        await library.start()
        await library.waitUntilIdle()
        #expect(try await library.tracks().count == 60)
        #expect(try await library.store.roots().map(\.isScanPending) == [false])
    }

    @Test("LIB-002: monitored folders pick up new and removed files", .timeLimit(.minutes(1)))
    func monitoring() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library(monitors: true)
        await scan(folder, library)

        func waitForTracks(_ count: Int) async throws -> Bool {
            for _ in 0..<200 {
                if try await library.tracks().count == count { return true }
                try await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        try folder.album("staging/New", seed: 20, title: "New")
        try folder.move("staging/New", "music/Artist/New")
        #expect(try await waitForTracks(6))
        try FileManager.default.removeItem(at: folder.file("music/Rites"))
        #expect(try await waitForTracks(3))
    }

    @Test("LIB-008: opening a folder checks only that folder")
    func folderCheck() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.album("music/Other", seed: 20, title: "Other")
        let library = try folder.library()
        await scan(folder, library)
        for (name, seed) in [("Rites", 14), ("Other", 24)] {
            try folder.write(
                "music/\(name)/04.aiff", audio: seed, tags: ["TALB": name, "TPE2": "Jan"])
        }
        await library.checkFolder(folder.file("music/Rites").path)
        await library.waitUntilIdle()
        #expect(try await library.albums().map(\.trackCount) == [3, 4])
    }

    @Test("META-012: an accepted suggestion is stored and survives reopening and rescanning")
    func suggestions() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites CD1", seed: 10)
        try folder.album("music/Rites CD2", seed: 20, title: nil, artist: nil)
        do {
            let library = try folder.library()
            await scan(folder, library)
            let suggestion = try #require(try await library.store.suggestions().first)
            await library.answer(suggestion, accept: true)
        }
        let library = try folder.library()
        await rescan(library)
        #expect(try await library.albums().map(\.trackCount) == [6])
        #expect(try await library.store.suggestions().isEmpty)
        #expect(
            try await library.tracks().map(\.taggingFidelity.rawValue).sorted().first == "inferred")
    }

    @Test("LIB-010, LIB-011: lossy tracks and singles can be hidden without losing them")
    func filters() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.write("music/Loose/x.aiff", audio: 50)
        try folder.writeData(
            "music/Lossy/a.mp3", Data(contentsOf: fixtures.appending(path: "tone.mp3")))
        let library = try folder.library()
        await scan(folder, library)
        #expect(try await library.tracks().count == 5)
        #expect(try await library.tracks(LibraryFilter(hidesLossy: true)).count == 4)
        #expect(
            try await library.albums(LibraryFilter(hidesSingles: true)).map(\.title) == ["Rites"])
    }

    @Test("LIB-013: lossless is preferred, then the higher bit rate")
    func preference() {
        func track(_ id: Int64, _ isLossless: Bool, _ bitRate: Int) -> LibraryTrack {
            LibraryTrack(
                id: id, path: "", isLossless: isLossless, bitRate: bitRate,
                taggingFidelity: .tagged, fidelityReason: "", isMeasured: false)
        }
        let all = [track(1, false, 320), track(2, true, 200), track(3, false, 128)]
        #expect(LibraryTrack.preferred(all)?.id == 2)
        #expect(LibraryTrack.preferred([all[2], all[0]])?.id == 1)
    }

    @Test("A library from a newer version is refused, not overwritten")
    func newerSchema() throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(
            at: folder.file("db"), withIntermediateDirectories: true)
        try Database(path: folder.databaseURL.path).script("PRAGMA user_version = 999")
        #expect(throws: DatabaseError.self) { try folder.library() }
    }

    @Test("PERF-001, PERF-002: 100,000 tracks stay quick to group and query")
    func largeLibrary() async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(
            at: folder.file("db"), withIntermediateDirectories: true)
        let store = try LibraryStore(path: folder.databaseURL.path)
        try await store.addRoot(path: "/music", volumeID: nil, isLocal: true)
        let clock = ContinuousClock()

        for start in stride(from: 0, to: 100_000, by: 1000) {
            let batch = (start..<start + 1000).map { i in
                ScannedFile(
                    path: "/music/Artist \(i / 100)/Album \(i / 10)/\(i % 10 + 1).m4a",
                    stamp: FileStamp(size: 1, modified: 1),
                    result: .success(
                        AudioFileInfo(
                            tags: AudioTags(
                                title: "Track \(i)", album: "Album \(i / 10)",
                                albumArtist: "Artist \(i / 100)", trackNumber: i % 10 + 1),
                            properties: AudioProperties(
                                format: "ALAC", isLossless: i % 20 < 10, sampleRate: 192_000,
                                channels: 2),
                            quickFingerprint: "\(i)")))
            }
            _ = try await store.save(batch) { _ in false }
        }
        let (tracks, roots, rules) = try await store.groupingInput()
        var start = clock.now
        let result = AlbumGrouper.group(tracks, roots: roots, rules: rules)
        let grouping = start.duration(to: clock.now)
        try await store.apply(result)

        start = clock.now
        let albums = try await store.albums().count
        let query = start.duration(to: clock.now)
        start = clock.now
        _ = try await store.snapshot()
        let snapshot = start.duration(to: clock.now)
        #expect(albums == 10_000)
        // Generous limits: these are unoptimised builds, run beside other builds.
        #expect(grouping < .seconds(30))
        #expect(query < .seconds(2))
        #expect(snapshot < .seconds(2))
        print("100,000 tracks: grouping \(grouping), albums \(query), snapshot \(snapshot)")
    }
}
