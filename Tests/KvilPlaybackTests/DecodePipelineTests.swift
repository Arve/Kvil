import AVFoundation
import Testing

@testable import KvilPlayback

private func stereo(_ rate: Double) -> AVAudioFormat {
    AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
}

/// Decodes everything. Returns both channels, the order of items and the ending.
private func decode(
    _ urls: [URL], rate: Double = 44_100, switchable: Set<Double> = []
) -> (left: [Float], right: [Float], items: [Int], skipped: [String], end: DecodePipeline.End) {
    let pipeline = DecodePipeline(items: items(urls))
    pipeline.configure(output: stereo(rate), switchableRates: switchable)
    var result: ([Float], [Float], [Int], [String]) = ([], [], [], [])
    while true {
        switch pipeline.next() {
        case .chunk(let chunk):
            #expect(chunk.buffer.format == stereo(rate))
            let count = Int(chunk.buffer.frameLength)
            let data = chunk.buffer.floatChannelData!
            result.0 += UnsafeBufferPointer(start: data[0], count: count)
            result.1 += UnsafeBufferPointer(start: data[1], count: count)
            if result.2.last != chunk.item { result.2.append(chunk.item) }
            result.3 += chunk.skipped
        case .end(let end, let skipped):
            return (result.0, result.1, result.2, result.3 + skipped, end)
        }
    }
}

struct DecodePipelineTests {
    @Test("AUD-003: consecutive tracks join sample for sample")
    func exactJoin() throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<30_011)
        let b = try folder.tone("b.wav", 30_011..<60_000)
        let result = decode([a, b])
        #expect(result.left.count == 60_000)
        #expect(result.left == (0..<60_000).map { toneSample($0, 44_100) })
        #expect(result.items == [0, 1])
        #expect(result.end == .finished)
    }

    @Test("AUD-003, AUD-009: joins stay smooth when the output runs at another rate")
    func resampledJoin() throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<30_011)
        let b = try folder.tone("b.wav", 30_011..<60_000)
        let result = decode([a, b], rate: 48_000)
        let join = 30_011 * 480 / 441
        let expected = 60_000 * 480 / 441
        #expect(abs(result.left.count - expected) < 50)
        let tone = roughness(result.left[8_000..<12_000])
        #expect(roughness(result.left[(join - 1_000)..<(join + 1_000)]) < tone * 1.05)
    }

    @Test("AUD-002, AUD-004: every format decodes to its exact length, without encoder padding",
        arguments: [
            "tone.flac", "tone-alac.m4a", "tone.wav", "tone.aiff", "tone.mp3", "tone-aac.m4a",
        ])
    func formats(_ name: String) throws {
        let url = fixtures.appending(path: name)
        let before = try Data(contentsOf: url)
        #expect(decode([url, url]).left.count == 2 * 8_820)
        #expect(try Data(contentsOf: url) == before)  // PROD-006
    }

    @Test("AUD-002: mono plays on both sides, and surround is mixed down")
    func channels() throws {
        let folder = try AudioFolder()
        let mono = decode([try folder.tone("mono.wav", 0..<20_000, channels: 1)])
        #expect(mono.left.count == 20_000)
        #expect(mono.left == mono.right)
        #expect(abs((mono.left.max() ?? 0) - 0.5) < 0.01)
        let surround = decode([try folder.tone("surround.wav", 0..<20_000, channels: 6)])
        #expect(surround.left.count == 20_000)
        // Front, centre and rear add up to full level. Without the centre or rear it is below 0.4.
        #expect(abs(try #require(surround.left.max()) - 0.5) < 0.01)
        #expect(abs(try #require(surround.right.max()) - 0.5) < 0.01)
    }

    @Test("AUD-003: tracks with different rates play in turn, in full")
    func mixedRates() throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<44_100)
        let b = try folder.tone("b.wav", 0..<96_000, rate: 96_000)
        let result = decode([a, b])
        #expect(abs(result.left.count - 88_200) < 50)
        #expect(result.items == [0, 1])
    }

    @Test("AUD-009: with switching on, the stream ends before a track at another rate")
    func switching() throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<44_100)
        let b = try folder.tone("b.wav", 0..<96_000, rate: 96_000)
        let result = decode([a, b], switchable: [44_100, 96_000])
        #expect(result.left.count == 44_100)
        #expect(result.end == .otherRate(item: 1))
        #expect(decode([a, b], switchable: [44_100]).end == .finished)
    }

    @Test("AUD-015: an unreadable track is skipped, and an unavailable folder ends the stream")
    func unreadable() throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<10_000)
        let bad = folder.url.appending(path: "bad.flac")
        try Data("not audio".utf8).write(to: bad)
        let c = try folder.tone("c.wav", 10_000..<20_000)
        let result = decode([a, bad, c])
        #expect(result.left.count == 20_000)
        #expect(result.items == [0, 2])
        #expect(result.skipped == ["T1"])

        let gone = decode([a, folder.url.appending(path: "Gone/x.wav"), c])
        #expect(gone.left.count == 10_000)
        #expect(gone.end == .folderUnavailable(name: "Gone"))
        #expect(decode([bad]).skipped == ["T0"])
    }

    @Test("AUD-015: only a fault of the file itself skips a track")
    func faults() throws {
        let folder = try AudioFolder()
        let bad = folder.url.appending(path: "bad.flac")
        try Data("not audio".utf8).write(to: bad)
        let absent = folder.url.appending(path: "absent.flac")
        let gone = folder.url.appending(path: "Gone/x.flac")
        func fault(_ url: URL, isShare: Bool, hasNetwork: Bool) -> TrackFault {
            TrackFault(url, isShare: { _ in isShare }, hasNetwork: { hasNetwork })
        }
        for url in [bad, absent] {
            #expect(fault(url, isShare: true, hasNetwork: true) == .file)
            #expect(fault(url, isShare: true, hasNetwork: false) == .network)
            #expect(fault(url, isShare: false, hasNetwork: false) == .file)
        }
        #expect(fault(gone, isShare: true, hasNetwork: true) == .folder(name: "Gone"))
        #expect(fault(gone, isShare: false, hasNetwork: false) == .folder(name: "Gone"))
        #expect(!TrackFault.isOnShare(folder.url))
    }

    @Test("Decoding can continue in the middle of a track")
    func startFrame() throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<20_000)
        let pipeline = DecodePipeline(items: items([a]), startFrame: 5_000)
        pipeline.configure(output: stereo(44_100), switchableRates: [])
        guard case .chunk(let chunk) = pipeline.next() else {
            Issue.record("Expected audio")
            return
        }
        #expect(chunk.sourceFrame == 5_000)
        #expect(chunk.buffer.floatChannelData![0][0] == toneSample(5_000, 44_100))
    }

    @Test("AUD-009, AUD-015: the first rate is that of the first track that can be read")
    func firstRate() throws {
        let folder = try AudioFolder()
        let bad = folder.url.appending(path: "bad.flac")
        try Data("not audio".utf8).write(to: bad)
        let good = try folder.tone("a.wav", 0..<10_000)
        #expect(DecodePipeline(items: items([bad, good])).firstRate() == 44_100)
        #expect(DecodePipeline(items: items([bad])).firstRate() == nil)
        // A folder that is gone is not skipped over.
        let gone = folder.url.appending(path: "Gone/x.wav")
        #expect(DecodePipeline(items: items([gone, good])).firstRate() == nil)
    }
}
