import AVFoundation
import AppKit
import Foundation
import Testing

@testable import KvilLibrary

private func be32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
private func le32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }

/// The test tone as a FLAC file with other tags and pictures.
private func flac(_ comments: [String] = [], pictures: [Data] = [], after: Data = Data()) throws -> Data {
    let source = try Data(contentsOf: fixtures.appending(path: "tone.flac"))
    var blocks: [(kind: UInt8, body: Data)] = []
    var position = 4
    var isLast = false
    while !isLast {
        let header = source[position]
        let length = source[position + 1..<position + 4].reduce(0) { $0 << 8 | Int($1) }
        isLast = header & 0x80 != 0
        if ![4, 6].contains(header & 0x7F) { blocks.append((header & 0x7F, source[position + 4..<position + 4 + length])) }
        position += 4 + length
    }
    var body = le32(4) + Data("test".utf8) + le32(comments.count)
    for comment in comments { body += le32(comment.utf8.count) + Data(comment.utf8) }
    blocks.append((4, body))
    blocks += pictures.map { (6, $0) }
    var result = Data("fLaC".utf8)
    for (index, block) in blocks.enumerated() {
        result += Data([block.kind | (index == blocks.count - 1 ? 0x80 : 0)]) + be32(block.body.count).dropFirst()
        result += block.body
    }
    return result + source[position...]
}

private func picture(_ kind: Int, _ content: String) -> Data {
    be32(kind) + be32(9) + Data("image/png".utf8) + be32(1) + Data("x".utf8) + Data(count: 16)
        + be32(content.utf8.count) + Data(content.utf8)
}

struct OddFilesTests {
    // MARK: - Tags

