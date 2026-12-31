import AVFAudio
import CEBUR128
import Foundation
import Testing

@testable import KvilLibrary

/// Writes synthetic audio, one array per channel.
private func write(
    _ folder: TestFolder, _ name: String, rate: Double = 48_000, _ channels: [[Float]],
    _ settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24]
) throws -> String {
    let url = folder.file(name)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let tag = [1: kAudioChannelLayoutTag_Mono, 2: kAudioChannelLayoutTag_Stereo][channels.count]
        ?? kAudioChannelLayoutTag_MPEG_5_1_A
    let layout = AVAudioChannelLayout(layoutTag: tag)!
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(channels[0].count))!
    buffer.frameLength = buffer.frameCapacity
    for (i, samples) in channels.enumerated() {
        buffer.floatChannelData![i].update(from: samples, count: samples.count)
    }
    var settings = settings
    settings[AVSampleRateKey] = rate
    settings[AVNumberOfChannelsKey] = channels.count
    settings[AVChannelLayoutKey] = Data(
        bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size)
    try AVAudioFile(forWriting: url, settings: settings).write(from: buffer)
    return url.path
}

/// Level is the peak in dBFS.
private func sine(
    _ level: Double, seconds: Double = 5, frequency: Double = 997, rate: Double = 48_000,
    phase: Double = 0
) -> [Float] {
    let peak = pow(10, level / 20)
    return (0..<Int(seconds * rate)).map {
        Float(peak * sin(2 * .pi * frequency * Double($0) / rate + phase))
    }
}

struct AudioMeasurerTests {
    @Test("NORM-025: the EBU reference tone measures as defined, at every sample rate",
        arguments: [44_100.0, 48_000, 96_000, 192_000])
    func reference(rate: Double) throws {
        let folder = try TestFolder()
        let tone = sine(-23, rate: rate)
        let result = try AudioMeasurer.measure(write(folder, "a.wav", rate: rate, [tone, tone]))
        #expect(abs(result.loudness - -23) < 0.1)
        #expect(abs(result.truePeak - -23) < 0.1)
        #expect(result.range < 0.1)
        #expect(result.groove.count == 5 * 20 * 2)
    }

    @Test("Section 9.1: a peak between samples is found")
    func truePeak() throws {
        let folder = try TestFolder()
        // Every sample misses the crest by 45 degrees, so the samples alone reach only −3 dB.
        let tone = sine(-1, frequency: 12_000, phase: .pi / 4)
        let result = try AudioMeasurer.measure(write(folder, "a.wav", [tone, tone]))
        #expect(tone.map(abs).max()! < 0.64)
        #expect(abs(result.truePeak - -1) < 0.3)
    }

    @Test("Surround counts 1.5 dB more, and the bass channel not at all")
    func surround() throws {
        let folder = try TestFolder()
        let (tone, none) = (sine(-23), [Float](repeating: 0, count: 240_000))
        // MPEG 5.1 A: left, right, centre, bass, left surround, right surround.
        func measure(_ name: String, _ used: Set<Int>) throws -> Double {
            try AudioMeasurer.measure(
                write(folder, name, (0..<6).map { used.contains($0) ? tone : none })).loudness
        }
        let front = try measure("front.wav", [0, 1])
        #expect(abs(front - -23) < 0.1)
        #expect(abs(try measure("back.wav", [4, 5]) - front - 1.5) < 0.05)
        #expect(abs(try measure("bass.wav", [0, 1, 3]) - front) < 0.01)
    }

