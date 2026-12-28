import AVFoundation
import os

@testable import KvilPlayback

/// Plays through Apple's real audio engine, but into memory instead of a device (TEST-001).
final class MemoryOutput: @unchecked Sendable {
    struct Segment {
        var output: String
        var rate: Double
        var left: [Float] = []
        var right: [Float] = []
    }
    private let segments = OSAllocatedUnfairLock<[Segment]>(uncheckedState: [])
    private let rates: Set<Double>
    /// Stops the clock once this many frames were heard, because memory plays faster than time.
    private let limit = OSAllocatedUnfairLock(initialState: Int.max)
    func hold(at frames: Int) { limit.withLock { $0 = frames } }

    /// `rates` are what the pretend device can switch between.
    init(rates: Set<Double> = []) { self.rates = rates }

    /// One per start, or per change of output or rate.
    var heard: [Segment] { segments.withLockUnchecked { $0 }.filter { !$0.left.isEmpty } }
    var left: [Float] { heard.flatMap(\.left) }
    /// How often playing was started, also when nothing was heard yet.
    var starts: Int { segments.withLockUnchecked { $0.count } }

    func sink() -> LocalSink {
        LocalSink { [self] settings, rate, _ in
            let switchable = settings.switchesSampleRate ? rates : []
            let chosen = rate.flatMap { switchable.contains($0) ? $0 : nil } ?? 44_100
            let index = segments.withLockUnchecked {
                $0.append(Segment(output: settings.outputUID, rate: chosen))
                return $0.count - 1
            }
            let mayPlay = { [segments, limit] in
                segments.withLockUnchecked { $0.reduce(0) { $0 + $1.left.count } }
                    < limit.withLock { $0 }
            }
            return try MemoryRenderer(
                rate: chosen, switchable: switchable, mayPlay: mayPlay
            ) { [segments] left, right in
                segments.withLockUnchecked {
                    $0[index].left += left
                    $0[index].right += right
                }
            }
        }
    }
}

/// Pulls audio out of an `EngineRenderer`, as a device would, but as fast as it is decoded.
private final class MemoryRenderer: Renderer, @unchecked Sendable {
    private let inner: EngineRenderer
    private let mayPlay: () -> Bool
    private let record: ([Float], [Float]) -> Void
    private let lock = NSLock()
    /// What has not been pulled yet, and when it was scheduled.
    private var waiting: [(frames: Int, since: ContinuousClock.Instant)] = []
    private var lastScheduled = ContinuousClock.now
    private var isPlaying = false
    private var isStopped = false

    let switchableRates: Set<Double>
    var format: AVAudioFormat { inner.format }
    var isStale: Bool { false }

    init(
        rate: Double, switchable: Set<Double>, mayPlay: @escaping () -> Bool,
        record: @escaping ([Float], [Float]) -> Void
    ) throws {
        inner = try EngineRenderer(offlineRate: rate)
        switchableRates = switchable
        self.mayPlay = mayPlay
        self.record = record
        Thread.detachNewThread { [self] in while pull() {} }
    }

    var gain: Float {
        get { lock.withLock { inner.gain } }
        set { lock.withLock { inner.gain = newValue } }
    }
    func schedule(_ buffer: AVAudioPCMBuffer, onPlayed: @escaping @Sendable () -> Void) {
        lock.withLock {
            inner.schedule(buffer, onPlayed: onPlayed)
            lastScheduled = .now
            waiting.append((Int(buffer.frameLength), lastScheduled))
        }
    }
    func play() throws {
        try lock.withLock {
            try inner.play()
            isPlaying = true
        }
    }
    func pause() {
        lock.withLock {
            isPlaying = false
            inner.pause()
        }
    }
    func stop() {
        lock.withLock {
            (isPlaying, isStopped) = (false, true)
            inner.stop()
        }
    }

    private func pulled(_ count: Int) {
        var left = count
        while left > 0, let first = waiting.first {
            let part = min(left, first.frames)
            left -= part
            if part == first.frames { waiting.removeFirst() } else { waiting[0].frames -= part }
        }
    }

    private func pull() -> Bool {
        let wait = lock.withLock { () -> Bool in
            guard isPlaying, mayPlay() else { return true }
            // Do not overtake the decoder, or the engine's silence would be taken for music. The engine
            // also needs a moment to take in what was scheduled. Kvil itself is up to 20 seconds ahead.
            let ready = waiting.prefix { $0.since.duration(to: .now) > .milliseconds(200) }
            guard ready.reduce(0, { $0 + $1.frames }) > 4096 || lastScheduled.duration(to: .now) > .seconds(1)
            else { return true }
            // Without audio waiting, render silence so the engine reports the last buffer as played.
            let outstanding = waiting.reduce(0) { $0 + $1.frames }
            let frames = outstanding == 0 ? 512 : min(4096, outstanding)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
            guard (try? inner.engine.renderOffline(UInt32(frames), to: buffer)) == .success else {
                return true
            }
            guard outstanding > 0 else { return true }
            let count = Int(buffer.frameLength)
            pulled(count)
            let data = buffer.floatChannelData!
            record(
                Array(UnsafeBufferPointer(start: data[0], count: count)),
                Array(UnsafeBufferPointer(start: data[1], count: count)))
            return false
        }
        if wait { usleep(1_000) }
        return lock.withLock { !isStopped }
    }
}

/// Pretend outputs that can appear and disappear.
final class PretendDevices: AudioDeviceSource, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(
        initialState: (ids: ["speakers", "headphones"], standard: "speakers"))
    private let stream = AsyncStream.makeStream(of: Void.self)

    func outputs() -> [AudioOutput] {
        state.withLock { $0.ids.map { AudioOutput(id: $0, name: $0.capitalized) } }
    }
    func defaultOutputID() -> String? { state.withLock { $0.standard } }
    func changes() -> AsyncStream<Void> { stream.stream }
    func unplug(_ id: String) {
        state.withLock { $0.ids.removeAll { $0 == id } }
        stream.continuation.yield()
    }
}
