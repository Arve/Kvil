import AVFoundation
import os

@testable import MusicaPlayback

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Fixtures/Audio")

/// A temporary folder with synthetic audio, deleted afterwards.
final class AudioFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(path: "musica-\(UUID())")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    /// Writes frames `range` of an endless 440 Hz tone, so that consecutive files join exactly.
    @discardableResult
    func tone(
        _ name: String, _ range: Range<Int>, rate: Double = 44_100, channels: UInt32 = 2
    ) throws -> URL {
        let file = url.appending(path: name)
        let tag = channels == 6 ? kAudioChannelLayoutTag_MPEG_5_1_A : kAudioChannelLayoutTag_Stereo
        let format =
            channels == 1
            ? AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            : AVAudioFormat(
                standardFormatWithSampleRate: rate, channelLayout: AVAudioChannelLayout(layoutTag: tag)!)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(range.count))!
        buffer.frameLength = UInt32(range.count)
        for (i, frame) in range.enumerated() {
            for channel in 0..<Int(channels) {
                buffer.floatChannelData![channel][i] = toneSample(frame, rate)
            }
        }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        try AVAudioFile(forWriting: file, settings: settings).write(from: buffer)
        return file
    }
}

func toneSample(_ frame: Int, _ rate: Double) -> Float {
    Float(sin(2 * .pi * 440 * Double(frame) / rate) * 0.5)
}

/// The largest jump in slope. A click or gap makes it many times larger than the tone itself.
func roughness(_ samples: some RandomAccessCollection<Float>) -> Float {
    let s = Array(samples)
    return (1..<(s.count - 1)).map { abs(s[$0 + 1] - 2 * s[$0] + s[$0 - 1]) }.max() ?? 0
}

func album(
    _ id: Int64 = 1, _ urls: [URL], title: String = "Rites", isSingle: Bool = false
) -> PlayableAlbum {
    PlayableAlbum(
        id: id, title: title, isSingle: isSingle,
        tracks: urls.enumerated().map {
            PlayableTrack(id: id * 100 + Int64($0.offset), url: $0.element, title: "T\($0.offset)")
        })
}

func album(_ id: Int64, count: Int, isSingle: Bool = false) -> PlayableAlbum {
    album(id, (0..<count).map { URL(fileURLWithPath: "/none/\($0).wav") }, isSingle: isSingle)
}

func items(_ urls: [URL]) -> [SinkItem] {
    var queue = PlaybackQueue()
    queue.play(album(1, urls), at: 0)
    return queue.remaining
}

/// Waits up to five seconds for a condition.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Collects what would have been heard. No hardware (TEST-001).
final class FakeOutput: @unchecked Sendable {
    struct State {
        var heard: [Float] = []
        var pending: [@Sendable () -> Void] = []
        var isPlaying = false
        var gain: Float = 1
        var rates: [Double] = []
        var outputs: [String] = []
        var isStale = false
        var onChange: (@Sendable () -> Void)?
    }
    let state = OSAllocatedUnfairLock(uncheckedState: State())
    let deviceRate: OSAllocatedUnfairLock<Double>
    let supported: Set<Double>

    init(rate: Double = 44_100, supported: Set<Double> = []) {
        deviceRate = OSAllocatedUnfairLock(initialState: rate)
        self.supported = supported
    }

    var now: State { state.withLockUnchecked { $0 } }

    func sink() -> LocalSink {
        LocalSink { [self] settings, rate, onChange in
            guard settings.outputUID != "missing" else { throw OutputUnavailable() }
            let rates = settings.switchesSampleRate ? supported : []
            if let rate, rates.contains(rate) { deviceRate.withLock { $0 = rate } }
            let current = deviceRate.withLock { $0 }
            state.withLockUnchecked {
                $0.rates.append(current)
                $0.outputs.append(settings.outputUID)
                $0.isStale = false
                $0.onChange = onChange
            }
            return FakeRenderer(self, current, rates)
        }
    }

