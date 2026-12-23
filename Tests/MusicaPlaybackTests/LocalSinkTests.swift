import AVFoundation
import Testing
import os

@testable import MusicaPlayback

/// Collects a sink's events.
private final class Events: Sendable {
    private let log = OSAllocatedUnfairLock<[SinkEvent.Kind]>(initialState: [])
    var all: [SinkEvent.Kind] { log.withLock { $0 } }
    init(_ sink: LocalSink) {
        let (stream, log) = (sink.events, log)
        Task { for await event in stream { log.withLock { $0.append(event.kind) } } }
    }
}

private func settings(_ output: String = "a", switches: Bool = false) -> SinkSettings {
    SinkSettings(outputUID: output, gain: 1, switchesSampleRate: switches)
}

private func started(_ item: SinkItem) -> SinkEvent.Kind { .started(item.position) }

@MainActor
struct LocalSinkTests {
    @Test("AUD-003: an album is heard without gaps, and each track is reported")
    func album() async throws {
        let folder = try AudioFolder()
        let list = items([
            try folder.tone("a.wav", 0..<100_001), try folder.tone("b.wav", 100_001..<200_000),
        ])
        let output = FakeOutput()
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: list, settings: settings())
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        #expect(output.now.heard == (0..<200_000).map { toneSample($0, 44_100) })
        #expect(events.all == [started(list[0]), started(list[1]), .finished])
    }

    @Test("PERF-003: reading ahead is limited")
    func readAhead() async throws {
        let folder = try AudioFolder()
        let list = items([try folder.tone("a.wav", 0..<(44_100 * 60))])
        let output = FakeOutput()
        let sink = output.sink()
        sink.start(run: 1, items: list, settings: settings())
        #expect(await eventually { output.now.pending.count >= 80 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(output.now.pending.count == 80)  // 20 seconds
        sink.stop()
        #expect(await eventually { output.now.pending.isEmpty })
    }

    @Test("QUE-001, AUD-003: an album queued while playing follows without a gap")
    func append() async throws {
        let folder = try AudioFolder()
        let list = items([
            try folder.tone("a.wav", 0..<100_000), try folder.tone("b.wav", 100_000..<200_000),
        ])
        let output = FakeOutput()
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: [list[0]], settings: settings())
        // Everything is decoded by now, so this also tests adding after the end was reached.
        #expect(await eventually { output.now.pending.count == 10 })
        sink.append(run: 1, items: [list[1]])
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        #expect(output.now.heard == (0..<200_000).map { toneSample($0, 44_100) })
    }

    @Test("AUD-006: changing output or losing the engine continues at the same place")
    func change() async throws {
        let folder = try AudioFolder()
        let list = items([try folder.tone("a.wav", 0..<200_000)])
        let output = FakeOutput()
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: list, settings: settings())
        for _ in 0..<4 { #expect(await eventually { output.playOne() }) }
        #expect(await eventually { output.now.isPlaying })
        sink.change(settings("b"))
        #expect(await eventually { output.now.outputs == ["a", "b"] })
        for _ in 0..<2 { #expect(await eventually { output.playOne() }) }

        let onChange = output.state.withLockUnchecked { state in
            state.isStale = true
            return state.onChange
        }
        onChange?()
        #expect(await eventually { output.now.outputs == ["a", "b", "b"] })
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        // Nothing is lost. At most one chunk is heard twice per change.
        let extra = output.now.heard.count - 200_000
        #expect(extra >= 0 && extra <= 2 * 11_025)
        #expect(events.all == [started(list[0]), .finished])
    }

    @Test("AUD-009: with switching on, the device follows the rate of each track")
    func rates() async throws {
        let folder = try AudioFolder()
        let list = items([
            try folder.tone("a.wav", 0..<44_100),
            try folder.tone("b.wav", 0..<96_000, rate: 96_000),
        ])
        let output = FakeOutput(rate: 48_000, supported: [44_100, 48_000, 96_000])
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: list, settings: settings(switches: true))
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        #expect(output.now.rates == [44_100, 96_000])
        #expect(output.now.heard.count == 44_100 + 96_000)
        #expect(events.all == [started(list[0]), started(list[1]), .finished])
    }

    @Test("AUD-009: with switching off, the device rate is never touched")
    func noSwitching() async throws {
        let folder = try AudioFolder()
        let list = items([try folder.tone("a.wav", 0..<44_100)])
        let output = FakeOutput(rate: 48_000, supported: [44_100, 48_000])
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: list, settings: settings())
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        #expect(output.now.rates == [48_000])
    }

    @Test("Pausing holds the sound, and resuming loses nothing")
    func pause() async throws {
        let folder = try AudioFolder()
        let list = items([try folder.tone("a.wav", 0..<100_000)])
        let output = FakeOutput()
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: list, settings: settings())
        #expect(await eventually { output.playOne() })
        sink.pause()
        #expect(await eventually { !output.now.isPlaying })
        sink.resume()
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        #expect(output.now.heard.count == 100_000)
    }

    @Test("AUD-014, AUD-015: failures are reported after what was playing")
    func failures() async throws {
        let folder = try AudioFolder()
        let a = try folder.tone("a.wav", 0..<50_000)
        let list = items([a, folder.url.appending(path: "Gone/x.wav")])
        let output = FakeOutput()
        let sink = output.sink()
        let events = Events(sink)
        let playing = output.run()
        defer { playing.cancel() }
        sink.start(run: 1, items: list, settings: settings())
        #expect(await eventually { events.all.last == .folderUnavailable(name: "Gone") })
        #expect(output.now.heard.count == 50_000)
        sink.start(run: 2, items: list, settings: settings("missing"))
        #expect(await eventually { events.all.last == .outputFailed })
    }

    @Test("PLAY-001: seeking continues from the exact place, and joins the next track without a gap")
    func seek() async throws {
        let folder = try AudioFolder()
        let list = items([
            try folder.tone("a.wav", 0..<200_000), try folder.tone("b.wav", 200_000..<250_000),
        ])
        let output = FakeOutput()
        let sink = output.sink()
        let events = Events(sink)
        sink.start(run: 1, items: list, settings: settings())
        #expect(await eventually { output.playOne() })
        sink.seek(run: 2, items: list, to: 3, settings: settings())
        #expect(await eventually { sink.clock?.run == 2 })
        #expect(sink.clock?.position == list[0].position)
        #expect(abs((sink.clock?.seconds ?? 0) - 3) < 0.0001)
        let before = output.now.heard.count
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { events.all.last == .finished })
        #expect(
            Array(output.now.heard[before...]) == (132_300..<250_000).map { toneSample($0, 44_100) })
        #expect(sink.clock?.position == list[1].position)
    }

    @Test("Seeking while paused stays silent, and a changed output keeps the new place")
    func seekPaused() async throws {
        let folder = try AudioFolder()
        let list = items([try folder.tone("a.wav", 0..<200_000)])
        let output = FakeOutput()
        let sink = output.sink()
        sink.start(run: 1, items: list, settings: settings())
        #expect(await eventually { output.now.isPlaying })
        sink.pause()
        sink.seek(run: 2, items: list, to: 2, settings: settings())
        sink.change(settings("b"))
        #expect(await eventually { output.now.outputs.last == "b" && sink.clock?.run == 2 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(!output.now.isPlaying && output.now.heard.isEmpty)
        #expect(abs((sink.clock?.seconds(at: .now) ?? 0) - 2) < 0.0001)
        sink.resume()
        let playing = output.run()
        defer { playing.cancel() }
        #expect(await eventually { output.now.heard.count == 200_000 - 88_200 })
        #expect(output.now.heard.first == toneSample(88_200, 44_100))
    }

    @Test("AUD-003, AUD-008: Apple's audio engine joins buffers and applies the app volume")
    func engine() throws {
        let renderer = try EngineRenderer(offlineRate: 44_100)
        renderer.gain = 0.5
        let format = renderer.format
        for start in stride(from: 0, to: 44_100, by: 11_025) {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 11_025)!
            buffer.frameLength = 11_025
            for i in 0..<11_025 {
                for channel in 0..<2 {
                    buffer.floatChannelData![channel][i] = toneSample(start + i, 44_100)
                }
            }
            renderer.schedule(buffer) {}
        }
        try renderer.play()
        var heard: [Float] = []
        let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        while heard.count < 40_000 {
            #expect(try renderer.engine.renderOffline(4096, to: result) == .success)
            heard += UnsafeBufferPointer(
                start: result.floatChannelData![0], count: Int(result.frameLength))
        }
        let error = heard.indices.dropFirst(4096).map {
            abs(heard[$0] - toneSample($0, 44_100) * 0.5)
        }.max()!
        #expect(error < 0.0001)
        renderer.stop()
    }
}
