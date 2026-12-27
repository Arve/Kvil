import AVFoundation
import os

/// Plays on an audio output of this Mac.
///
/// `control` owns the state and the renderer. Every run decodes on a queue of its own, so a slow
/// network read never delays pausing, stopping or starting something else.
final class LocalSink: OutputSink, @unchecked Sendable {
    /// Makes a renderer for the settings and the rate of the first track.
    typealias MakeRenderer = (
        _ settings: SinkSettings, _ rate: Double?, _ onChange: @escaping @Sendable () -> Void
    ) throws -> any Renderer

    /// Decoded audio kept ready, in memory only (PERF-003).
    static let readAhead = 20.0
    /// Needed before sound starts, or starts again after running dry.
    static let prebuffer = 1.0

    let capabilities = SinkCapabilities(
        decodesLocally: true, appliesGain: true, switchesSampleRate: true)
    let events: AsyncStream<SinkEvent>

    private final class Run: @unchecked Sendable {  // Confined to `control`, except `pipeline`.
        let id: Int
        var items: [SinkItem]
        let pipeline: DecodePipeline  // Confined to `queue`.
        let queue = DispatchQueue(label: "io.github.arve.kvil.decode", qos: .userInitiated)
        var renderer: (any Renderer)?
        var scheduled: [DecodePipeline.Chunk] = []
        var isDecoding = false
        var isPlaying = false {
            didSet { if isPlaying != oldValue { onPlaying(isPlaying) } }
        }
        let onPlaying: (Bool) -> Void
        var end: DecodePipeline.End?
        var skippedAtEnd: [String] = []
        /// Where to continue if the output changes.
        var item = 0
        var frame: AVAudioFramePosition
        /// Added to `frame` until the first sound is ready.
        var seconds: Double
        var announced: Int?

        init(
            id: Int, items: [SinkItem], frame: AVAudioFramePosition = 0, seconds: Double = 0,
            onPlaying: @escaping (Bool) -> Void
        ) {
            self.id = id
            self.seconds = seconds
            self.onPlaying = onPlaying
            self.items = items
            self.frame = frame
            pipeline = DecodePipeline(items: items, startFrame: frame, startSeconds: seconds)
        }

        var buffered: Double {
            scheduled.reduce(0) { $0 + Double($1.buffer.frameLength) / $1.buffer.format.sampleRate }
        }
    }

    private let control = DispatchQueue(label: "io.github.arve.kvil.playback", qos: .userInitiated)
    private let continuation: AsyncStream<SinkEvent>.Continuation
    private let makeRenderer: MakeRenderer
    private var settings = SinkSettings(outputUID: "", gain: 1, switchesSampleRate: false)
    private var run: Run?
    private var isPaused = false
    private let time = OSAllocatedUnfairLock<SinkClock?>(initialState: nil)

    var clock: SinkClock? { time.withLock { $0 } }

    init(makeRenderer: @escaping MakeRenderer) {
        self.makeRenderer = makeRenderer
        (events, continuation) = AsyncStream.makeStream(of: SinkEvent.self)
    }

    convenience init(devices: SystemAudioDevices) {
        self.init { settings, rate, onChange in
            guard let device = devices.device(settings.outputUID) else { throw OutputUnavailable() }
            let rates = settings.switchesSampleRate ? devices.rates(device) : []
            if let rate, rates.contains(rate) { devices.setRate(device, rate) }
            return try EngineRenderer(
                device: device, switchableRates: rates, deviceRate: { devices.rate(device) },
                onChange: onChange)
        }
    }

    // MARK: - Commands

    func start(run id: Int, items: [SinkItem], settings: SinkSettings) {
        control.async { [self] in
            self.settings = settings
            isPaused = false
            begin(makeRun(id, items))
        }
    }

    func seek(run id: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings) {
        control.async { [self] in
            self.settings = settings
            begin(makeRun(id, items, seconds: seconds))
        }
    }

    func append(run id: Int, items: [SinkItem]) {
        control.async { [self] in
            guard let run, run.id == id else { return }
            run.items += items
            run.queue.async { run.pipeline.append(items) }
            if run.end == .finished { run.end = nil }
            fill(run)
        }
    }

    func change(_ settings: SinkSettings) {
        control.async { [self] in
            guard settings != self.settings else { return }
            self.settings = settings
            if run != nil { rebuild() }
        }
    }

    func setGain(_ gain: Float) {
        control.async { [self] in
            settings.gain = gain
            run?.renderer?.gain = gain
        }
    }

    func pause() {
        control.async { [self] in
            isPaused = true
            guard let run, run.isPlaying else { return }
            run.isPlaying = false
            run.renderer?.pause()
        }
    }

    func resume() {
        control.async { [self] in
            isPaused = false
            if let run { playIfReady(run) }
        }
    }

    func stop() { control.async { [self] in tearDown() } }

    // MARK: - Running

    private func makeRun(
        _ id: Int, _ items: [SinkItem], frame: AVAudioFramePosition = 0, seconds: Double = 0
    ) -> Run {
        Run(id: id, items: items, frame: frame, seconds: seconds) { [time] isPlaying in
            time.withLock { $0?.set(isRunning: isPlaying) }
        }
    }

