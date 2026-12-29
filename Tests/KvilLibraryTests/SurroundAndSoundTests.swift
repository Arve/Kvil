import AVFAudio
import Foundation
import Testing

@testable import KvilLibrary

private let rate = 48_000

/// Synthetic audio, one array per channel. CAF keeps the name of any channel layout.
private func write(
    _ folder: TestFolder, _ name: String, _ channels: [[Float]], _ tag: AudioChannelLayoutTag
) throws -> String {
    let url = folder.file(name)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let layout = try #require(AVAudioChannelLayout(layoutTag: tag))
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channelLayout: layout)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(channels[0].count)))
    buffer.frameLength = buffer.frameCapacity
    for (i, samples) in channels.enumerated() {
        buffer.floatChannelData![i].update(from: samples, count: samples.count)
    }
    try AVAudioFile(
        forWriting: url,
        settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels.count,
            AVChannelLayoutKey: Data(bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size),
        ]
    ).write(from: buffer)
    return url.path
}

private func tone(_ frequencies: [Double], seconds: Int, level: Double) -> [Float] {
    (0..<seconds * rate).map { i in
        Float(frequencies.reduce(0) { $0 + level * sin(2 * .pi * $1 * Double(i) / Double(rate)) })
    }
}

/// Short bursts of noise over a faint tone, twice a second.
private func hits(seconds: Int) -> [Float] {
    var state = UInt32(1)
    return (0..<seconds * rate).map { i in
        state = state &* 1_664_525 &+ 1_013_904_223
        let noise = (Float(state >> 16) / 32_768 - 1) * Float(exp(-Double(i % (rate / 2)) / 800))
        return 0.5 * (noise + 0.02 * sin(Float(i) * 0.06))
    }
}

struct SurroundAndSoundTests {
    /// How much louder a pair of channels measures than the front pair does.
    private func gain(_ used: Set<Int>, of count: Int, _ tag: AudioChannelLayoutTag) throws -> Double {
        let folder = try TestFolder()
        let (sound, none) = (tone([997], seconds: 4, level: 0.07), [Float](repeating: 0, count: 4 * rate))
        func loudness(_ used: Set<Int>) throws -> Double {
            try AudioMeasurer.measure(
                write(folder, "\(used.sorted()).caf", (0..<count).map { used.contains($0) ? sound : none }, tag)
            ).loudness
        }
        return try loudness(used) - loudness([0, 1])
    }

    @Test("Of seven channels, those at the sides count 1.5 dB more, and those behind do not")
    func seven() throws {
        // Left, right, centre, bass, left and right surround, left and right behind.
        let tag = kAudioChannelLayoutTag_MPEG_7_1_C
        #expect(abs(try gain([4, 5], of: 8, tag) - 1.5) < 0.05)
        #expect(abs(try gain([6, 7], of: 8, tag)) < 0.05)
        #expect(abs(try gain([0, 1, 3], of: 8, tag)) < 0.01)
    }

    @Test("The only pair of surround channels counts as such, also when it is called rear")
    func rearOnly() throws {
        #expect(abs(try gain([4, 5], of: 6, kAudioChannelLayoutTag_WAVE_5_1_B) - 1.5) < 0.05)
    }

    @Test("A single channel behind the listener counts as one in front")
    func behind() throws {
        // Left, right, centre, bass, left surround, right surround, centre behind.
        #expect(abs(try gain([6, 2], of: 7, kAudioChannelLayoutTag_MPEG_6_1_A)) < 0.05)
    }

    @Test("SRCH-016, SRCH-018: bass, brightness, hardness and busyness order and limit the tracks")
    func soundSearch() async throws {
        let folder = try TestFolder()
        for (name, samples) in [
            ("Deep", tone([60, 220], seconds: 12, level: 0.1)),
            ("High", tone([1_500, 5_000], seconds: 12, level: 0.1)), ("Hits", hits(seconds: 12)),
        ] { _ = try write(folder, "music/\(name)/01.caf", [samples, samples], kAudioChannelLayoutTag_Stereo) }
        let library = try Library(databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        func found(_ text: String) async throws -> [String] {
            try await library.search(text + " kind:track").tracks.map {
                guard case .track(let track) = $0 else { return "" }
                return ((track.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            }
        }
        #expect(try await found("sort:bass").first == "Deep")
        #expect(try await found("sort:brightness").last == "Deep")
        #expect(try await found("sort:hardness").first == "Hits")
        #expect(try await found("sort:busyness").first == "Hits")
        #expect(try await found("bass:>90") == ["Deep"])
        #expect(try await found("brightness:<10") == ["Deep"])
        #expect(try await found("hardness:>90") == ["Hits"])
        #expect(try await found("busyness:>90") == ["Hits"])
    }

    @Test("LIB-001: removing a folder while others are read leaves the others complete")
    func removing() async throws {
        let folder = try TestFolder()
        try folder.album("one/A", seed: 10, count: 9)
        try folder.album("two/B", seed: 40, count: 9)
        try folder.album("three/C", seed: 70, count: 9)
        let library = try folder.library(batchSize: 1)
        for name in ["one", "two", "three"] { await library.addRoot(folder.file(name)) }
        let first = try #require(try await library.store.roots().first { $0.path.hasSuffix("/one") })
        await library.removeRoot(first.id)
        await library.waitUntilIdle()
        #expect(try await library.store.roots().count == 2)
        let folders = try await library.search("Track kind:track").tracks.map { hit -> String in
            guard case .track(let track) = hit else { return "" }
            return ((track.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        }
        #expect(folders.count == 18 && Set(folders) == ["B", "C"])
    }

    @Test("LIB-003: removing a folder during a new scan does not make Kvil forget the folders that wait")
    func removingDuringRescan() async throws {
        let folder = try TestFolder()
        for (index, name) in ["one", "two", "three"].enumerated() {
            try folder.album("\(name)/A", seed: 10 + index * 30, count: 3)
        }
        let library = try folder.library(batchSize: 1)
        for name in ["one", "two", "three"] { await library.addRoot(folder.file(name)) }
        await library.waitUntilIdle()
        for (index, name) in ["one", "two", "three"].enumerated() {
            try folder.album("\(name)/New", seed: 200 + index * 30, count: 9)
        }
        let first = try #require(try await library.store.roots().first { $0.path.hasSuffix("/one") })
        await library.rescan()
        await library.removeRoot(first.id)
        await library.waitUntilIdle()
        #expect(try await library.search("Track kind:track").tracks.count == 24)
    }

    @Test("LIB-001: a folder that cannot be opened is told, also when others are added with it", arguments: [true, false])
    func missingAmongOthers(isLast: Bool) async throws {
        // Several times, because the scan of the other folder runs at the same time.
        for _ in 0..<10 {
            let folder = try TestFolder()
            try folder.album("music/A", seed: 1)
            let library = try folder.library()
            let names = isLast ? ["music", "missing"] : ["missing", "music"]
            await library.addRoots(names.map(folder.file))
            await library.waitUntilIdle()
            for await snapshot in await library.snapshots() {
                #expect(snapshot.failure == "The folder missing cannot be opened." && snapshot.roots.count == 1)
                break
            }
            // The next scan starts afresh.
            await library.rescan()
            await library.waitUntilIdle()
            for await snapshot in await library.snapshots() {
                #expect(snapshot.failure == nil)
                break
            }
        }
    }
}