    @Test("META-001: totals of their own, both spellings, and the first of several values")
    func vorbis() async throws {
        let folder = try TestFolder()
        func read(_ comments: String...) async throws -> AudioTags {
            try folder.writeData("a.flac", flac(comments))
            return try await AudioFileReader.read(folder.file("a.flac").path).tags
        }
        let totals = try await read(
            "TITLE= One ", "TRACKNUMBER=3", "TRACKTOTAL=9", "DISCNUMBER=1", "TOTALDISCS=2", "ALBUM ARTIST=Jan",
            "COMPILATION=yes", "UNKNOWN=x")
        #expect(totals == AudioTags(
            title: "One", albumArtist: "Jan", trackNumber: 3, trackTotal: 9, discNumber: 1, discTotal: 2,
            isCompilation: true))
        let years = try await read("DATE=1997", "ORIGINALYEAR=1960", "ORIGINALDATE=1959-08-17", "ALBUM=  ", "TRACKNUMBER=0/0")
        #expect(years == AudioTags(date: "1997", originalDate: "1959-08-17"))
        let odd = try await read("TRACKNUMBER=A3", "DISCNUMBER=2 / 3", "COMPILATION=0")
        #expect(odd == AudioTags(discNumber: 2, discTotal: 3))
    }

    @Test("Section 9.1: a file without audio is an error, and an unusual format is named")
    func properties() async throws {
        let folder = try TestFolder()
        var silent = aiff(seed: 1, tags: [:])
        // The sound chunk is cut down to its header.
        let start = try #require(silent.range(of: Data("SSND".utf8))).upperBound
        silent = silent.prefix(start) + be32(8) + Data(count: 8)
        try folder.writeData("none.aiff", silent)
        await #expect(throws: AudioFileError.self) { try await AudioFileReader.read(folder.file("none.aiff").path) }

        let url = folder.file("a.caf")
        do {
            let file = try AVAudioFile(
                forWriting: url,
                settings: [AVFormatIDKey: kAudioFormatAppleIMA4, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 6400))
            buffer.frameLength = 6400
            try file.write(from: buffer)
        }
        let info = try await AudioFileReader.read(url.path)
        #expect(info.properties.format == "ima4" && !info.properties.isLossless)
        #expect(info.properties.channels == 1 && info.tags == AudioTags())
    }

    @Test("META-004: a genre number that makes no sense is unknown", arguments: [
        ([0, 18], "Rock"), ([0, 1], "Blues"), ([0, 0], nil), ([0, 81], nil), ([0xFF, 0xFF], nil),
        // The smallest number there is.
        ([0x80, 0, 0, 0, 0, 0, 0, 0], nil), ([UInt8](repeating: 0xFF, count: 40), nil),
    ] as [([UInt8], String?)])
    func numberedGenre(_ value: [UInt8], _ expected: String?) async throws {
        var data = try Data(contentsOf: fixtures.appending(path: "cover-old-genre.m4a"))
        let genre = try #require(data.range(of: Data("gnre".utf8))).lowerBound - 4
        let atom = be32(24 + value.count) + Data("gnre".utf8) + be32(16 + value.count) + Data("data".utf8)
            + Data(count: 8) + Data(value)
        data.replaceSubrange(genre..<genre + 26, with: atom)
        // Everything around it grows as well. The sound comes first, and stays where it was.
        for name in ["moov", "udta", "meta", "ilst"] {
            let size = try #require(data.range(of: Data(name.utf8), options: .backwards)).lowerBound - 4
            let old = data[size..<size + 4].reduce(0) { $0 << 8 | Int($1) }
            data.replaceSubrange(size..<size + 4, with: be32(old + atom.count - 26))
        }
        let folder = try TestFolder()
        try folder.writeData("a.m4a", data)
        #expect(try await AudioFileReader.read(folder.file("a.m4a").path).tags.genre == expected)
    }

    @Test("META-004: a length that makes no sense is unknown", arguments: [
        (44_100, true), (1, true), (0.06, true), (0.05, false), (1e-15, false), (1e-300, false),
        (.leastNonzeroMagnitude, false),
    ] as [(Double, Bool)])
    func length(_ rate: Double, _ isKnown: Bool) async throws {
        let count = 20_000
        var data = Data("caff".utf8) + Data([0, 1, 0, 0]) + Data("desc".utf8) + be32(0) + be32(32)
        data += withUnsafeBytes(of: rate.bitPattern.bigEndian) { Data($0) }
        data += Data("lpcm".utf8) + be32(0) + be32(2) + be32(1) + be32(1) + be32(16)
        data += Data("data".utf8) + be32(0) + be32(4 + count * 2) + be32(0) + Data(count: count * 2)
        let folder = try TestFolder()
        try folder.writeData("a.caf", data)
        let length = try await AudioFileReader.read(folder.file("a.caf").path).properties.duration
        #expect(length.map { abs($0 / (Double(count) / rate) - 1) < 0.001 } == (isKnown ? true : nil))
    }

    // MARK: - Pictures

    @Test("UI-021: the front cover is taken from a FLAC file, or else its first picture")
    func pictures() throws {
        let folder = try TestFolder()
        func taken(_ data: Data) throws -> String? {
            try folder.writeData("a.flac", data)
            return CoverStore.flacPicture(folder.file("a.flac").path).map { String(decoding: $0, as: UTF8.self) }
        }
        let (back, artist, front) = (picture(4, "back"), picture(8, "artist"), picture(3, "front"))
        #expect(try taken(flac(pictures: [back, front, artist])) == "front")
        #expect(try taken(flac(pictures: [back, artist])) == "back")
        #expect(try taken(flac()) == nil)
        // One that promises more than it holds is passed over.
        #expect(try taken(flac(pictures: [be32(3) + be32(900) + Data("image".utf8), back])) == "back")
        #expect(try taken(Data("not FLAC at all".utf8)) == nil && taken(Data("fL".utf8)) == nil)
        // The file ends in the middle of the second picture.
        let whole = try flac(pictures: [back, front])
        let end = try #require(whole.range(of: Data("front".utf8))).lowerBound
        #expect(try taken(whole.prefix(end)) == "back")
        #expect(CoverStore.flacPicture(folder.file("missing.flac").path) == nil)
    }

    @Test("UI-022, META-025: a picture for an album that is gone is not kept, and leaves nothing behind")
    func noAlbum() async throws {
        let folder = try TestFolder()
        let library = try folder.library()
        let png = try #require(Self.png())
        try folder.writeData("p.png", png)
        #expect(!(await library.covers.choose(folder.file("p.png"), for: 99)))
        #expect(!(await library.covers.keepFound(png, for: 99)))
        #expect(!(await library.covers.keepFound(Data("x".utf8), for: 99)))
        for name in ["Covers", "FoundArt"] {
            let left = try? FileManager.default.contentsOfDirectory(atPath: folder.file("db/\(name)").path)
            #expect(left ?? [] == [], "\(name)")
        }
        #expect(!(await library.covers.hasChoice(99)))
        #expect(!(await library.covers.hasFound(99)))
        #expect(!(await library.covers.isMissing(99)))
    }

    private static func png() -> Data? {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        return bitmap?.representation(using: .png, properties: [:])
    }

    // MARK: - Logs

    @Test("NORM-030: a log with empty lines, unfinished rows or other text")
    func logs() throws {
        #expect(LoudnessLog(Data([0xFF, 0xFE, 0x00])) == nil && LoudnessLog(Data()) == nil)
        let log = try #require(LoudnessLog(Data("FILE\tIL\n\n   \n-1 -2 -3\na b.flac  -10.5 4 -0.3\nc.flac n/a n/a n/a\n".utf8)))
        #expect(log.entries == [.init(name: "a b.flac", loudness: -10.5, range: 4, truePeak: -0.3)])
        #expect(log.withoutValues == ["c.flac"])
        #expect(LogMismatch(rows: ["x"], files: ["y"], isUnreadable: true).lines.count == 3)
        #expect(LogMismatch().lines.isEmpty)
    }

    // MARK: - The library

    @Test("A database that cannot be opened, or a folder that is gone, is told and not hidden")
    func failures() async throws {
        let folder = try TestFolder()
        #expect(throws: DatabaseError.self) { try Database(path: folder.path) }
        #expect(throws: DatabaseError.self) { try Database(path: ":memory:").run("SELECT nonsense") }
        #expect(throws: DatabaseError.self) { try Database(path: ":memory:").script("nonsense") }

        let library = try folder.library()
        await library.addRoot(folder.file("missing"))
        for await snapshot in await library.snapshots() {
            #expect(snapshot.failure == "The folder missing cannot be opened." && snapshot.roots.isEmpty)
            break
        }
    }

    @Test("SRCH-016, SRCH-017: the library's own measurements answer a search, also after a new one")
    func measuredSearch() async throws {
        let folder = try TestFolder()
        func tone(_ name: String, _ level: Double) throws {
            let count = 48_000 * 2
            let samples = (0..<count).map { Float(pow(10, level / 20) * sin(2 * .pi * 997 * Double($0) / 48_000)) }
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
            let url = folder.file(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<2 { for i in 0..<count { buffer.floatChannelData![channel][i] = samples[i] } }
            try file.write(from: buffer)
        }
        try tone("music/Loud/01.wav", -8)
        try tone("music/Quiet/01.wav", -30)
        let library = try Library(databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        await library.waitUntilIdle()

        func tracks(_ text: String) async throws -> [String] {
            try await library.search(text).tracks.map {
                guard case .track(let track) = $0 else { return "" }
                return ((track.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            }
        }
        #expect(try await tracks("il:<15 kind:track") == ["Loud"])
        #expect(try await tracks("il:>15 kind:track") == ["Quiet"])
        #expect(try await Set(tracks("sort:suggested kind:track")) == ["Loud", "Quiet"])
        try tone("music/Louder/01.wav", -6)
        await library.rescan()
        await library.waitUntilIdle()
        await library.waitUntilIdle()
        #expect(try await Set(tracks("il:<15 kind:track")) == ["Loud", "Louder"])
        #expect(try await tracks("sort:il kind:track").count == 3)
    }

    @Test("LIB-006: a folder that may not be read is a problem, and the rest is still found")
    func closedFolder() async throws {
        let folder = try TestFolder()
        try folder.album("music/Open", seed: 1)
        try folder.album("music/Closed", seed: 10, title: "Hidden")
        let closed = folder.file("music/Closed").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        #expect(try await library.albums().map(\.title) == ["Rites"])
        // Open again, it is found by the next scan.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed)
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await Set(library.albums().map(\.title)) == ["Rites", "Hidden"])
    }

    // MARK: - Grouping

    private func grouped(
        _ folder: String, _ id: Int64, artists: [String?], album: String? = "Rites", numbers: [Int]? = nil
    ) -> [GroupingTrack] {
        artists.enumerated().map { index, artist in
            GroupingTrack(
                id: id + Int64(index), folder: folder, filename: "\(index).flac", album: album, albumArtist: artist,
                artist: "Jan", isCompilation: false, trackNumber: numbers?[index] ?? index + 1, discNumber: nil)
        }
    }

    @Test("META-013: an album artist that some tracks lack is asked about")
    func missingAlbumArtist() {
        let result = AlbumGrouper.group(grouped("/m/A", 1, artists: ["Ann", "Ann", nil]))
        #expect(result.suggestions.map(\.reason) == ["Some tracks of this album have no album artist."])
        #expect(result.suggestions.first?.kind == .merge && result.suggestions.first?.title == "Rites")
        #expect(result.albums.count == 2)
    }

    @Test("Section 5.2.1: two folders with the same disc number are asked about, not merged")
    func sameDisc() {
        let result = AlbumGrouper.group(
            grouped("/m/Rites/CD1", 1, artists: ["Jan", "Jan"]) + grouped("/m/Rites/Disc 1", 11, artists: ["Jan", "Jan"]))
        #expect(result.suggestions.map(\.reason) == ["Several folders have the same disc number."])
        #expect(result.albums.count == 2)
    }

    @Test("META-020, UI-026: a favorite goes with the albums when an artist gets a new name")
    func renamedFavorite() throws {
        let db = try Database(path: ":memory:")
        for migration in LibraryStore.migrations { try db.script(migration) }
        func add(_ name: String) throws {
            try db.run(
                """
                INSERT INTO albums (title, artist, is_compilation, is_inferred, is_single, has_number_clash)
                VALUES ('T', ?, 0, 0, 0, 0)
                """, name)
            try LibraryStore.assignArtists(db)
        }
        func artists() throws -> [Int64] { try db.query("SELECT artist_id FROM albums ORDER BY id") { $0.int64(0) } }
        func favorites() throws -> [Int64] { try db.query("SELECT artist_id FROM favorite_artists") { $0.int64(0) } }
        for name in ["Ann", "Bea", "Old", "Old", "Old"] { try add(name) }
        let (ann, bea, old) = (try artists()[0], try artists()[1], try artists()[2])
        try db.run("INSERT INTO favorite_artists VALUES (?, 0)", bea)
        // Two artists become one with a new name. The favorite is the one that stays.
        try db.run("UPDATE albums SET artist = 'New' WHERE id <= 2")
        try LibraryStore.assignArtists(db)
        #expect(try artists()[0] == bea && artists()[1] == bea && favorites() == [bea] && ann != bea)

        // An artist that is split goes to where most of the albums went.
        try add("Cat")
        try add("Dee")
        let dee = try #require(try artists().last)
        try db.run("INSERT INTO favorite_artists VALUES (?, 0)", old)
        try db.run("UPDATE albums SET artist = 'Cat' WHERE id = 3")
        try db.run("UPDATE albums SET artist = 'Dee' WHERE id IN (4, 5)")
        try LibraryStore.assignArtists(db)
        #expect(try Set(favorites()) == [bea, dee])
    }
}
