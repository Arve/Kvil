import AVFoundation
import Testing

@testable import MusicaPlayback

struct NormalizationTests {
    @Test("Section 8.2, NORM-016: the formulas, and gain is never positive")
    func formulas() {
        let loud = Loudness(loudest: -8, peak: 1.2)
        let quiet = Loudness(loudest: -25, peak: -9)
        #expect(Normalization().gain(loud) == 0)
        #expect(Normalization(mode: .preventClipping).gain(loud) == -1.2)
        #expect(Normalization(mode: .preventClipping).gain(quiet) == 0)
        #expect(Normalization(mode: .integratedLoudness).gain(loud) == -8)
        #expect(Normalization(mode: .integratedLoudness, target: -14).gain(loud) == -6)
        #expect(Normalization(mode: .integratedLoudness).gain(quiet) == 0)
    }

    @Test("NORM-017: protection lowers the ceiling in every mode but Off")
    func protection() {
        let album = Loudness(loudest: -15, peak: 0.5)
        #expect(Normalization(mode: .off, protection: 6).gain(album) == 0)
        #expect(Normalization(mode: .preventClipping, protection: 6).gain(album) == -6.5)
        #expect(Normalization(mode: .integratedLoudness, protection: 3).gain(album) == -3.5)
        #expect(
            Normalization(mode: .integratedLoudness, protection: 12)
                .gain(Loudness(loudest: -10, peak: -20)) == -6)
    }

    @Test("Section 8.3, NORM-030: each album gets its gain to the sample, also where they join")
    func samples() throws {
        let folder = try AudioFolder()
        let urls = [try folder.tone("1.wav", 0..<10_001), try folder.tone("2.wav", 10_001..<30_000)]
        var list = items(urls)
        list[0].gain = 0.5
        list[1].gain = 0.25
        let pipeline = DecodePipeline(items: list)
        pipeline.configure(
            output: AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!,
            switchableRates: [])
        var heard: [Float] = []
        while case .chunk(let chunk) = pipeline.next() {
            heard += UnsafeBufferPointer(
                start: chunk.buffer.floatChannelData![1], count: Int(chunk.buffer.frameLength))
        }
        #expect(heard.count == 30_000)
        for i in [1, 5_000, 10_000, 10_001, 25_000] {
            let gain: Float = i < 10_001 ? 0.5 : 0.25
            #expect(abs(heard[i] - toneSample(i, 44_100) * gain) < 0.0001)
        }
    }
}

/// Records gains. `appliesGain` is false for outputs such as WiiM.
private final class GainSink: OutputSink, @unchecked Sendable {
    let capabilities: SinkCapabilities
    let (events, continuation) = AsyncStream.makeStream(of: SinkEvent.self)
    var gains: [Float] = []
    var seeks: [Double] = []
    var clock: SinkClock?

    init(appliesGain: Bool) {
        capabilities = SinkCapabilities(
            decodesLocally: true, appliesGain: appliesGain, switchesSampleRate: true)
    }
    func start(run: Int, items: [SinkItem], settings: SinkSettings) { gains = items.map(\.gain) }
    func seek(run: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings) {
        gains = items.map(\.gain)
        seeks.append(seconds)
    }
    func append(run: Int, items: [SinkItem]) { gains += items.map(\.gain) }
    func change(_ settings: SinkSettings) {}
    func setGain(_ gain: Float) {}
    func pause() {}
    func resume() {}
    func stop() {}
}

@MainActor
struct PlayerNormalizationTests {
    private func player(_ sink: GainSink, _ defaults: UserDefaults) -> Player {
        Player(sink: sink, devices: FakeDevices(), defaults: defaults)
    }

    private func album(_ id: Int64, peak: Double) -> PlayableAlbum {
        var result = MusicaPlaybackTests.album(id, count: 2)
        result.loudness = Loudness(loudest: -10, peak: peak)
        return result
    }

    @Test("NORM-010, NORM-030: albums in the queue keep their own gain, and the choice is kept")
    func queue() throws {
        let suite = "musica-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let sink = GainSink(appliesGain: true)
        let first = player(sink, defaults)
        first.play(album(1, peak: 6))
        #expect(sink.gains == [1, 1])

        // Changing the setting continues where the music is.
        first.setNormalization(Normalization(mode: .preventClipping))
        #expect(sink.seeks.count == 1)
        first.addToQueue(album(2, peak: 12))
        let expected: [Float] = [0.501, 0.501, 0.251, 0.251]
        #expect(sink.gains.count == 4)
        #expect(zip(sink.gains, expected).allSatisfy { abs($0 - $1) < 0.001 })
        first.setNormalization(Normalization(mode: .preventClipping, target: -14))
        #expect(sink.seeks.count == 1)  // Makes no difference to what is heard.
        #expect(player(sink, defaults).normalization == Normalization(mode: .preventClipping, target: -14))
    }

    @Test("Section 8.8, WIIM-020: an output that takes no gain gets none")
    func wiim() throws {
        let suite = "musica-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let sink = GainSink(appliesGain: false)
        let player = player(sink, defaults)
        player.setNormalization(Normalization(mode: .integratedLoudness))
        player.play(album(1, peak: 6))
        #expect(sink.gains == [1, 1])
        #expect(player.notice == nil)
    }
}
