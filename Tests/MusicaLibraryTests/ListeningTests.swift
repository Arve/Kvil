import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import MusicaLibrary

private func scanned(_ folder: TestFolder) async throws -> Library {
    let library = try folder.library()
    await library.addRoot(folder.file("music"))
    await library.waitUntilIdle()
    return library
}

/// A square PNG of one colour.
func png(red: Double, green: Double, blue: Double, side: Int = 50) -> Data {
    let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let data = NSMutableData()
    let target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(target, context.makeImage()!, nil)
    CGImageDestinationFinalize(target)
    return data as Data
}

/// "red", "green" or "blue", whichever dominates the image.
private func color(_ data: Data?) -> String? {
    guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return ["red", "green", "blue"][pixel[..<3].firstIndex(of: pixel[..<3].max()!)!]
}

struct ListeningTests {
    @Test("UI-003, UI-023: plays give an album its last played time, and survive a move")
    func plays() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try await scanned(folder)
        #expect(try await library.albums().first?.lastPlayed == nil)
        let track = try #require(try await library.tracks().first)
        await library.recordPlay(track.id, at: Date(timeIntervalSince1970: 1_000))
        await library.recordPlay(track.id, at: Date(timeIntervalSince1970: 500))
        try folder.move("music/Rites", "music/Moved")
        await library.rescan()
        await library.waitUntilIdle()
        #expect(
            try await library.albums().first?.lastPlayed == Date(timeIntervalSince1970: 1_000))
    }

    @Test("UI-019: favorites and chosen covers survive a move, and the merging of albums")
    func favorites() async throws {
        let folder = try TestFolder()
        try folder.album("music/One", seed: 10, count: 4)
        try folder.album("music/Two", seed: 20, count: 2, title: "Other")
        let library = try await scanned(folder)
        let small = try #require(try await library.albums().first { $0.title == "Other" })
        await library.setFavorite(small.id, true)
        try folder.writeData("pick.png", png(red: 0, green: 0, blue: 1))
        #expect(await library.covers.choose(folder.file("pick.png"), for: small.id))

        await library.overrideGrouping(
            of: [folder.file("music/One").path, folder.file("music/Two").path], as: .sameAlbum)
        let albums = try await library.albums()
        #expect(albums.count == 1)
        #expect(albums[0].id != small.id)
        #expect(albums[0].isFavorite)
        #expect(color(await library.covers.cover(albums[0].id, .grid)) == "blue")
        await library.setFavorite(albums[0].id, false)
        #expect(try await library.albums()[0].isFavorite == false)
    }

    @Test("UI-004, META-002, UI-024: genres come from tags and corrections, never from guesses")
    func genres() async throws {
        let folder = try TestFolder()
        try folder.write("music/A/1.aiff", audio: 1, tags: ["TALB": "A", "TPE2": "X", "TCON": "Jazz"])
        try folder.write("music/A/2.aiff", audio: 2, tags: ["TALB": "A", "TPE2": "X", "TCON": "Rock"])
        try folder.write("music/B/1.aiff", audio: 3, tags: ["TALB": "B", "TPE2": "Y"])
        let library = try await scanned(folder)
        #expect(try await library.albums().map(\.genres) == [["Jazz", "Rock"], []])
        for track in try await library.tracks() {
            await library.correct(track.id, .genre, to: "Folk")
        }
        #expect(try await library.albums().map(\.genres) == [["Folk"], ["Folk"]])
    }

    @Test("META-001: the older iTunes genre number is read as a name")
    func numberedGenre() async throws {
        let info = try await AudioFileReader.read(
            fixtures.appending(path: "cover-old-genre.m4a").path)
        #expect(info.tags.genre == "Rock")
    }

    @Test("A library from P3 is upgraded, and only files that may hold an older genre tag count as changed")
    func upgrade() async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(
            at: folder.file("db"), withIntermediateDirectories: true)
        do {
            let old = try Database(path: folder.databaseURL.path)
            try old.script(LibraryStore.migrations[0] + "PRAGMA user_version = 1;")
            try old.script(
                """
                INSERT INTO roots (path, is_local, scan_pending) VALUES ('/m', 0, 0);
                INSERT INTO tracks (path, folder, size, modified, added_at, format, genre) VALUES
                    ('/m/1.m4a', '/m', 1, 5, 0, 'ALAC', NULL), ('/m/2.m4a', '/m', 1, 5, 0, 'ALAC', 'Pop'),
                    ('/m/3.flac', '/m', 1, 5, 0, 'FLAC', NULL);
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        let files = try await store.knownFiles(under: "/m")
        #expect(files["/m/1.m4a"]?.stamp.modified == 0)
        #expect(files["/m/2.m4a"]?.stamp.modified == 5)
        #expect(files["/m/3.flac"]?.stamp.modified == 5)
        #expect(try await store.roots().map(\.isScanPending) == [true])
    }
}

struct CoverTests {
    @Test("UI-002, UI-021: a chosen cover wins over the folder's, which wins over the embedded one")
    func order() async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(
            at: folder.file("music/Album"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixtures.appending(path: "cover.flac"), to: folder.file("music/Album/01 a.flac"))
        let library = try await scanned(folder)
        let album = try #require(try await library.albums().first).id
        let covers = library.covers
        #expect(color(await covers.cover(album, .grid)) == "red")

        try folder.writeData("music/Album/Cover.PNG", png(red: 0, green: 1, blue: 0))
        #expect(color(await covers.cover(album, .grid)) == "red")  // Cached
        #expect(color(await covers.cover(album, .grid, refresh: true)) == "green")

        let before = try folder.contents("music")
        try folder.writeData("pick.png", png(red: 0, green: 0, blue: 1))
        #expect(await covers.choose(folder.file("pick.png"), for: album))
        #expect(color(await covers.cover(album, .grid)) == "blue")
        #expect(await covers.hasChoice(album))
        await covers.removeChoice(album)
        #expect(color(await covers.cover(album, .grid)) == "green")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.file("db/Covers").path).isEmpty)

        try folder.writeData("text.png", Data("not an image".utf8))
        #expect(await !covers.choose(folder.file("text.png"), for: album))
        #expect(try folder.contents("music") == before)  // META-010, PROD-006
    }

    @Test("UI-002: covers embedded in M4A, MP3 and FLAC are found",
        arguments: ["cover-old-genre.m4a", "cover.mp3", "cover.flac"])
    func embedded(_ name: String) async throws {
        let folder = try TestFolder()
        try FileManager.default.createDirectory(
            at: folder.file("music/Album"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixtures.appending(path: name), to: folder.file("music/Album/01 \(name)"))
        let library = try await scanned(folder)
        let album = try #require(try await library.albums().first).id
        #expect(color(await library.covers.cover(album, .large)) == "red")
    }

    @Test("UI-018: an offline folder keeps its cached cover")
    func offline() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites/CD1", seed: 10)
        try folder.writeData("music/Rites/folder.png", png(red: 0, green: 1, blue: 0))
        let library = try await scanned(folder)
        let album = try #require(try await library.albums().first).id
        #expect(color(await library.covers.cover(album, .grid)) == "green")
        try folder.move("music", "unplugged")
        #expect(color(await library.covers.cover(album, .grid, refresh: true)) == "green")
    }

    @Test("The usual cover names win; otherwise only a single image counts")
    func names() {
        #expect(CoverStore.bestImage(["back.jpg", "Folder.jpg", "cover.jpeg"]) == "cover.jpeg")
        #expect(CoverStore.bestImage(["back.jpg", "inlay.jpg"]) == nil)
        #expect(CoverStore.bestImage(["scan.png", "notes.txt", "._scan.png"]) == "scan.png")
    }

    @Test("A cancelled request does not block later ones")
    func cancellation() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        try folder.writeData("music/Rites/cover.png", png(red: 0, green: 1, blue: 0))
        let library = try await scanned(folder)
        let album = try #require(try await library.albums().first).id
        let tasks = (0..<50).map { _ in
            Task { _ = await library.covers.cover(album, .grid, refresh: true) }
        }
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
        #expect(color(await library.covers.cover(album, .grid)) == "green")
    }
}