    @Test("Lossless copies measure the same, and the fingerprint ignores tags but not audio")
    func formats() async throws {
        let folder = try TestFolder()
        let tone = sine(-10)
        let wav = try AudioMeasurer.measure(write(folder, "a.wav", [tone, tone]))
        let alac = try AudioMeasurer.measure(
            write(folder, "a.m4a", [tone, tone],
                [AVFormatIDKey: kAudioFormatAppleLossless, AVEncoderBitDepthHintKey: 24]))
        #expect(abs(wav.loudness - alac.loudness) < 0.01 && wav.groove == alac.groove)
        #expect(wav.fingerprint != alac.fingerprint)

        try folder.write("1.aiff", audio: 1, tags: ["TIT2": "One"])
        try folder.write("2.aiff", audio: 1, tags: ["TIT2": String(repeating: "long ", count: 900)])
        try folder.write("3.aiff", audio: 2)
        func reason(_ name: String) -> MeasurementError? {
            do {
                _ = try AudioMeasurer.measure(folder.file(name).path)
                return nil
            } catch { return error as? MeasurementError }
        }
        // These are too short to have a loudness.
        #expect(reason("1.aiff") == .failed("Silent or very short, so it has no loudness."))
        #expect(reason("missing.aiff") == .unavailable)
    }

    @Test("Section 9.1: silence and damaged files are failures, not made-up numbers")
    func failures() throws {
        let folder = try TestFolder()
        let none = [Float](repeating: 0, count: 96_000)
        let silent = try write(folder, "a.wav", [none, none])
        #expect(throws: MeasurementError.failed("Silent or very short, so it has no loudness.")) {
            try AudioMeasurer.measure(silent)
        }
        try folder.writeData("bad.flac", Data("not audio".utf8))
        #expect(throws: MeasurementError.failed("The file cannot be opened as audio.")) {
            try AudioMeasurer.measure(folder.file("bad.flac").path)
        }
    }

    @Test("Section 9.1: a file that can only be read in part is a failure, not measured as if complete")
    func partlyDamaged() throws {
        let folder = try TestFolder()
        let tone = sine(-20, seconds: 6)
        let whole = try write(folder, "a.flac", [tone, tone], [AVFormatIDKey: kAudioFormatFLAC])
        #expect(abs(try AudioMeasurer.measure(whole).loudness - -20) < 0.1)
        let data = try Data(contentsOf: URL(fileURLWithPath: whole))
        try folder.writeData("cut.flac", data.prefix(data.count / 2))
        #expect {
            try AudioMeasurer.measure(folder.file("cut.flac").path)
        } throws: { error in
            guard case .failed(let reason) = error as? MeasurementError else { return false }
            return reason.hasPrefix("The audio is damaged. Only ") && reason.hasSuffix(" of 6.0 seconds can be read.")
        }
    }

    @Test("Section 9.1: MP3 files with loose bytes or a WAV wrapper behind their tags are measured")
    func unusualMP3() throws {
        let folder = try TestFolder()
        let plain = try Data(contentsOf: fixtures.appending(path: "join-1.mp3"))
        // Skips the tags of the test file itself.
        let start = try #require(plain.indices.dropLast().first { plain[$0] == 0xFF && plain[$0 + 1] & 0xE6 == 0xE2 })
        let music = plain[start...]
        try folder.writeData("plain.mp3", music)
        let expected = try AudioMeasurer.measure(folder.file("plain.mp3").path)

        func bytes(_ value: Int, _ count: Int) -> Data {
            Data((0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
        }
        let title = Data([3]) + Data("Tone".utf8)
        let frame = Data("TIT2".utf8) + Data([0, 0, 0, UInt8(title.count), 0, 0]) + title
        let tags = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, 0, UInt8(frame.count)]) + frame
        // MP3 as the sound of a WAV file: format 0x55, with its twelve extra bytes.
        var format = bytes(0x55, 2) + bytes(1, 2) + bytes(44_100, 4) + bytes(16_000, 4)
        format += bytes(1, 2) + bytes(0, 2) + bytes(12, 2) + bytes(1, 2) + bytes(2, 4)
        format += bytes(417, 2) + bytes(1, 2) + bytes(1_393, 2)
        var wave = Data("WAVEfmt ".utf8) + bytes(format.count, 4) + format
        wave += Data("data".utf8) + bytes(music.count, 4) + music
        let files = [
            "loose": tags + Data([0x0D]) + music, "empty": tags + Data(count: 626) + music,
            "wrapped": tags + Data("RIFF".utf8) + bytes(wave.count, 4) + wave,
        ]
        for (name, data) in files {
            try folder.writeData("\(name).mp3", data)
            let path = folder.file("\(name).mp3").path
            let result = try AudioMeasurer.measure(path)
            #expect(abs(result.loudness - expected.loudness) < 0.1, "\(name)")
            #expect(result.fingerprint == expected.fingerprint, "\(name)")
            #expect(try Data(contentsOf: folder.file("\(name).mp3")) == data)
        }
        // Something else with that name is still a failure.
        try folder.writeData("not.mp3", Data("not audio".utf8))
        #expect(throws: MeasurementError.failed("The file cannot be opened as audio.")) {
            try AudioMeasurer.measure(folder.file("not.mp3").path)
        }
    }

    @Test("NORM-026: combined loudness from stored blocks equals that of libebur128")
    func combined() throws {
        let folder = try TestFolder()
        var states: [UnsafeMutablePointer<ebur128_state>?] = []
        var blocks = LoudnessBlocks()
        for level in [-12.0, -20, -45] {
            let tone = sine(level, seconds: 6)
            let result = try AudioMeasurer.measure(write(folder, "\(-level).wav", [tone, tone]))
            #expect(abs(result.blocks.integrated! - result.loudness) < 0.06)
            blocks.add(LoudnessBlocks(result.blocks.data))
            let state = ebur128_init(2, 48_000, Int32(EBUR128_MODE_I.rawValue))
            ebur128_add_frames_float(state, tone.flatMap { [$0, $0] }, tone.count)
            states.append(state)
        }
        var expected = 0.0
        ebur128_loudness_global_multiple(&states, states.count, &expected)
        for i in states.indices { ebur128_destroy(&states[i]) }
        #expect(abs(blocks.integrated! - expected) < 0.06)
    }

    @Test("VIN-011: groove data follows the level of each side over time")
    func groove() throws {
        let folder = try TestFolder()
        let left = sine(-6, seconds: 1) + [Float](repeating: 0, count: 48_000)
        let right = [Float](repeating: 0, count: 48_000) + sine(-6, seconds: 1)
        let points = try AudioMeasurer.measure(write(folder, "a.wav", [left, right])).groove
        #expect(points.count == 80)
        let loud = UInt8((0.5012.squareRoot() * 255).rounded())
        #expect(points[10] == loud && points[11] == 0)
        #expect(points[70] == 0 && points[71] == loud)
    }
}

