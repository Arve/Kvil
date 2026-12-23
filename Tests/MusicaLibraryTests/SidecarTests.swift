import AVFAudio
import Foundation
import Testing

@testable import MusicaLibrary

struct SidecarTests {
    private func tone(_ folder: TestFolder, _ name: String, _ level: Double) throws {
        let url = folder.file(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_200)!
        buffer.frameLength = 88_200
        for i in 0..<88_200 {
            buffer.floatChannelData![0][i] = Float(
                pow(10, level / 20) * sin(2 * .pi * 997 * Double(i) / 44_100))
        }
        try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24,
                AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
            ]
        ).write(from: buffer)
    }

    private func library(_ folder: TestFolder, database: String = "db", writes: Bool = true) throws -> Library {
        try Library(
            databaseURL: folder.file("\(database)/Library.sqlite"), monitorsFolders: false,
            measuresLoudness: true, writesSidecars: writes)
    }

    private func scan(_ library: Library, _ folder: TestFolder) async {
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
    }

    private func read(_ folder: TestFolder, _ name: String) throws -> Sidecar {
        try #require(Sidecar(try Data(contentsOf: folder.file(name))))
    }

    private func change(_ url: URL, _ edit: (inout Sidecar) -> Void) throws {
        var sidecar = try #require(Sidecar(try Data(contentsOf: url)))
        edit(&sidecar)
        try sidecar.data().write(to: url)
    }

    @Test("NORM-037: each folder gets one file that follows the schema, and no other file is touched")
    func written() async throws {
        let folder = try TestFolder()
        try tone(folder, "music/Høst/1.wav", -20)
        try tone(folder, "music/Høst/2.wav", -12)
        try tone(folder, "music/Høst/3.wav", -200)
        try folder.writeData("music/Høst/4.flac", Data("not audio".utf8))
        try folder.writeData("music/Høst/Høst.r128x.log", Data("FILE\n1.wav -20.0 0.0 -20.0".utf8))
        // The folder's own date changes when a file is added to it.
        func files() throws -> [String: String] {
            try folder.contents("music").filter { !$0.value.hasPrefix("folder") }
        }
        let before = try files()
        let library = try library(folder)
        await scan(library, folder)

        var after = try files()
        #expect(after.removeValue(forKey: "Høst/Høst.r128x.json") != nil)
        #expect(after == before)

        let sidecar = try read(folder, "music/Høst/Høst.r128x.json")
        #expect(sidecar.tracks.map(\.filename) == ["1.wav", "2.wav", "3.wav", "4.flac"])
        #expect(sidecar.tracks.map(\.hasErrors) == [false, false, true, true])
        #expect(sidecar.tracks.map { $0.error == nil } == [true, true, false, false])
        #expect(sidecar.album?.hasErrors == true)
        let first = try AudioMeasurer.measure(folder.file("music/Høst/1.wav").path)
        #expect(sidecar.tracks[0].fingerprint == first.fingerprint)
        #expect(abs(sidecar.tracks[0].r128!.loudness - first.loudness) < 0.006)
        #expect(abs(sidecar.tracks[1].replayGain!.albumPeak - pow(10, -12.0 / 20)) < 0.01)
        #expect(sidecar.tracks[0].replayGain!.albumGain == sidecar.tracks[1].replayGain!.albumGain)

        let schema = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Schemas/r128x.schema.json")
        func json(_ url: URL) throws -> Any { try JSONSerialization.jsonObject(with: Data(contentsOf: url)) }
        let file = try #require(try json(folder.file("music/Høst/Høst.r128x.json")) as? [String: Any])
        #expect(violations(file, try json(schema)) == [])
        // The check itself notices a missing name.
        var broken = file
        broken["album"] = ["artist": "Jan"]
        #expect(violations(broken, try json(schema)) == ["album: title is missing"])
    }

    @Test("PERF-003: unchanged results are not written again")
    func unchanged() async throws {
        let folder = try TestFolder()
        for i in 1...2 { try tone(folder, "music/A/\(i).wav", -20.123 * Double(i)) }
        let library = try library(folder)
        await scan(library, folder)
        let (written, writes) = (try folder.contents("music"), await library.store.totalChanges)
        #expect(written["A/A.r128x.json"] != nil)
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try folder.contents("music") == written)
        #expect(await library.store.totalChanges - writes == 2)  // The scan-pending flag.

        // Nor when only the time differs, as when another Mac has measured the same music.
        try change(folder.file("music/A/A.r128x.json")) { $0.scannedAt = "2026-01-01T00:00:00Z" }
        let other = try folder.contents("music")
        await library.rescan()
        await library.waitUntilIdle()
        await scan(try self.library(folder, database: "db2"), folder)
        #expect(try folder.contents("music") == other)

        // Nor when the database does not know yet that the file is there.
        var same = try read(folder, "music/A/A.r128x.json")
        same.scannedAt = nil
        _ = try Sidecar.write(same, to: folder.file("music/A/A.r128x.json").path)
        #expect(try folder.contents("music") == other)
    }

    @Test("NORM-037: an album in two folders is written when all of it is measured, with one album gain")
    func twoFolders() async throws {
        let folder = try TestFolder()
        try tone(folder, "music/A/1.wav", -20)
        try tone(folder, "music/B/1.wav", -8)
        let library = try library(folder)
        await library.setMeasuringPaused(true)
        await scan(library, folder)
        await library.overrideGrouping(of: Set(try await library.folders().map(\.path)), as: .sameAlbum)
        await library.waitUntilIdle()
        #expect(!FileManager.default.fileExists(atPath: folder.file("music/A/A.r128x.json").path))

        await library.setMeasuringPaused(false)
        await library.waitUntilIdle()
        let gains = try ["A", "B"].map {
            try read(folder, "music/\($0)/\($0).r128x.json").tracks[0].replayGain!
        }
        #expect(gains[0].albumGain == gains[1].albumGain && gains[0].trackGain != gains[1].trackGain)

        // Names follow corrections, and gains follow the grouping, without measuring again.
        let measured = await library.filesMeasured
        await library.overrideGrouping(
            of: Set(try await library.folders().map(\.path)), as: .separate)
        await library.correct(try await library.tracks().map(\.id), [.album: .value("Vår")])
        await library.waitUntilIdle()
        let a = try read(folder, "music/A/A.r128x.json")
        #expect(a.album?.title == "Vår")
        // The album's comes from blocks in steps of 0.1 LU.
        #expect(abs(a.tracks[0].replayGain!.albumGain - a.tracks[0].replayGain!.trackGain) < 0.06)
        #expect(await library.filesMeasured == measured)
    }

    @Test("Section 9.2: a new library uses the values at once, and keeps those whose fingerprint matches")
    func reconciled() async throws {
        let folder = try TestFolder()
        for i in 1...2 { try tone(folder, "music/A/\(i).wav", -20) }
        await scan(try library(folder), folder)
        try change(folder.file("music/A/A.r128x.json")) {
            $0.tracks[0].r128!.loudness = -31
            $0.tracks[1].r128!.loudness = -9
            $0.tracks[1].fingerprint = "of other audio"
        }

        let new = try library(folder, database: "db2")
        await new.setMeasuringPaused(true)
        await scan(new, folder)
        let id = try #require(try await new.albums().first?.id)
        var loudness = try #require(await new.loudness(id))
        #expect(loudness.loudest == -9 && loudness.temporaryCount == 2)

        await new.setMeasuringPaused(false)
        await new.waitUntilIdle()
        loudness = try #require(await new.loudness(id))
        #expect(loudness.temporaryCount == 0)
        let tracks = try read(folder, "music/A/A.r128x.json").tracks
        #expect(tracks[0].r128!.loudness == -31)
        #expect(abs(tracks[1].r128!.loudness - -23) < 0.2)
        #expect(tracks[0].fingerprint == tracks[1].fingerprint)

        // Where the database matches the audio, it wins, and the file is corrected.
        try change(folder.file("music/A/A.r128x.json")) { $0.tracks[1].r128!.loudness = -5 }
        await new.rescan()
        await new.waitUntilIdle()
        #expect(try read(folder, "music/A/A.r128x.json").tracks == tracks)
    }

    @Test("Section 9.2: values beside the music are not used for audio that has changed since")
    func changedAudio() async throws {
        let folder = try TestFolder()
        for i in 1...2 { try tone(folder, "music/A/\(i).wav", -20) }
        let library = try library(folder)
        await scan(library, folder)
        await library.setMeasuringPaused(true)
        try tone(folder, "music/A/1.wav", -6)
        await library.rescan()
        await library.waitUntilIdle()
        let id = try #require(try await library.albums().first?.id)
        #expect(await library.loudness(id)?.waitingCount == 1)
        #expect(await library.loudness(id)?.temporaryCount == 0)
        await library.setMeasuringPaused(false)
        await library.waitUntilIdle()
        #expect(abs(try read(folder, "music/A/A.r128x.json").tracks[0].r128!.truePeak - -6) < 0.1)
    }

    @Test("NORM-038: files that are not understood, or newer, are left alone and reported",
        arguments: ["my notes", #"{"schema": "r128x", "schema_version": "2.0", "tracks": []}"#,
            #"{"schema": "r128x", "schema_version": "1.7", "tracks": [], "extra": 1}"#])
    func foreign(_ text: String) async throws {
        let folder = try TestFolder()
        try tone(folder, "music/A/1.wav", -20)
        try folder.writeData("music/A/A.r128x.json", Data(text.utf8))
        let before = try folder.contents("music")
        let library = try library(folder)
        await scan(library, folder)
        #expect(try folder.contents("music") == before)
        #expect(
            try await library.store.loudnessStatus().sidecarProblems
                == [ScanIssue(
                    path: folder.file("music/A/A.r128x.json").path,
                    reason: text.contains("1.7") ? Sidecar.writtenByNewer : Sidecar.notUnderstood)])

        // Once it is gone, Musica writes its own, also when that one is deleted.
        for _ in 1...2 {
            try FileManager.default.removeItem(at: folder.file("music/A/A.r128x.json"))
            await library.rescan()
            await library.waitUntilIdle()
            #expect(try read(folder, "music/A/A.r128x.json").tracks.count == 1)
            #expect(try await library.store.loudnessStatus().sidecarProblemCount == 0)
        }
    }

    @Test("NORM-038: a link is not followed, so what it points to stays as it is")
    func link() async throws {
        let folder = try TestFolder()
        try tone(folder, "music/A/1.wav", -20)
        try folder.writeData("other.json", try Sidecar(album: nil, tracks: [], scannedAt: nil).data())
        try FileManager.default.createSymbolicLink(
            at: folder.file("music/A/A.r128x.json"), withDestinationURL: folder.file("other.json"))
        let before = try Data(contentsOf: folder.file("other.json"))
        let library = try library(folder)
        await scan(library, folder)
        #expect(try Data(contentsOf: folder.file("other.json")) == before)
        #expect(try await library.store.loudnessStatus().sidecarProblemCount == 1)
    }

    @Test("NORM-039: a folder that cannot be written to is reported and tried again; its music still plays")
    func readOnly() async throws {
        let folder = try TestFolder()
        try tone(folder, "music/A/1.wav", -20)
        let path = folder.file("music/A").path
        func allow(_ mode: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
        }
        try allow(0o555)
        defer { try? allow(0o755) }
        let library = try library(folder)
        await scan(library, folder)
        let problem = try #require(try await library.store.loudnessStatus().sidecarProblems.first)
        #expect(problem.path == path + "/A.r128x.json")
        #expect(problem.reason.hasPrefix("This file could not be written."))
        #expect(try await library.tracks().allSatisfy(\.isMeasured))

        try allow(0o755)
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.store.loudnessStatus().sidecarProblemCount == 0)
        #expect(try read(folder, "music/A/A.r128x.json").tracks.count == 1)
    }
}