    private func tearDown() {
        run?.isPlaying = false
        run?.renderer?.stop()
        run = nil
    }

    private func begin(_ next: Run, switchesRate: Bool = true) {
        tearDown()
        run = next
        next.queue.async { [self, next] in
            // Opening a file can be slow on a network share, so it happens here.
            let rate = next.pipeline.firstRate()
            control.async { [self] in
                guard run === next else { return }
                do {
                    let renderer = try makeRenderer(settings, switchesRate ? rate : nil) {
                        [weak self, weak next] in
                        guard let self, let next else { return }
                        control.async { self.outputChanged(next) }
                    }
                    renderer.gain = settings.gain
                    next.renderer = renderer
                    let format = renderer.format
                    let rates = switchesRate ? renderer.switchableRates : []
                    next.queue.async { next.pipeline.configure(output: format, switchableRates: rates) }
                    fill(next)
                } catch {
                    finish(next, .outputFailed)
                }
            }
        }
    }

    /// Continues at the same place on a new renderer.
    private func rebuild(switchesRate: Bool = true) {
        guard let run else { return }
        let next = makeRun(
            run.id, Array(run.items[run.item...]), frame: run.frame, seconds: run.seconds)
        next.announced = run.announced == run.item ? 0 : nil
        begin(next, switchesRate: switchesRate)
    }

    /// The device changed its rate or stopped the engine.
    private func outputChanged(_ changed: Run) {
        guard let run, run === changed, run.renderer?.isStale == true else { return }
        rebuild(switchesRate: false)  // Do not fight whoever changed it.
    }

    private func fill(_ run: Run) {
        guard run === self.run, run.renderer != nil, !run.isDecoding, run.end == nil,
            run.buffered < Self.readAhead
        else { return }
        run.isDecoding = true
        run.queue.async { [self] in
            let step = autoreleasepool { run.pipeline.next() }
            control.async { [self] in
                run.isDecoding = false
                guard run === self.run else { return }
                receive(step, run)
            }
        }
    }

    private func receive(_ step: DecodePipeline.Step, _ run: Run) {
        switch step {
        case .chunk(let chunk):
            run.scheduled.append(chunk)
            run.renderer?.schedule(chunk.buffer) { [weak self, weak run] in
                guard let self, let run else { return }
                control.async { self.played(run) }
            }
            if run.scheduled.count == 1 { announce(run) }
        case .end(let end, let skipped):
            run.end = end
            run.skippedAtEnd = skipped
            if run.scheduled.isEmpty {
                complete(run)
                return
            }
        }
        playIfReady(run)
        fill(run)
    }

    private func played(_ run: Run) {
        guard run === self.run, !run.scheduled.isEmpty else { return }
        run.scheduled.removeFirst()
        if !run.scheduled.isEmpty {
            announce(run)
        } else if run.end != nil {
            complete(run)
            return
        } else if run.isPlaying {
            run.isPlaying = false  // Ran dry. Wait for the prebuffer instead of stuttering.
            run.renderer?.pause()
        }
        fill(run)
    }

    private func playIfReady(_ run: Run) {
        guard !isPaused, !run.isPlaying, !run.scheduled.isEmpty, let renderer = run.renderer,
            run.end != nil || run.buffered >= Self.prebuffer
        else { return }
        do {
            try renderer.play()
            run.isPlaying = true
        } catch {
            finish(run, .outputFailed)
        }
    }

    /// Reports the chunk now playing, if it begins another track.
    private func announce(_ run: Run) {
        guard let chunk = run.scheduled.first else { return }
        for title in chunk.skipped { emit(run, .skipped(title: title)) }
        if chunk.sourceFrame != .max {
            (run.item, run.frame, run.seconds) = (chunk.item, chunk.sourceFrame, 0)
            let clock = SinkClock(
                run: run.id, position: run.items[chunk.item].position,
                seconds: Double(chunk.sourceFrame) / chunk.sourceRate,
                limit: Double(chunk.buffer.frameLength) / chunk.buffer.format.sampleRate,
                since: run.isPlaying ? .now : nil)
            time.withLock { $0 = clock }
        }
        guard run.announced != chunk.item else { return }
        run.announced = chunk.item
        emit(run, .started(run.items[chunk.item].position))
    }

    /// Everything scheduled has been heard.
    private func complete(_ run: Run) {
        for title in run.skippedAtEnd { emit(run, .skipped(title: title)) }
        switch run.end {
        case .otherRate(let item): begin(makeRun(run.id, Array(run.items[item...])))
        case .folderUnavailable(let name): finish(run, .folderUnavailable(name: name))
        case .networkUnavailable: finish(run, .networkUnavailable)
        case .finished, nil: finish(run, .finished)
        }
    }

    private func finish(_ run: Run, _ kind: SinkEvent.Kind) {
        tearDown()
        emit(run, kind)
    }

    private func emit(_ run: Run, _ kind: SinkEvent.Kind) {
        continuation.yield(SinkEvent(run: run.id, kind: kind))
    }
}
