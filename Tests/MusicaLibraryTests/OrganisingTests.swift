import Foundation
import Testing

@testable import MusicaLibrary

struct OrganisingTests {
    private func scanned(_ folder: TestFolder, _ names: String...) async throws -> Library {
        let library = try folder.library()
        for name in names { await library.addRoot(folder.file(name)) }
        await library.waitUntilIdle()
        return library
    }

    // MARK: - Years

    @Test("META-017: the release year and the original year are read apart",
        arguments: ["years.flac", "years.mp3", "years.m4a"])
    func years(name: String) async throws {
        let tags = try await AudioFileReader.read(fixtures.appending(path: name).path).tags
        #expect(tags.date == "1997")
        // The full date wins over a lone year, whatever their order in the file.
        #expect(tags.originalDate == (name == "years.mp3" ? "1959" : "1959-08-17"))
    }

    @Test("META-017: an upgraded library reads every file once more, and only once")
    func rereading() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try await scanned(folder, "music").waitUntilIdle()
        try Database(path: folder.databaseURL.path).script(
            "UPDATE tracks SET tag_reader = 1, title = 'Old'")
        let library = try folder.library()
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.tracks().map(\.title) == ["Track 1", "Track 2", "Track 3"])
        let before = await library.store.totalChanges
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.store.totalChanges - before == 2)  // The scan-pending flag.
    }

    @Test("META-002, META-017: both years of an album can be corrected and restored")
    func correctedYears() async throws {
        let folder = try TestFolder()
        for i in 1...2 {
            try folder.write(
                "music/A/\(i).aiff", audio: i,
                tags: ["TALB": "A", "TPE2": "Jan", "TRCK": "\(i)", "TDRC": "1997-05-01"])
        }
        let library = try await scanned(folder, "music")
        let ids = try await library.tracks().map(\.id)
        #expect(try await library.albums().first?.year == "1997")
        #expect(try await library.albums().first?.originalYear == nil)

        await library.correct(ids, [.releaseYear: .value("2013"), .originalYear: .value("1959")])
        #expect(try await library.albums().first?.year == "2013")
        #expect(try await library.albums().first?.originalYear == "1959")

        await library.correct(ids, [.releaseYear: .unknown])
        #expect(try await library.albums().first?.year == nil)
        await library.correct(ids, [.releaseYear: .original, .originalYear: .original])
        #expect(try await library.albums().first?.date == "1997-05-01")
        #expect(try await library.details(ids).allSatisfy(\.corrections.isEmpty))
    }

    // MARK: - Corrections

    @Test("META-002, LIB-004: several tracks are corrected at once, beside their tags")
    func batch() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let before = try folder.contents("music")
        let library = try await scanned(folder, "music")
        let ids = try await library.tracks().map(\.id)
        await library.correct(
            ids, [.album: .value("  New "), .genre: .value("Folk"), .artist: .value("Jan")])

        let album = try #require(try await library.albums().first)
        #expect(album.title == "New" && album.genres == ["Folk"] && album.trackCount == 3)
        let details = try await library.details(ids)
        #expect(details.map(\.id) == ids)
        #expect(details[0].tags[.album] == "Rites" && details[0].value(.album) == "New")
        // The same as the tag, so not a correction.
        #expect(details[0].corrections.keys.contains(.artist) == false)
        #expect(try folder.contents("music") == before)
    }

    @Test("META-018: a cleared field is unknown, hides the tag, and can be restored")
    func cleared() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try await scanned(folder, "music")
        let ids = try await library.tracks().map(\.id)
        await library.correct(ids, [.genre: .unknown, .album: .unknown])

        var details = try #require(try await library.details(ids).first)
        #expect(details.tags[.album] == "Rites" && details.value(.album) == nil)
        #expect(details.corrections.keys.contains(.genre) == false)  // There was no tag to hide.
        // Without an album title, the folder decides (section 5.2.2).
        #expect(try await library.albums().map(\.isInferred) == [true])

        await library.correct(ids, [.album: .original])
        details = try #require(try await library.details(ids).first)
        #expect(details.value(.album) == "Rites" && details.corrections.isEmpty)
        #expect(try await library.albums().map(\.isInferred) == [false])
    }

    @Test("A value that cannot be used changes nothing")
    func invalid() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try await scanned(folder, "music")
        let ids = try await library.tracks().map(\.id)
        await library.correct(ids, [.trackNumber: .value("four"), .album: .value("New")])
        #expect(try await library.details(ids).allSatisfy(\.corrections.isEmpty))
        #expect(CorrectableField.originalYear.accepts("1959"))
        #expect(!CorrectableField.originalYear.accepts("59"))
        #expect(!CorrectableField.discNumber.accepts("0"))
        #expect(CorrectableField.trackNumber.accepts(" "))
    }

    @Test("Corrected track numbers decide the order")
    func order() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try await scanned(folder, "music")
        let ids = try await library.tracks().map(\.id)
        await library.correct([ids[0]], [.trackNumber: .value("9")])
        #expect(try await library.tracks().map(\.id) == [ids[1], ids[2], ids[0]])
    }

    // MARK: - Folders

    @Test("UI-011, UI-012: folders are listed with their albums and the user's decisions")
    func folders() async throws {
        let folder = try TestFolder()
        try folder.album("one/A", seed: 10, title: "A")
        try folder.album("two/B", seed: 20, title: "B")
        try folder.album("two/C", seed: 30, title: "C")
        let library = try await scanned(folder, "one", "two")
        let (a, b, c) = (
            folder.file("one/A").path, folder.file("two/B").path, folder.file("two/C").path
        )
        #expect(
            try await library.folders() == [
                LibraryFolder(path: a, trackCount: 3, albums: ["A"]),
                LibraryFolder(path: b, trackCount: 3, albums: ["B"]),
                LibraryFolder(path: c, trackCount: 3, albums: ["C"]),
            ])
        #expect(try await library.tracks(folders: [a, c]).count == 6)

        // Across roots. A newer decision takes a folder out of an older one.
        await library.overrideGrouping(of: [a, b, c], as: .sameAlbum)
        #expect(try await library.albums().map(\.trackCount) == [9])
        await library.overrideGrouping(of: [c], as: .separate)
        let marks = try await library.folders().map(\.mark)
        #expect(
            marks == [
                FolderMark(kind: .sameAlbum, folders: [a, b]),
                FolderMark(kind: .sameAlbum, folders: [a, b]),
                FolderMark(kind: .separate, folders: [c]),
            ])
    }

    @Test("UI-012, UI-014: automatic grouping undoes a decision, also after a rescan")
    func reset() async throws {
        let folder = try TestFolder()
        for name in ["A", "B", "C"] {
            try folder.album("music/\(name)", seed: Int(name.utf8.first!), title: name)
        }
        let library = try await scanned(folder, "music")
        let before = try await library.albums()
        let paths = ["A", "B", "C"].map { folder.file("music/\($0)").path }
        await library.overrideGrouping(of: Set(paths), as: .sameAlbum)
        await library.overrideGrouping(of: Set(paths), as: .compilation)

        // The other folders of a shared decision keep it.
        await library.resetGrouping(of: [paths[0]])
        #expect(try await library.albums().map(\.trackCount).sorted() == [3, 6])
        await library.resetGrouping(of: Set(paths))
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.albums().map(\.title) == before.map(\.title))
        #expect(try await library.folders().allSatisfy { $0.mark == nil })
        #expect(try await library.store.rules().isEmpty)
    }

    @Test("META-012: automatic grouping asks a rejected suggestion again")
    func rejected() async throws {
        let folder = try TestFolder()
        try folder.album("music/Set CD1", seed: 10, title: "Set")
        try folder.album("music/Set CD2", seed: 20, title: nil, artist: nil)
        let library = try await scanned(folder, "music")
        let suggestion = try #require(try await library.store.suggestions().first)
        await library.answer(suggestion, accept: false)
        #expect(try await library.store.suggestions().isEmpty)
        await library.resetGrouping(of: [suggestion.folders[0]])
        #expect(try await library.store.suggestions() == [suggestion])
    }
}
