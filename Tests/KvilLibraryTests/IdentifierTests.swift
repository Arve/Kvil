import Foundation
import Testing

@testable import KvilLibrary

private let release = "03886cd4-4eb2-3c1e-bb3a-ae13da98213f"
private let other = "1a0ee6d4-acab-3766-a360-8cee0622be94"
private let disc = "I5l9cCSFccLKFEKS.7wqSZAorPU-"
private let second = "Vw2WmzkNW3cyJawLPADZLhNlkn0-"

@Suite("Tags and identifiers")
struct IdentifierTests {
    private let folder: TestFolder
    init() throws { folder = try TestFolder() }

    private func write(_ name: String, _ track: Int, _ more: [String: String] = [:], title: String = "Rites") throws {
        let tags = ["TALB": title, "TPE1": "Jan", "TPE2": "Jan", "TRCK": "\(track)", "TIT2": "T\(track)"]
        try folder.write("music/" + name, audio: name.hashValue & 0xFFFF, tags: tags.merging(more) { $1 })
    }
    private func id(_ value: String) -> [String: String] { ["TXXX": "MusicBrainz Album Id\0" + value] }
    private func scan() async throws -> (library: Library, album: Int64) {
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        return (library, try #require(try await library.albums().first { $0.title == "Rites" }).id)
    }
    private func log(_ disc: String) -> Data {
        Data("Log\r\nMusicBrainz ID:     \(disc)\r\nAccurateRip ID:     016-002026bd-01804fa2-e20ca110\r\n".utf8)
    }

    @Test("META-028: every text tag is read, but no pictures", arguments: ["cover.mp3", "cover.flac", "cover-old-genre.m4a"])
    func reading(name: String) async throws {
        let info = try await AudioFileReader.read(fixtures.appending(path: name).path)
        #expect(!info.allTags.isEmpty)
        #expect(info.allTags.allSatisfy { !$0.value.isEmpty && $0.value.utf8.count < 1_000 && $0.name == $0.name.uppercased() })
        #expect(!info.allTags.contains { ["APIC", "COVR", "METADATA_BLOCK_PICTURE"].contains($0.name) })
        let years = try await AudioFileReader.read(fixtures.appending(path: "years.m4a").path)
        #expect(years.allTags.contains { $0.name.hasPrefix("COM.APPLE.ITUNES.ORIGINAL") })
    }

    @Test("META-028: each distinct tag is stored once, and follows the file")
    func storing() async throws {
        try write("a/1.aiff", 1, ["TPUB": "Label"])
        try write("a/2.aiff", 2, ["TPUB": "Label"])
        let (library, _) = try await scan()
        let tracks = try await library.tracks().sorted { $0.path < $1.path }
        let store = try LibraryStore(path: folder.databaseURL.path)
        #expect(try await store.fileTags(tracks[0].id).contains(FileTag(name: "TPUB", value: "Label")))
        let db = try Database(path: folder.databaseURL.path)
        func count(_ value: String) throws -> Int {
            try db.query("SELECT count(*) FROM tags WHERE value = ?", value) { $0.int(0) }[0]
        }
        #expect(try count("Label") == 1)
        try write("a/1.aiff", 1, ["TPUB": "Another"])
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await store.fileTags(tracks[0].id).contains(FileTag(name: "TPUB", value: "Another")))
        #expect(try await !store.fileTags(tracks[0].id).contains(FileTag(name: "TPUB", value: "Label")))
        #expect(try count("Label") == 1)
        try write("a/2.aiff", 2)
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try count("Label") == 0)
    }

    @Test("META-028: an older library reads its files once more, and keeps corrections")
    func migration() async throws {
        try write("a/1.aiff", 1, id(release))
        do {
            let (library, _) = try await scan()
            await library.correct([try await library.tracks()[0].id], [.title: .value("Mine")])
            let db = try Database(path: folder.databaseURL.path)
            try db.script(
                """
                DROP TABLE track_tags; DROP TABLE tags; DROP TABLE disc_releases;
                DROP TABLE likely_tempos; DROP TABLE chosen_tempos;
                UPDATE tracks SET tag_reader = 2; UPDATE roots SET scan_pending = 0; PRAGMA user_version = 17;
                """)
        }
        let library = try folder.library()
        // Network folders are only read again when they are waiting for a scan.
        let isWaiting = try Database(path: folder.databaseURL.path).query("SELECT scan_pending FROM roots") { $0.bool(0) }
        #expect(isWaiting == [true])
        await library.start()
        await library.waitUntilIdle()
        #expect(try await library.tracks()[0].title == "Mine")
        let album = try #require(try await library.albums().first).id
        #expect(await library.covers.identifiers(album).release == release)
    }

    @Test("META-029: the release counts when the files that have one agree")
    func releases() async throws {
        try write("a/1.aiff", 1, id(release.uppercased()))
        try write("a/2.aiff", 2)
        let (library, album) = try await scan()
        #expect(await library.covers.identifiers(album).release == release)
        try write("a/2.aiff", 2, id(other))
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.covers.identifiers(album).release == nil)
        for name in ["a/1.aiff", "a/2.aiff"] { try write(name, 1, id("../nonsense")) }
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.covers.identifiers(album) == AlbumIdentifiers())
    }

    @Test("META-029: disc IDs come from the logs in the album's own folders, and answers are remembered")
    func logs() async throws {
        for number in 1...2 {
            try write("Rites - CD\(number)/1.aiff", 1, ["TPOS": "\(number)"])
            try folder.writeData("music/Rites - CD\(number)/Rites.log", log(number == 1 ? disc : second))
        }
        let (library, album) = try await scan()
        let before = try folder.contents("music")
        #expect(await library.covers.identifiers(album).discs == [disc, second])
        let answer = [DiscRelease(id: release, group: "g"), DiscRelease(id: other, group: nil)]
        await library.covers.remember(disc, answer)
        #expect(await library.covers.identifiers(album).known == [disc: answer])
        #expect(try folder.contents("music") == before)  // META-010
        // Now the log can be about either album.
        try write("Rites - CD1/2.aiff", 2, title: "Else")
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.covers.identifiers(album).discs == [second])
    }

    @Test("META-029: a disc ID in the tags is used when there is no log")
    func discTag() async throws {
        try write("a/1.aiff", 1, ["TXXX": "MusicBrainz Disc Id\0" + disc])
        let (library, album) = try await scan()
        #expect(await library.covers.identifiers(album).discs == [disc])
    }

    @Test("META-029: only disc IDs are taken from a log")
    func parsing() {
        #expect(RipLog.discIDs(log(disc)) == [disc])
        #expect(RipLog.discIDs(Data([0xFF, 0xFE]) + "MusicBrainz ID : \(disc)\n".data(using: .utf16LittleEndian)!) == [disc])
        #expect(RipLog.discIDs(Data("MusicBrainz ID: short-\nFreeDB ID: e20ca110\n\(disc)".utf8)).isEmpty)
        #expect(RipLog.discIDs(Data([0, 255, 254, 1])).isEmpty)
    }
}