    /// Finishes playing the oldest buffer, if sound is on.
    @discardableResult
    func playOne() -> Bool {
        let played = state.withLockUnchecked { state -> (@Sendable () -> Void)? in
            state.isPlaying && !state.pending.isEmpty ? state.pending.removeFirst() : nil
        }
        played?()
        return played != nil
    }

    /// Plays continuously until cancelled.
    func run() -> Task<Void, Never> {
        Task.detached { [self] in
            while !Task.isCancelled {
                if !playOne() { try? await Task.sleep(for: .milliseconds(1)) }
            }
        }
    }
}

final class FakeRenderer: Renderer {
    let format: AVAudioFormat
    let switchableRates: Set<Double>
    private let output: FakeOutput

    init(_ output: FakeOutput, _ rate: Double, _ rates: Set<Double>) {
        self.output = output
        switchableRates = rates
        format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    }

    var gain: Float {
        get { output.now.gain }
        set { output.state.withLockUnchecked { $0.gain = newValue } }
    }
    var isStale: Bool { output.now.isStale }

    func schedule(_ buffer: AVAudioPCMBuffer, onPlayed: @escaping @Sendable () -> Void) {
        let samples = Array(
            UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        output.state.withLockUnchecked { state in
            state.pending.append { [output] in
                output.state.withLockUnchecked { $0.heard += samples }
                onPlayed()
            }
        }
    }
    func play() throws { output.state.withLockUnchecked { $0.isPlaying = true } }
    func pause() { output.state.withLockUnchecked { $0.isPlaying = false } }
    func stop() {
        output.state.withLockUnchecked {
            $0.isPlaying = false
            $0.pending = []
        }
    }
}

final class FakeDevices: AudioDeviceSource, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(
        initialState: (
            outputs: [AudioOutput(id: "a", name: "Speakers"), AudioOutput(id: "b", name: "DAC")],
            standard: "a" as String?
        ))
    private let stream = AsyncStream.makeStream(of: Void.self)

    func outputs() -> [AudioOutput] { state.withLock { $0.outputs } }
    func defaultOutputID() -> String? { state.withLock { $0.standard } }
    func changes() -> AsyncStream<Void> { stream.stream }

    func set(_ ids: [String], standard: String) {
        state.withLock {
            $0.outputs = ids.map { id in AudioOutput(id: id, name: "Device \(id)") }
            $0.standard = standard
        }
        stream.continuation.yield()
    }
}

/// Records commands, for testing the player on its own.
final class FakeSink: OutputSink, @unchecked Sendable {
    enum Command: Equatable {
        case start(run: Int, titles: [String], SinkSettings)
        case seek(run: Int, titles: [String], to: Double)
        case append([String])
        case change(SinkSettings)
        case gain(Float)
        case pause, resume, stop
    }
    let capabilities = SinkCapabilities(
        decodesLocally: true, appliesGain: true, switchesSampleRate: true)
    let (events, continuation) = AsyncStream.makeStream(of: SinkEvent.self)
    private let log = OSAllocatedUnfairLock<[Command]>(initialState: [])
    var commands: [Command] { log.withLock { $0 } }
    private func add(_ command: Command) { log.withLock { $0.append(command) } }

    func start(run: Int, items: [SinkItem], settings: SinkSettings) {
        add(.start(run: run, titles: items.map(\.track.title), settings))
    }
    func seek(run: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings) {
        add(.seek(run: run, titles: items.map(\.track.title), to: seconds))
    }
    private let time = OSAllocatedUnfairLock<SinkClock?>(initialState: nil)
    var clock: SinkClock? {
        get { time.withLock { $0 } }
        set { time.withLock { $0 = newValue } }
    }
    func append(run: Int, items: [SinkItem]) { add(.append(items.map(\.track.title))) }
    func change(_ settings: SinkSettings) { add(.change(settings)) }
    func setGain(_ gain: Float) { add(.gain(gain)) }
    func pause() { add(.pause) }
    func resume() { add(.resume) }
    func stop() { add(.stop) }
}
