import Foundation
import Observation

/// Playback state and commands. Independent of the UI (AUD-005).
@MainActor
@Observable
public final class Player {
    public enum State: Equatable, Sendable { case stopped, playing, paused }

    public private(set) var state = State.stopped
    public private(set) var queue = PlaybackQueue()
    public private(set) var outputs: [AudioOutput] = []
    /// Nil follows the system default output.
    public private(set) var selectedOutputID: String?
    /// The output in use, chosen or default.
    public private(set) var outputID: String?
    /// The app's own volume for the output in use, 0 to 1 (AUD-008).
    public private(set) var volume = 1.0
    public private(set) var switchesSampleRate: Bool
    /// PLAY-007
    public private(set) var allowsSeeking: Bool
    public private(set) var normalization: Normalization
    /// Changes when the position jumps, for whoever shows it without asking all the time.
    public private(set) var positionJumps = 0
    /// Something the user should know, shown inside the app (AUD-014).
    public private(set) var notice: String?

    /// Called when a track has played to its end.
    @ObservationIgnored public var onTrackPlayed: ((PlayableTrack) -> Void)?

    private let sink: any OutputSink
    private let devices: any AudioDeviceSource
    private let defaults: UserDefaults
    private let settleTime: Duration
    private var run = 0
    /// Where the run began, shown until sound is ready.
    @ObservationIgnored private var startSeconds = 0.0
    private var outputName = "The output"
    /// The queue entry whose missing loudness the user has been told about.
    private var notedEntry: Int?
    /// The track the output reported last, until something interrupts it.
    @ObservationIgnored private var heard: PlaybackQueue.Position?

    private enum Key {
        static let volumes = "outputVolumes"
        static let output = "selectedOutput"
        static let switchesSampleRate = "switchesSampleRate"
        static let disablesSeeking = "disablesSeeking"
        static let normalization = "normalization"
        static let loudnessTarget = "loudnessTarget"
        static let peakProtection = "peakProtection"
    }

    public convenience init() {
        let devices = SystemAudioDevices()
        self.init(sink: LocalSink(devices: devices), devices: devices, defaults: .standard)
    }

    init(
        sink: any OutputSink, devices: any AudioDeviceSource, defaults: UserDefaults,
        settleTime: Duration = .milliseconds(500)
    ) {
        self.sink = sink
        self.devices = devices
        self.defaults = defaults
        self.settleTime = settleTime
        switchesSampleRate = defaults.bool(forKey: Key.switchesSampleRate)
        allowsSeeking = !defaults.bool(forKey: Key.disablesSeeking)
        normalization = Normalization(
            mode: defaults.string(forKey: Key.normalization).flatMap(Normalization.Mode.init) ?? .off,
            target: defaults.object(forKey: Key.loudnessTarget) as? Double ?? -16,
            protection: defaults.double(forKey: Key.peakProtection))
        outputs = devices.outputs()
        let saved = defaults.string(forKey: Key.output)
        selectedOutputID = outputs.contains { $0.id == saved } ? saved : nil
        use(selectedOutputID ?? devices.defaultOutputID())
        let events = sink.events
        Task { [weak self] in
            for await event in events { self?.handle(event) }
        }
        let changes = devices.changes()
        Task { [weak self] in
            for await _ in changes { await self?.devicesChanged() }
        }
    }

    // MARK: - Albums

    /// Plays an album at once, optionally from a later track (PLAY-002, PLAY-004).
    public func play(_ album: PlayableAlbum, at index: Int = 0) {
        guard album.tracks.indices.contains(index) else { return }
        queue.play(album, at: index)
        startCurrent()
    }

    /// Queues a whole album. Returns false for singles (QUE-001).
    @discardableResult
    public func addToQueue(_ album: PlayableAlbum) -> Bool {
        guard queue.add(album), let entry = queue.upcoming.last else { return false }
        if state != .stopped { sink.append(run: run, items: leveled(PlaybackQueue.items(entry))) }
        return true
    }

    // MARK: - Transport

    public var canPlay: Bool { queue.current != nil || !queue.upcoming.isEmpty }

    public func togglePlay() {
        switch state {
        case .playing:
            state = .paused
            sink.pause()
        case .paused:
            state = .playing
            sink.resume()
        case .stopped:
            if queue.current == nil { queue.next() }
            startCurrent()
        }
    }

    public func next() {
        guard queue.current != nil else { return }
        queue.next()
        startCurrent()
    }

    /// The previous track, or the start of the album from its first track.
    public func previous() {
        guard queue.current != nil else { return }
        queue.previous()
        startCurrent()
    }

    // MARK: - Position

    /// Seconds into the current track, as heard. Not observable: it changes all the time.
    public var position: Double {
        guard state != .stopped, let current = queue.current else { return 0 }
        guard let clock = sink.clock, clock.run == run else { return startSeconds }
        guard clock.position == .init(entry: current.id, track: queue.trackIndex) else { return 0 }
        let seconds = clock.seconds(at: .now)
        return queue.currentTrack?.duration.map { min($0, seconds) } ?? seconds
    }

    /// There is a position to show.
    public var hasPosition: Bool {
        state != .stopped && (queue.currentTrack?.duration ?? 0) > 0
    }

    public var canSeek: Bool { allowsSeeking && hasPosition }

    /// Moves within the current track (PLAY-001). Stays paused if paused.
    public func seek(to seconds: Double) {
        guard canSeek, seconds.isFinite, let duration = queue.currentTrack?.duration else { return }
        run += 1
        heard = nil
        startSeconds = min(duration, max(0, seconds))
        positionJumps += 1
        sink.seek(run: run, items: leveled(queue.remaining), to: startSeconds, settings: settings)
    }