/// The part of JSON Schema that `Schemas/r128x.schema.json` uses.
private func violations(_ value: Any, _ schema: Any, _ path: String = "") -> [String] {
    if let isAllowed = schema as? Bool { return isAllowed ? [] : ["\(path)must not be there"] }
    guard let schema = schema as? [String: Any] else { return ["\(path)unknown schema"] }
    var result: [String] = []
    func isType(_ name: String) -> Bool {
        switch name {
        case "object": value is [String: Any]
        case "array": value is [Any]
        case "string": value is String
        case "null": value is NSNull
        case "boolean": (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        case "number": (value as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false
        default: false
        }
    }
    if let type = schema["type"] {
        if !(type as? [String] ?? [type as! String]).contains(where: isType) { return ["\(path)wrong type"] }
    }
    if let const = schema["const"], !(value as AnyObject).isEqual(const) { result.append("\(path)wrong value") }
    if let text = value as? String {
        if let pattern = schema["pattern"] as? String, text.range(of: pattern, options: .regularExpression) == nil {
            result.append("\(path)wrong form")
        }
        if schema["format"] as? String == "date-time", (try? Date(text, strategy: .iso8601)) == nil {
            result.append("\(path)no date")
        }
        if text.count < schema["minLength"] as? Int ?? 0 { result.append("\(path)too short") }
    }
    if let number = value as? Double, let minimum = schema["minimum"] as? Double, number < minimum {
        result.append("\(path)too small")
    }
    if let items = schema["items"], let array = value as? [Any] {
        for (i, item) in array.enumerated() { result += violations(item, items, "\(path)\(i): ") }
    }
    if let object = value as? [String: Any] {
        let properties = schema["properties"] as? [String: Any] ?? [:]
        for name in schema["required"] as? [String] ?? [] where object[name] == nil {
            result.append("\(path)\(name) is missing")
        }
        for (name, item) in object {
            if let property = properties[name] {
                result += violations(item, property, "\(path)\(name): ")
            } else if schema["additionalProperties"] as? Bool == false {
                result.append("\(path)\(name) is unknown")
            }
        }
    }
    for part in schema["allOf"] as? [[String: Any]] ?? [] {
        let branch = violations(value, part["if"]!).isEmpty ? "then" : "else"
        result += violations(value, part[branch]!, path)
    }
    return result
}
