import AVFAudio
import Foundation
import Testing

@testable import KvilLibrary

/// PERF-004: a small change must not cost as much as a whole scan.
struct ScanCostTests {
    /// Measurable music in folders of its own.
    private func tones(_ folder: TestFolder, _ count: Int) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        for album in 1...count {
            let url = folder.file("music/A\(album)/1.wav")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
            buffer.frameLength = 44_100
            for i in 0..<44_100 { buffer.floatChannelData![0][i] = Float(0.2 * sin(Double(i * album) / 90)) }
            try AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                    AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                ]
            ).write(from: buffer)
        }
    }

    @Test("NORM-037, LIB-002: Kvil's own files cause no new scan, but those of others do", .timeLimit(.minutes(1)))
    func ownFiles() async throws {
        let folder = try TestFolder()
        try tones(folder, 4)
        // The events about the files above must not be mistaken for later ones.
        try await Task.sleep(for: .seconds(1))
        let library = try Library(
            databaseURL: folder.databaseURL, monitorsFolders: true, monitorLatency: 0.1,
            measuresLoudness: true, writesSidecars: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        for album in 1...4 {
            #expect(FileManager.default.fileExists(atPath: folder.file("music/A\(album)/A\(album).r128x.json").path))
        }
        let (revision, checked) = await (library.revision, library.sidecarsChecked)
        try await Task.sleep(for: .seconds(1.5))
        await library.waitUntilIdle()
        #expect(await library.revision == revision)
        #expect(await library.sidecarsChecked == checked)

        // Another program adds music.
        let copy = try Process.run(
            URL(fileURLWithPath: "/bin/cp"),
            arguments: [folder.file("music/A1/1.wav").path, folder.file("music/A2/2.wav").path])
        copy.waitUntilExit()
        var count = 0
        for _ in 0..<200 where count != 5 {
            try await Task.sleep(for: .milliseconds(50))
            count = try await library.tracks().count
        }
        #expect(count == 5)
        await library.waitUntilIdle()
        let sidecar = try #require(Sidecar(try Data(contentsOf: folder.file("music/A2/A2.r128x.json"))))
        #expect(sidecar.tracks.count == 2)
    }

    @Test("LIB-008: opening a folder without changes looks only at that folder, and pages stay as they are")
    func unchangedFolder() async throws {
        let folder = try TestFolder()
        try tones(folder, 5)
        let library = try Library(
            databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true, writesSidecars: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let (revision, checked, groupings) = await (library.revision, library.sidecarsChecked, library.groupings)
        await library.checkFolder(folder.file("music/A3").path)
        await library.waitUntilIdle()
        #expect(await library.sidecarsChecked == checked + 1)
        #expect(await library.revision == revision)
        #expect(await library.groupings == groupings)

        // A file that was deleted is written again, as before.
        try FileManager.default.removeItem(at: folder.file("music/A3/A3.r128x.json"))
        await library.checkFolder(folder.file("music/A3").path)
        await library.waitUntilIdle()
        #expect(FileManager.default.fileExists(atPath: folder.file("music/A3/A3.r128x.json").path))

        // A whole scan still looks at everything.
        let before = await library.sidecarsChecked
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.sidecarsChecked >= before + 5)
    }

    @Test("LIB-002: many changed folders are grouped together, and pages load again once")
    func manyFolders() async throws {
        let folder = try TestFolder()
        for i in 1...8 { try folder.album("music/A\(i)", seed: i * 100, count: 2, title: "Album \(i)") }
        let library = try folder.library(batchSize: 1)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        for i in 1...8 { try folder.write("music/A\(i)/03.aiff", audio: i * 100 + 50, tags: ["TALB": "New \(i)", "TIT2": "x"]) }
        let (revision, groupings) = await (library.revision, library.groupings)
        await withTaskGroup(of: Void.self) { group in
            for i in 1...8 { group.addTask { await library.checkFolder(folder.file("music/A\(i)").path) } }
        }
        await library.waitUntilIdle()
        // Twice if the first folder was done before the others were asked for.
        #expect(await (1...2).contains(library.groupings - groupings))
        #expect(await (1...2).contains(library.revision - revision))
        #expect(try await library.tracks().count == 24)
        let titles = Set(try await library.albums().map(\.title))
        #expect((1...8).allSatisfy { titles.contains("New \($0)") })
        #expect(try await library.store.roots().allSatisfy { !$0.isScanPending })
    }

    @Test("PERF-002: files that were saved but not grouped when Kvil was closed are grouped at the next start")
    func interrupted() async throws {
        let folder = try TestFolder()
        try folder.album("music/A", seed: 1, title: "Old")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        // As a scan does just before it groups.
        try folder.album("music/B", seed: 50, title: "Fresh")
        var files: [ScannedFile] = []
        for (path, stamp) in await FolderWalk(folder.file("music/B").path).files {
            files.append(ScannedFile(path: path, stamp: stamp, result: .success(try await AudioFileReader.read(path))))
        }
        _ = try await library.store.save(files, isGone: { _ in false })
        for root in try await library.store.roots() { try await library.store.setScanPending(root.id, true) }
        #expect(try await !library.albums().contains { $0.title == "Fresh" })

        let next = try folder.library()
        await next.start()
        await next.waitUntilIdle()
        #expect(try await next.albums().contains { $0.title == "Fresh" })
        #expect(try await next.store.roots().allSatisfy { !$0.isScanPending })
    }

    @Test("SRCH-009: progress does not make the next search slower")
    func searching() async throws {
        let folder = try TestFolder()
        try folder.album("music/A", seed: 1, title: "Old")
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        _ = try await library.search("old")
        #expect(await library.hasSearchIndex)
        await library.checkFolder(folder.file("music/A").path)
        await library.waitUntilIdle()
        #expect(await library.hasSearchIndex)
        try folder.album("music/B", seed: 50, title: "Fresh")
        await library.checkFolder(folder.file("music/B").path)
        await library.waitUntilIdle()
        #expect(try await library.search("fresh").albums.count == 1)
    }
}