    public func setAllowsSeeking(_ value: Bool) {
        allowsSeeking = value
        defaults.set(!value, forKey: Key.disablesSeeking)
    }

    // MARK: - Normalization

    /// Music that is playing continues from the same place at its new level.
    public func setNormalization(_ value: Normalization) {
        guard value != normalization else { return }
        let before = leveled(queue.remaining)
        normalization = value
        defaults.set(value.mode.rawValue, forKey: Key.normalization)
        defaults.set(value.target, forKey: Key.loudnessTarget)
        defaults.set(value.protection, forKey: Key.peakProtection)
        let items = leveled(queue.remaining)
        guard state != .stopped, items != before else { return }
        startSeconds = position
        run += 1
        heard = nil
        sink.seek(run: run, items: items, to: startSeconds, settings: settings)
    }

    /// One gain for all tracks of an album, and none where the output does not allow it (WIIM-020).
    private func leveled(_ items: [SinkItem]) -> [SinkItem] {
        guard normalization.mode != .off, sink.capabilities.appliesGain else { return items }
        return items.map { item in
            var item = item
            if let loudness = queue.album(item.position.entry)?.loudness {
                item.gain = Float(pow(10, normalization.gain(loudness) / 20))
            }
            return item
        }
    }

    private func noteMissingLoudness() {
        guard normalization.mode != .off, sink.capabilities.appliesGain, let current = queue.current,
            current.album.loudness == nil, notedEntry != current.id
        else { return }
        notedEntry = current.id
        notice = "The loudness of “\(current.album.title)” is not known yet, so it plays at its normal level."
    }

    // MARK: - Output

    public func selectOutput(_ id: String?) {
        selectedOutputID = id
        defaults.set(id, forKey: Key.output)
        use(id ?? devices.defaultOutputID())
        if state != .stopped { sink.change(settings) }
    }

    public func setVolume(_ value: Double) {
        volume = min(1, max(0, value))
        if let outputID {
            var volumes = defaults.dictionary(forKey: Key.volumes) ?? [:]
            volumes[outputID] = volume
            defaults.set(volumes, forKey: Key.volumes)
        }
        sink.setGain(settings.gain)
    }

    public func setSwitchesSampleRate(_ value: Bool) {
        switchesSampleRate = value
        defaults.set(value, forKey: Key.switchesSampleRate)
        if state != .stopped { sink.change(settings) }
    }

    public func dismissNotice() { notice = nil }

    // MARK: - Private

    private var settings: SinkSettings {
        // Squared, so the lower half of the slider is useful too.
        SinkSettings(
            outputUID: outputID ?? "", gain: Float(volume * volume),
            switchesSampleRate: switchesSampleRate)
    }

    private func trackPlayed() {
        heard = nil
        if let track = queue.currentTrack { onTrackPlayed?(track) }
    }

    private func startCurrent() {
        run += 1
        heard = nil
        startSeconds = 0
        positionJumps += 1
        notice = nil
        guard queue.current != nil else {
            state = .stopped
            sink.stop()
            return
        }
        state = .playing
        sink.start(run: run, items: leveled(queue.remaining), settings: settings)
        noteMissingLoudness()
    }

    private func use(_ id: String?) {
        outputID = id
        if let name = outputs.first(where: { $0.id == id })?.name { outputName = name }
        volume = id.flatMap { defaults.dictionary(forKey: Key.volumes)?[$0] as? Double } ?? 1
    }

    private func handle(_ event: SinkEvent) {
        guard event.run == run, state != .stopped else { return }
        switch event.kind {
        case .started(let position):
            if let heard, heard != position { trackPlayed() }
            queue.move(to: position)
            noteMissingLoudness()
            heard = position
            positionJumps += 1
        case .skipped(let title):
            // It broke off partway, so it does not count as played.
            if queue.currentTrack?.title == title { heard = nil }
            notice = "“\(title)” could not be played and was skipped."
        case .finished:
            if heard != nil { trackPlayed() }
            // An album may have been queued just as the last one ended.
            if let next = queue.upcoming.first {
                queue.move(to: .init(entry: next.id, track: 0))
                startCurrent()
            } else {
                queue.finish()
                state = .stopped
            }
        case .folderUnavailable(let name):
            stop("The folder “\(name)” is not available. Playback stopped.")
        case .outputFailed:
            outputs = devices.outputs()
            if outputs.contains(where: { $0.id == outputID }) {
                stop("\(outputName) could not be started. Playback stopped.")
            } else {
                outputLost()
            }
        }
    }

    private func stop(_ reason: String) {
        run += 1
        heard = nil
        state = .stopped
        sink.stop()
        notice = reason
    }

    /// AUD-014: stop, select the system default and do not resume.
    private func outputLost() {
        let name = outputName
        if state != .stopped {
            stop("\(name) was disconnected. Playback stopped.")
        } else if selectedOutputID != nil {
            notice = "\(name) was disconnected."
        }
        selectedOutputID = nil
        defaults.removeObject(forKey: Key.output)
        use(devices.defaultOutputID())
    }

    private func devicesChanged() async {
        if checkOutput() { return }
        // When headphones are unplugged, macOS can change the default output before it removes them.
        // Wait, so that music never jumps to the speakers.
        try? await Task.sleep(for: settleTime)
        if checkOutput() { return }
        guard selectedOutputID == nil, let new = devices.defaultOutputID(), new != outputID else {
            return
        }
        use(new)
        if state != .stopped { sink.change(settings) }
    }

    /// Returns true if the output in use has disappeared.
    private func checkOutput() -> Bool {
        outputs = devices.outputs()
        guard let outputID, !outputs.contains(where: { $0.id == outputID }) else { return false }
        outputLost()
        return true
    }
}
