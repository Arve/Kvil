import Foundation
import Testing

@testable import KvilLibrary

/// Only in temporary folders, with synthetic files.
@Suite("Saving album art in folders")
struct FolderArtTests {
    private let folder: TestFolder
    init() throws { folder = try TestFolder() }

    /// The library after a scan, with a found image for the album in the first folder.
    private func scan(_ roots: [String] = ["music"]) async throws -> (covers: CoverStore, album: Int64) {
        let library = try folder.library()
        for root in roots { await library.addRoot(folder.file(root)) }
        await library.waitUntilIdle()
        let tracks = try await library.tracks().sorted { $0.path < $1.path }
        let albums = try await library.albums(ofTracks: tracks.map(\.id))
        let album = try #require(albums[tracks[0].id] ?? nil)
        #expect(await library.covers.keepFound(png(red: 0, green: 0, blue: 1), for: album))
        return (library.covers, album)
    }

    private func kept() throws -> Data {
        let found = folder.file("db/FoundArt")
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: found.path).first)
        return try Data(contentsOf: found.appending(path: name))
    }
    private func images() throws -> [String] {
        try folder.contents("music").keys.filter { !$0.hasSuffix(".aiff") && $0.contains(".") }.sorted()
    }

    @Test("META-009, META-010: Kvil's copy is saved as cover.jpg, and nothing else changes")
    func saving() async throws {
        try folder.album("music/Rites", seed: 10)
        let (covers, album) = try await scan()
        #expect(await covers.kept() == [album])
        let before = try folder.contents("music")
        #expect(await covers.saveInFolder(album, isTrial: true) == .saved)
        #expect(try folder.contents("music") == before)
        #expect(await covers.saveInFolder(album) == .saved)
        #expect(try Data(contentsOf: folder.file("music/Rites/cover.jpg")) == kept())
        var after = try folder.contents("music")
        after["Rites/cover.jpg"] = nil
        // The folder's own date changes with its contents.
        #expect(after.filter { $0.key != "Rites" } == before.filter { $0.key != "Rites" })
        #expect(await covers.hasFound(album))
        #expect(await covers.saveInFolder(album) == .alreadySaved)
    }

    @Test("META-009: an image that is there already is never replaced", arguments: ["cover.jpg", "Cover.JPG", "folder.png", "scan.png"])
    func existing(name: String) async throws {
        try folder.album("music/Rites", seed: 10)
        let (covers, album) = try await scan()
        try folder.writeData("music/Rites/" + name, Data("mine".utf8))
        let before = try folder.contents("music")
        #expect(await covers.saveInFolder(album) == .failed(.hasImage))
        #expect(try folder.contents("music") == before)
    }

    @Test("META-009: a file that appears at the last moment is not replaced either")
    func race() throws {
        try folder.writeData("cover.jpg", Data("mine".utf8))
        #expect(FolderArt.write(Data("other".utf8), to: folder.file("cover.jpg").path) == EEXIST)
        #expect(try Data(contentsOf: folder.file("cover.jpg")) == Data("mine".utf8))
    }

    @Test("META-009: what the user chose goes before what was found")
    func chosen() async throws {
        try folder.album("music/Rites", seed: 10)
        let (covers, album) = try await scan()
        try folder.writeData("pick.png", png(red: 1, green: 0, blue: 0))
        #expect(await covers.choose(folder.file("pick.png"), for: album))
        #expect(await covers.saveInFolder(album) == .saved)
        #expect(try Data(contentsOf: folder.file("music/Rites/cover.jpg")) != kept())
    }

    @Test("META-009: a folder with other albums is left alone")
    func shared() async throws {
        try folder.album("music/Mixed", seed: 10)
        try folder.write("music/Mixed/x.aiff", audio: 50, tags: ["TALB": "Other", "TPE1": "Eva", "TPE2": "Eva"])
        let (covers, album) = try await scan()
        #expect(await covers.saveInFolder(album) == .failed(.sharedFolder))
        #expect(try images().isEmpty)
    }

    @Test("META-009: the folder above CD1 and CD2 gets the image, and discs with the album's name get one each")
    func discs() async throws {
        for disc in 1...2 {
            for i in 1...2 {
                let tags = ["TALB": "Rites", "TPE1": "Jan", "TPE2": "Jan", "TRCK": "\(i)", "TPOS": "\(disc)"]
                try folder.write("music/Rites/CD\(disc)/\(i).aiff", audio: disc * 10 + i, tags: tags)
            }
        }
        let (covers, album) = try await scan()
        #expect(await covers.saveInFolder(album) == .saved)
        #expect(try images() == ["Rites/cover.jpg"])
        #expect(await covers.saveInFolder(album) == .alreadySaved)

        #expect(FolderArt.targets(["/m/Rites - CD1", "/m/Rites - CD2"]) == ["/m/Rites - CD1", "/m/Rites - CD2"])
        #expect(FolderArt.targets(["/m/Rites/CD1", "/m/Rites/CD2"]) == ["/m/Rites"])
        #expect(FolderArt.targets(["/m/Rites/CD1"]) == ["/m/Rites/CD1"])
        #expect(FolderArt.targets(["/m/Rites", "/m/Bonus"]) == nil)
        #expect(FolderArt.targets(["/m/a/CD1", "/m/b/CD2"]) == nil)
        #expect(FolderArt.targets(["/m/CD1", "/m/Rites CD2"]) == nil)
    }

    @Test("META-009: nothing is written above the folders that the user added, or above other albums")
    func above() async throws {
        for disc in 1...2 {
            let tags = ["TALB": "Rites", "TPE1": "Jan", "TPE2": "Jan", "TRCK": "1", "TPOS": "\(disc)"]
            try folder.write("music/CD\(disc)/1.aiff", audio: disc * 10, tags: tags)
        }
        let (covers, album) = try await scan(["music/CD1", "music/CD2"])
        #expect(await covers.saveInFolder(album) == .failed(.unclearFolder))
        try folder.album("music/Else", seed: 60, title: "Else")
        let second = try folder.library()
        await second.addRoot(folder.file("music"))
        await second.waitUntilIdle()
        #expect(await second.covers.saveInFolder(album) == .failed(.sharedFolder))
        #expect(try images().isEmpty)
    }

    @Test("META-009: a folder that is read-only or gone gives a reason")
    func refused() async throws {
        try folder.album("music/Rites", seed: 10)
        let (covers, album) = try await scan()
        let path = folder.file("music/Rites").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        #expect(await covers.saveInFolder(album) == .failed(.notWritten(EACCES)))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        #expect(try images().isEmpty)
        try folder.move("music/Rites", "away")
        #expect(await covers.saveInFolder(album) == .failed(.unavailable))
        await covers.removeFound(album)
        #expect(await covers.saveInFolder(album) == .failed(.unreadable))
        #expect(await covers.kept().isEmpty)
    }
}