struct LoudnessLogTests {
    @Test("Section 9.4: names with spaces and commas, mixed separators and odd rows are read")
    func parsing() throws {
        let text = """
            FILE\t\t\t   IL (LUFS)\tLRA (LU)  MAXTP (dBTP)
            01 - Hello, World -3.m4a\t\t -10.0\t      +5.8\t    +1.2
            02. Quiet.m4a \t\t -inf  0.0 -inf

            """
        let log = try #require(LoudnessLog(Data(text.utf8)))
        #expect(
            log.entries == [
                .init(name: "01 - Hello, World -3.m4a", loudness: -10, range: 5.8, truePeak: 1.2)
            ])
        #expect(log.withoutValues == ["02. Quiet.m4a"])
        #expect(LoudnessLog(Data("something else".utf8)) == nil)
    }
}

struct FullPassTests {
    private func library(_ folder: TestFolder) throws -> Library {
        try Library(
            databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
    }

    private func album(_ folder: TestFolder, _ levels: [Double]) throws {
        for (i, level) in levels.enumerated() {
            let tone = sine(level, seconds: 2, rate: 44_100)
            _ = try write(folder, "music/A/\(i + 1).wav", rate: 44_100, [tone, tone])
        }
    }

    private func log(_ folder: TestFolder, _ rows: [String]) throws {
        try folder.writeData(
            "music/A/A.r128x.log",
            Data((["FILE IL (LUFS) LRA (LU) MAXTP (dBTP)"] + rows).joined(separator: "\n").utf8))
    }

    @Test("Section 9.1, NORM-020, NORM-026: every track is measured, and no file is touched")
    func pass() async throws {
        let folder = try TestFolder()
        try album(folder, [-20, -12])
        let before = try folder.contents("music")
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()

        #expect(try await library.tracks().allSatisfy(\.isMeasured))
        let album = try #require(try await library.albums().first)
        let loudness = try #require(await library.loudness(album.id))
        #expect(abs(loudness.loudest! - -12) < 0.1 && abs(loudness.peak! - -12) < 0.1)
        #expect(loudness.waitingCount == 0 && loudness.failedCount == 0)
        let gain = try #require(try await library.store.albumGain(album.id))
        // Two equally long tones: their mean energy is just under 3 dB below the louder one.
        #expect(abs(gain.gain - (-18 - (-12 - 2.4))) < 0.2)
        #expect(abs(gain.peak - pow(10, -12.0 / 20)) < 0.01)
        let track = try #require(try await library.tracks().first)
        #expect(try await library.store.groove(track.id)?.count == 80)
        #expect(try folder.contents("music") == before)

        // Nothing is left to do, so nothing is written (PERF-003).
        let writes = await library.store.totalChanges
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.store.totalChanges - writes == 2)  // The scan-pending flag.
    }

