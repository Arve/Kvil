import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import KvilLibrary

/// An album without images, unless some are added to its folder.
private func library(
    _ folder: TestFolder, _ images: [String: Data] = [:]
) async throws -> (covers: CoverStore, album: Int64) {
    try folder.album("music/Rites", seed: 10)
    for (name, data) in images { try folder.writeData("music/Rites/" + name, data) }
    let library = try folder.library()
    await library.addRoot(folder.file("music"))
    await library.waitUntilIdle()
    return (library.covers, try #require(try await library.albums().first).id)
}

private let red = png(red: 1, green: 0, blue: 0)
private let green = png(red: 0, green: 1, blue: 0)
private let blue = png(red: 0, green: 0, blue: 1)

private func image(_ data: Data) -> CGImage? {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

private func color(_ data: Data?) -> String? {
    guard let data, let image = image(data) else { return nil }
    var pixel = [UInt8](repeating: 0, count: 4)
    CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        .draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return ["red", "green", "blue"][pixel[..<3].firstIndex(of: pixel[..<3].max()!)!]
}

@Suite("Album art")
struct AlbumArtTests {
    @Test(
        "META-023: an image in the folder can have any format",
        arguments: [UTType.tiff, .bmp, .gif, .heic, .jpeg, .png])
    func formats(type: UTType) async throws {
        let data = NSMutableData()
        let target = try #require(
            CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(image(green)), nil)
        #expect(CGImageDestinationFinalize(target))
        let name = "Cover." + (try #require(type.preferredFilenameExtension)).uppercased()
        let folder = try TestFolder()
        let (covers, album) = try await library(folder, [name: data as Data])
        #expect(color(await covers.cover(album, .grid)) == "green")
    }

    @Test("META-023: other files are not images")
    func otherFiles() {
        #expect(CoverStore.images(["cover.txt", "cover", "cover.flac", "cover.nonsense"]) == [])
        #expect(CoverStore.images(["front.png", "Cover.tif", "back.jpg"]) == ["Cover.tif", "front.png"])
    }

    @Test("META-023: a damaged image gives way to the next one")
    func damaged() async throws {
        let folder = try TestFolder()
        let (covers, album) = try await library(
            folder, ["cover.jpg": Data("damaged".utf8), "cover.png": Data(), "folder.png": green])
        #expect(color(await covers.cover(album, .grid)) == "green")
    }

    @Test("META-023: a damaged image in the folder gives way to the embedded one")
    func damagedThenEmbedded() async throws {
        let folder = try TestFolder()
        try folder.writeData(
            "music/Album/01 a.flac", Data(contentsOf: fixtures.appending(path: "cover.flac")))
        try folder.writeData("music/Album/cover.jpg", Data("damaged".utf8))
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let album = try #require(try await library.albums().first).id
        #expect(color(await library.covers.cover(album, .grid)) == "red")
        #expect(await !library.covers.isMissing(album))
    }

    @Test("META-025, UI-021: what is found online comes last, and stays out of the music folder")
    func found() async throws {
        let folder = try TestFolder()
        let (covers, album) = try await library(folder)
        let before = try folder.contents("music")
        #expect(await covers.isMissing(album))
        #expect(await !covers.keepFound(Data("not an image".utf8), for: album))
        #expect(await covers.isMissing(album))

        #expect(await covers.keepFound(blue, for: album))
        #expect(color(await covers.cover(album, .grid)) == "blue")
        #expect(await covers.hasFound(album))
        #expect(await !covers.isMissing(album))
        #expect(try folder.contents("music") == before)  // META-010

        try folder.writeData("music/Rites/cover.png", green)
        #expect(color(await covers.cover(album, .grid, refresh: true)) == "green")
        try folder.writeData("pick.png", red)
        #expect(await covers.choose(folder.file("pick.png"), for: album))
        #expect(color(await covers.cover(album, .grid)) == "red")
    }

    @Test("META-025: a found image can be replaced and removed, which is remembered")
    func removal() async throws {
        let folder = try TestFolder()
        let (covers, album) = try await library(folder)
        let files = { try FileManager.default.contentsOfDirectory(atPath: folder.file("db/FoundArt").path) }
        #expect(await covers.keepFound(blue, for: album))
        #expect(await covers.keepFound(red, for: album))
        #expect(color(await covers.cover(album, .grid)) == "red")
        #expect(try files().count == 1)
        #expect(await !covers.wasFoundRemoved(album))

        await covers.removeFound(album)
        #expect(await covers.cover(album, .grid) == nil)
        #expect(try files().isEmpty)
        #expect(await covers.wasFoundRemoved(album))
        #expect(await covers.isMissing(album))
    }

    @Test("META-025, UI-018: nothing is known to be missing while the folder is offline")
    func offline() async throws {
        let folder = try TestFolder()
        let (covers, album) = try await library(folder)
        try folder.move("music", "unplugged")
        #expect(await !covers.isMissing(album))
    }

    @Test("META-025: an older library keeps its chosen album art")
    func migration() async throws {
        let folder = try TestFolder()
        try folder.writeData("db/empty", Data())
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<7] { try old.script(migration) }
            try old.script(
                """
                INSERT INTO albums (id, is_compilation, is_inferred, is_single, has_number_clash)
                    VALUES (1, 0, 0, 0, 0);
                INSERT INTO chosen_covers VALUES (1, 'mine.jpg');
                PRAGMA user_version = 7;
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.chosenCover(1) == "mine.jpg")
        #expect(try await store.foundArt(1) == nil)
        #expect(try await store.setFoundArt(1, "a.jpg") == nil)
        #expect(try await store.setFoundArt(1, nil) == "a.jpg")
    }
}
