import AVFoundation
import Testing

@testable import MusicaPlayback
@testable import MusicaUI

/// The levels heard one after another, ignoring short transitions.
private func levels(_ samples: [Float]) -> [Float] {
    var result: [Float] = []
    for start in stride(from: 0, to: samples.count - 1_000, by: 1_000) {
        let block = samples[start..<(start + 1_000)]
        guard let low = block.min(), let high = block.max(), high - low < 0.002 else { continue }
        let level = (high * 100).rounded() / 100
        if result.last != level { result.append(level) }
    }
    return result
}

@MainActor
struct ListeningTests {
    enum Format: String, CaseIterable, Sendable {
        case flac, alac, wav, aiff, aac, mp3
        var settings: [String: Any] {
            switch self {
            case .flac: [AVFormatIDKey: kAudioFormatFLAC, AVLinearPCMBitDepthKey: 16]
            case .alac: [AVFormatIDKey: kAudioFormatAppleLossless, AVEncoderBitDepthHintKey: 16]
            case .wav: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16]
            case .aiff:
                [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: true,
                ]
            case .aac: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 256_000]
            case .mp3: [:]
            }
        }
        var suffix: String { self == .alac || self == .aac ? "m4a" : rawValue }
        var isLossless: Bool { self != .aac && self != .mp3 }
    }

    /// The largest difference from an unbroken tone. The first moments are left out, because the
    /// engine fades in.
    private func error(_ heard: [Float]) -> Float {
        heard.indices.dropFirst(4_096).map { abs(heard[$0] - toneSample($0, 44_100)) }.max() ?? 1
    }

    @Test("AUD-003, AUD-004: a scanned album is heard as one unbroken tone in every format",
        arguments: Format.allCases)
    func gapless(_ format: Format) async throws {
        let rig = try Rig()
        let ranges = [0..<50_011, 50_011..<100_003]
        for (i, range) in ranges.enumerated() {
            let name = "Tone/0\(i + 1) Part.\(format.suffix)"
            if format == .mp3 {
                let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                    .deletingLastPathComponent().appending(path: "Fixtures/Audio/join-\(i + 1).mp3")
                try FileManager.default.copyItem(at: fixture, to: rig.file(name))
            } else {
                try rig.tone(name, format.settings, range)
            }
        }
        await rig.scan(2)
        rig.player.play(try await rig.playable("Tone"))
        await rig.waitForEnd()
        #expect(rig.output.left.count == 100_003)
        // Lossy formats differ a little everywhere. A 1 ms gap would give at least 0.2.
        #expect(error(rig.output.left) < (format.isLossless ? 0.0005 : 0.05))
    }

    @Test("The gapless check itself notices a gap of 5 ms")
    func gapIsNoticed() async throws {
        let rig = try Rig()
        try rig.tone("Tone/01 Part.wav", Format.wav.settings, 0..<50_011)
        var second = (50_011..<100_003).map { toneSample($0, 44_100) }
        for i in 0..<220 { second[i] = 0 }
        try rig.samples("Tone/02 Part.wav", Format.wav.settings, [second, second])
        await rig.scan(2)
        rig.player.play(try await rig.playable("Tone"))
        await rig.waitForEnd()
        #expect(error(rig.output.left) > 0.2)
    }

    @Test("AUD-009: the device follows every rate in an album when switching is on")
    func sampleRates() async throws {
        let rates: [Double] = [44_100, 48_000, 88_200, 96_000, 192_000]
        let rig = try Rig(rates: Set(rates))
        for (i, rate) in rates.enumerated() {
            try rig.tone(
                "Rates/0\(i + 1) Rate.flac", Format.flac.settings, 0..<Int(rate / 2), rate: rate)
        }
        await rig.scan(5)
        rig.player.setSwitchesSampleRate(true)
        rig.player.play(try await rig.playable("Rates"))
        await rig.waitForEnd()
        #expect(rig.output.heard.map(\.rate) == rates)
        #expect(rig.output.heard.map(\.left.count) == rates.map { Int($0 / 2) })
    }

    @Test("Surround: every position is heard on its own side in stereo, except the bass channel")
    func surround() async throws {
        let rig = try Rig()
        let part = 10_000
        let data = (0..<6).map { channel in
            (0..<(6 * part)).map { $0 / part == channel ? Float(0.5) : 0 }
        }
        try rig.samples("Surround/01 All.wav", Format.wav.settings, data)
        try rig.level("Surround/02 Mono.aiff", 0.25, ["TIT2": "Mono"])
        await rig.scan(2)
        rig.player.play(try await rig.playable("Surround"))
        await rig.waitForEnd()
        let heard = try #require(rig.output.heard.first)
        let sides = (0..<6).map { position -> String in
            let i = position * part + part / 2
            return (abs(heard.left[i]) > 0.05 ? "L" : "") + (abs(heard.right[i]) > 0.05 ? "R" : "")
        }
        #expect(sides == ["L", "R", "LR", "", "L", "R"])
        let mono = 6 * part + 10_000
        #expect(abs(heard.left[mono] - 0.25) < 0.001 && abs(heard.right[mono] - 0.25) < 0.001)
    }

    @Test("QUE-001, PLAY-001, PLAY-004: the queue plays in order, and singles stay out of it")
    func queue() async throws {
        let rig = try Rig()
        for i in 1...3 {
            try rig.level("One/\(i).aiff", 0.1 * Float(i), tags("One", i))
            try rig.level("Two/\(i).aiff", 0.1 * Float(i) + 0.4, tags("Two", i))
        }
        try rig.level("Lone/1.aiff", 0.9, tags("Lone", 1))
        await rig.scan(7)
        rig.player.play(try await rig.playable("One"), at: 1)
        #expect(rig.player.addToQueue(try await rig.playable("Two")))
        #expect(!rig.player.addToQueue(try await rig.playable("Lone")))
        await rig.waitForEnd()
        #expect(levels(rig.output.left) == [0.2, 0.3, 0.5, 0.6, 0.7])

        rig.player.play(try await rig.playable("Lone"))
        await rig.waitForEnd()
        #expect(levels(rig.output.left).last == 0.9)
    }

    @Test("PLAY-005, LIB-013: copies are heard once, lossless first, or the one picked")
    func copies() async throws {
        let rig = try Rig()
        for i in 1...2 {
            try rig.level("Copies/\(i).aiff", 0.1 * Float(i), tags("Copies", i))
            try rig.level("Copies/\(i) copy.aiff", 0.1 * Float(i) + 0.4, tags("Copies", i))
        }
        await rig.scan(4)
        rig.player.play(try await rig.playable("Copies"))
        await rig.waitForEnd()
        #expect(levels(rig.output.left).count == 2)

        let before = rig.output.left.count
        for name in ["/2.aiff", "/2 copy.aiff"] {
            let album = try await rig.playable("Copies", picked: name)
            rig.player.play(album, at: 1)
            await rig.waitForEnd()
        }
        #expect(levels(Array(rig.output.left[before...])) == [0.2, 0.6])
    }

    @Test("AUD-015: a damaged track is skipped with a notice, and the next one plays")
    func damaged() async throws {
        let rig = try Rig()
        for i in 1...3 { try rig.level("Album/\(i).aiff", 0.1 * Float(i), tags("Album", i)) }
        await rig.scan(3)
        let album = try await rig.playable("Album")
        try Data("damaged after the scan".utf8).write(to: rig.file("Album/2.aiff"))
        rig.player.play(album)
        await rig.waitForEnd()
        #expect(levels(rig.output.left) == [0.1, 0.3])
        #expect(rig.player.notice == "“Track 2” could not be played and was skipped.")
    }

    @Test("AUD-014, AUD-008: nothing is heard on the speakers after headphones are unplugged")
    func unplugged() async throws {
        let rig = try Rig()
        for i in 1...2 { try rig.level("Album/\(i).aiff", 0.5, frames: 88_200, tags("Album", i)) }
        await rig.scan(2)
        rig.output.hold(at: 44_100)
        rig.player.selectOutput("headphones")
        rig.player.play(try await rig.playable("Album"))
        #expect(await eventually { rig.output.left.count >= 44_100 })
        rig.devices.unplug("headphones")
        await rig.waitForEnd()
        #expect(rig.player.notice == "Headphones was disconnected. Playback stopped.")
        #expect(rig.player.outputID == "speakers")
        let count = rig.output.left.count
        rig.output.hold(at: .max)
        try await Task.sleep(for: .milliseconds(500))
        #expect(rig.output.heard.map(\.output) == ["headphones"])
        #expect(rig.output.left.count == count)

        // Play continues on the speakers, but only when asked.
        rig.player.setVolume(0.5)
        rig.player.togglePlay()
        #expect(
            await eventually {
                rig.output.heard.contains { $0.output == "speakers" && $0.left.count > 20_000 }
            })
        let speakers = try #require(rig.output.heard.first { $0.output == "speakers" })
        #expect(abs(speakers.left[15_000] - 0.125) < 0.001)
    }

    @Test("PLAY-001: seeking lands on the exact place in compressed files too",
        arguments: [
            ("flac", kAudioFormatFLAC, Float(0.001)), ("m4a", kAudioFormatAppleLossless, 0.001),
            ("m4a", kAudioFormatMPEG4AAC, 0.02),
        ])
    func seekCompressed(type: String, format: AudioFormatID, tolerance: Float) async throws {
        let rig = try Rig()
        try rig.tone("Tone/1.\(type)", [AVFormatIDKey: format], 0..<132_300)
        rig.output.hold(at: 1)
        rig.player.play(
            PlayableAlbum(
                id: 1, title: "Tone",
                tracks: [
                    PlayableTrack(id: 1, url: try rig.file("Tone/1.\(type)"), title: "1", duration: 3)
                ]))
        #expect(await eventually { !rig.output.heard.isEmpty })
        let before = rig.output.left.count
        let starts = rig.output.starts
        rig.player.seek(to: 1.5)
        // Until the seek has begun, the audio from before it would still be heard.
        #expect(await eventually { rig.output.starts > starts })
        rig.output.hold(at: .max)
        await rig.waitForEnd()
        let heard = Array(rig.output.left[before...])
        #expect(abs(heard.count - 66_150) < 2_200)
        // The decoder of a lossy format needs a moment to settle after a jump.
        let errors = (4_096..<60_000).map { abs(heard[$0] - toneSample($0 + 66_150, 44_100)) }
        #expect(errors.max()! < tolerance)
    }
}