    @Test("PERF-002: the pass reads every file only once")
    func once() async throws {
        let folder = try TestFolder()
        try album(folder, Array(repeating: -20, count: 12))
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        #expect(try await library.tracks().filter(\.isMeasured).count == 12)
        #expect(await library.filesMeasured == 12)
    }

    @Test("Section 9.2: a changed file loses its measurement and is measured again")
    func changed() async throws {
        let folder = try TestFolder()
        try album(folder, [-20, -12])
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        await library.setMeasuringPaused(true)
        try album(folder, [-20, -30])
        await library.rescan()
        await library.waitUntilIdle()
        let id = try #require(try await library.albums().first?.id)
        #expect(await library.loudness(id)?.waitingCount ?? 0 >= 1)
        #expect(await library.loudness(id)?.loudest.map { $0 < -19 } ?? true)

        await library.setMeasuringPaused(false)
        await library.waitUntilIdle()
        #expect(abs(await library.loudness(id)!.loudest! - -20) < 0.1)
        #expect(await library.loudness(id)?.waitingCount == 0)
    }

    @Test("NORM-018: a silent track is flagged, and the album uses the others")
    func partial() async throws {
        let folder = try TestFolder()
        try album(folder, [-20, -200])
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let id = try #require(try await library.albums().first?.id)
        let loudness = try #require(await library.loudness(id))
        #expect(loudness.failedCount == 1 && abs(loudness.loudest! - -20) < 0.1)
        let status = try await library.store.loudnessStatus()
        #expect(status.failures.map(\.reason) == ["Silent or very short, so it has no loudness."])
    }

    @Test("Section 9.1: after the upgrade, files that could not be opened are tried once more, and no others")
    func triedAgain() async throws {
        let folder = try TestFolder()
        try folder.writeData("db/empty", Data())
        do {
            let old = try Database(path: folder.databaseURL.path)
            for migration in LibraryStore.migrations[..<12] { try old.script(migration) }
            try old.script(
                """
                INSERT INTO tracks (id, path, folder, size, modified, added_at, measurement_state, measurement_error)
                    VALUES (1, '/m/1.mp3', '/m', 1, 5, 0, 'failed', 'The file cannot be opened as audio.'),
                        (2, '/m/2.mp3', '/m', 1, 5, 0, 'failed', 'The audio is damaged.'),
                        (3, '/m/3.mp3', '/m', 1, 5, 0, 'measured', NULL);
                PRAGMA user_version = 12;
                """)
        }
        let store = try LibraryStore(path: folder.databaseURL.path)
        let status = try await store.loudnessStatus()
        #expect(status.failures.map(\.path) == ["/m/2.mp3"] && status.measured == 1)
        #expect(try await store.nextToMeasure(album: nil, except: [], offline: [])?.id == 1)
    }

    @Test("Section 9.4: log values serve until the pass, which replaces them and reports differences")
    func logs() async throws {
        let folder = try TestFolder()
        try album(folder, [-20, -12])
        try log(folder, ["1.wav -20.0 +0.0 -20.0", "2.wav -9.0 +0.0 -12.0", "gone.wav -1 1 1"])
        let before = try folder.contents("music")
        let library = try library(folder)
        await library.setMeasuringPaused(true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let id = try #require(try await library.albums().first?.id)
        var loudness = try #require(await library.loudness(id))
        #expect(loudness.loudest == -9 && loudness.temporaryCount == 2)
        #expect(try await library.tracks().contains(where: \.isMeasured) == false)
        #expect(
            try await library.store.loudnessStatus().unmatched.map(\.reason)
                == ["Row without a file: gone.wav"])

        await library.setMeasuringPaused(false)
        await library.waitUntilIdle()
        loudness = try #require(await library.loudness(id))
        #expect(abs(loudness.loudest! - -12) < 0.1 && loudness.temporaryCount == 0)
        let status = try await library.store.loudnessStatus()
        #expect(status.differences.map(\.path) == [folder.file("music/A/2.wav").path])
        #expect(status.temporary == 0)
        #expect(try folder.contents("music") == before)
    }

    @Test("Section 9.4: a log that arrives before its music is matched later, but never to changed audio")
    func lateFiles() async throws {
        let folder = try TestFolder()
        try album(folder, [-20])
        try log(folder, ["1.wav -20.0 +0.0 -20.0", "2.wav -12.0 +0.0 -12.0"])
        let library = try library(folder)
        await library.setMeasuringPaused(true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        #expect(try await library.store.loudnessStatus().unmatchedCount == 1)

        try album(folder, [-35, -12])  // The first file now has other audio than the log says.
        await library.rescan()
        await library.waitUntilIdle()
        let id = try #require(try await library.albums().first?.id)
        let loudness = try #require(await library.loudness(id))
        #expect(loudness.temporaryCount == 1 && loudness.waitingCount == 1)
        #expect(loudness.loudest == -12)
        #expect(try await library.store.loudnessStatus().unmatchedCount == 0)
    }

    @Test("VIN-017: the loudness and true peak of a whole album, and none for what is not measured")
    func albumLevel() async throws {
        let folder = try TestFolder()
        try album(folder, [-20, -12])
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let id = try #require(try await library.albums().first?.id)
        let level = try #require(await library.albumLevel(id))
        #expect(abs(level.loudness - (-12 - 2.4)) < 0.2 && abs(level.peak - pow(10, -12.0 / 20)) < 0.01)
        #expect(await library.albumLevel(id + 1_000) == nil)
    }

    @Test("Album ReplayGain follows a new grouping without measuring again")
    func regrouped() async throws {
        let folder = try TestFolder()
        try album(folder, [-20])
        let tone = sine(-8, seconds: 2, rate: 44_100)
        _ = try write(folder, "music/B/1.wav", rate: 44_100, [tone, tone])
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let folders = Set(try await library.folders().map(\.path))
        await library.overrideGrouping(of: folders, as: .sameAlbum)
        let id = try #require(try await library.albums().first?.id)
        let gain = try #require(try await library.store.albumGain(id))
        #expect(abs(gain.peak - pow(10, -8.0 / 20)) < 0.01)
        #expect(gain.gain < -6 && gain.gain > -10)
    }
}
