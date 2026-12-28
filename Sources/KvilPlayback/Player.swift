import Foundation
import KvilNetwork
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
    /// False until a WiiM has told its volume (WIIM-015).
    public private(set) var isVolumeKnown = true
    /// The most this output may be set to, 0 to 1 (WIIM-013). Always 1 for outputs of this Mac.
    public private(set) var maximumVolume = 1.0
    /// The WiiM devices among the outputs.
    public private(set) var networkOutputs: [AudioOutput] = []
    /// macOS does not let Kvil look for devices on the network.
    public private(set) var isNetworkBlocked = false
    /// Whether Kvil looks for devices on the network this Mac is on (WIIM-030).
    public private(set) var deviceSearch = DeviceSearch.automatic
    /// What a WiiM plays that did not come from Kvil (WIIM-016).
    public private(set) var otherPlayback: OtherPlayback?
    public private(set) var switchesSampleRate: Bool
    /// PLAY-007
    public private(set) var allowsSeeking: Bool
    public private(set) var normalization: Normalization
    /// Playback waits at the end of each side of a record until `turnOver` (VIN-010).
    public private(set) var pausesBetweenSides: Bool
    /// The side has ended, and the next one waits for the user. The last track stays current.
    public private(set) var isWaitingToTurn = false
    /// The last track of each side of an album, except the last side.
    @ObservationIgnored public var sideEnds: ((PlayableAlbum) -> Set<Int>)?
    /// Changes when the position jumps, for whoever shows it without asking all the time.
    public private(set) var positionJumps = 0
    /// Something the user should know, shown inside the app (AUD-014).
    public private(set) var notice: String?

    /// Called when a track has played to its end.
    @ObservationIgnored public var onTrackPlayed: ((PlayableTrack) -> Void)?
    /// Called when a listen begins, changes and ends (REC-015).
    @ObservationIgnored public var onListen: ((Listen) -> Void)?
    /// Nil when nothing plays or is paused.
    @ObservationIgnored private var listen: Listen? {
        didSet { if let listen, listen != oldValue { onListen?(listen) } }
    }
    /// The queue entry of the listen.
    @ObservationIgnored private var listenEntry: Int?

    private let localSink: any OutputSink
    private let network: (any NetworkOutput)?
    private var sink: any OutputSink {
        if isOnNetwork, let network { network } else { localSink }
    }
    /// A WiiM chosen before the last quit, until it is found or the user does something else.
    private var awaitedOutput: String?
    private let devices: any AudioDeviceSource
    private let defaults: UserDefaults
    private let settleTime: Duration
    /// Whatever starts or stops the music also ends the wait for the other side.
    private var run = 0 {
        didSet { if isWaitingToTurn { isWaitingToTurn = false } }
    }
    /// Where the run began, shown until sound is ready.
    @ObservationIgnored private var startSeconds = 0.0
    public private(set) var outputName = String(localized: "The output")
    /// The queue entry whose missing loudness the user has been told about.
    private var notedEntry: Int?
    /// The track the output reported last, until something interrupts it.
    @ObservationIgnored private var heard: PlaybackQueue.Position?

    private enum Key {
        static let volumes = "outputVolumes"
        static let maximumVolumes = "maximumVolumes"
        static let output = "selectedOutput"
        static let switchesSampleRate = "switchesSampleRate"
        static let disablesSeeking = "disablesSeeking"
        static let normalization = "normalization"
        static let pausesBetweenSides = "pausesBetweenSides"
        static let loudnessTarget = "loudnessTarget"
        static let peakProtection = "peakProtection"
    }

    public convenience init() {
        let devices = SystemAudioDevices()
        self.init(sink: LocalSink(devices: devices), devices: devices, defaults: .standard,
            network: WiiMSink(directory: WiiMFinder()))
    }

    init(
        sink: any OutputSink, devices: any AudioDeviceSource, defaults: UserDefaults,
        settleTime: Duration = .milliseconds(500), network: (any NetworkOutput)? = nil
    ) {
        localSink = sink
        self.network = network
        self.devices = devices
        self.defaults = defaults
        self.settleTime = settleTime
        switchesSampleRate = defaults.bool(forKey: Key.switchesSampleRate)
        allowsSeeking = !defaults.bool(forKey: Key.disablesSeeking)
        pausesBetweenSides = defaults.bool(forKey: Key.pausesBetweenSides)
        normalization = Normalization(
            mode: defaults.string(forKey: Key.normalization).flatMap(Normalization.Mode.init) ?? .off,
            target: defaults.object(forKey: Key.loudnessTarget) as? Double ?? -16,
            protection: defaults.double(forKey: Key.peakProtection))
        listOutputs()
        let saved = defaults.string(forKey: Key.output)
        selectedOutputID = outputs.contains { $0.id == saved } ? saved : nil
        if selectedOutputID == nil, let saved, saved.hasPrefix(WiiMFinder.prefix) {
            awaitedOutput = saved
        }
        use(selectedOutputID ?? devices.defaultOutputID())
        for events in [sink.events, network?.events].compactMap({ $0 }) {
            Task { [weak self] in
                for await event in events { self?.handle(event) }
            }
        }
        if let network {
            let (reports, changes) = (network.reports, network.changes())
            Task { [weak self] in
                for await report in reports { self?.handle(report) }
            }
            Task { [weak self] in
                for await _ in changes { self?.networkChanged() }
            }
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
        let isSame = queue.current?.album.id == album.id
        queue.play(album, at: index)
        if isSame, listen != nil { listenEntry = queue.current?.id }
        followListen(.chosen, after: .left)
        startCurrent()
    }

    /// Queues a whole album. Returns false for singles (QUE-001).
    @discardableResult
    public func addToQueue(_ album: PlayableAlbum) -> Bool {
        let before = wanted
        guard queue.add(album) else { return false }
        if state != .stopped { sendMore(than: before) }
        return true
    }

    /// Puts back what was there when Kvil was last open, without starting it (QUE-003). Does
    /// nothing if the user has been faster.
    public func restore(current: PlayableAlbum?, at index: Int, upcoming: [PlayableAlbum]) {
        guard state == .stopped, queue.entries.isEmpty else { return }
        queue.restore(current: current, at: index, upcoming: upcoming)
    }

    /// Takes out albums that are gone from the library, and returns them (QUE-003). The playing
    /// album is not cut off: it stays until playback stops.
    public func remove(_ entries: Set<Int>) -> [PlayableAlbum] {
        let removed = queue.entries.filter {
            entries.contains($0.id) && (state == .stopped || $0.id != queue.current?.id)
        }
        guard !removed.isEmpty else { return [] }
        let before = wanted
        if removed.contains(where: { $0.id == queue.current?.id }) { startSeconds = 0 }
        queue.remove(Set(removed.map(\.id)))
        if state != .stopped, !isWaitingToTurn { restart(insteadOf: before) }
        return removed.map(\.album)
    }

    // MARK: - Transport

    public var canPlay: Bool { queue.current != nil || !queue.upcoming.isEmpty }

    public func togglePlay() {
        switch state {
        case .playing:
            state = .paused
            sink.pause()
        case .paused:
            if isWaitingToTurn { return turnOver() }
            state = .playing
            sink.resume()
        case .stopped:
            let isQueued = queue.current == nil
            if isQueued { queue.next() }
            followListen(isQueued ? .queue : .continued, after: .left)
            startCurrent(at: startSeconds)
        }
    }

    public func next() {
        guard queue.current != nil else { return }
        queue.next()
        followListen(.queue, after: .left)
        startCurrent()
    }

    /// The previous track, or the start of the album from its first track.
    public func previous() {
        guard queue.current != nil else { return }
        queue.previous()
        followListen(.queue, after: .left)
        startCurrent()
    }

    // MARK: - Sides

    /// Plays the next side after a wait.
    public func turnOver() {
        guard isWaitingToTurn else { return }
        next()
    }

    public func setPausesBetweenSides(_ value: Bool) {
        guard value != pausesBetweenSides else { return }
        let before = wanted
        pausesBetweenSides = value
        defaults.set(value, forKey: Key.pausesBetweenSides)
        guard state != .stopped, !isWaitingToTurn else { return }
        if value { restart(insteadOf: before) } else { sendMore(than: before) }
    }

    /// What the output should play: everything that is left, or only up to the end of the side.
    private var wanted: [SinkItem] {
        let items = queue.remaining
        guard let end = items.firstIndex(where: { isSideEnd($0.position) }) else { return leveled(items) }
        return leveled(Array(items[...end]))
    }
    private func isSideEnd(_ position: PlaybackQueue.Position) -> Bool {
        guard pausesBetweenSides, let album = queue.album(position.entry) else { return false }
        return sideEnds?(album).contains(position.track) == true
    }

    private func sendMore(than before: [SinkItem]) {
        let items = wanted.dropFirst(before.count)
        if !items.isEmpty { sink.append(run: run, items: Array(items)) }
    }

    /// Continues from the same place with other items.
    private func restart(insteadOf before: [SinkItem]) {
        let items = wanted
        guard items != before else { return }
        startSeconds = position
        run += 1
        heard = nil
        if isOnNetwork { network?.setEarlier(queue.earlier) }
        sink.seek(run: run, items: items, to: startSeconds, settings: settings)
    }

    /// The output has played all it was given, and that was the end of a side.
    private func waitToTurn(after position: PlaybackQueue.Position) {
        queue.move(to: position)  // The last tracks may have been skipped.
        followListen(.queue, after: .finished)
        state = .paused
        sink.pause()
        isWaitingToTurn = true
        positionJumps += 1
    }

    // MARK: - Position

    /// Seconds into the current track, as heard. Not observable: it changes all the time.
    public var position: Double {
        guard let current = queue.current else { return 0 }
        if state == .stopped { return startSeconds }
        if isWaitingToTurn { return queue.currentTrack?.duration ?? 0 }
        guard let clock = sink.clock, clock.run == run else { return startSeconds }
        guard clock.position == .init(entry: current.id, track: queue.trackIndex) else { return 0 }
        let seconds = clock.seconds(at: .now)
        return queue.currentTrack?.duration.map { min($0, seconds) } ?? seconds
    }

    /// There is a position to show. An album that has not started yet is like one paused at its start.
    public var hasPosition: Bool { (queue.currentTrack?.duration ?? 0) > 0 }

    public var canSeek: Bool { allowsSeeking && hasPosition }

    /// Moves within the current track (PLAY-001). Stays paused if paused.
    public func seek(to seconds: Double) {
        guard canSeek, seconds.isFinite, let duration = queue.currentTrack?.duration else { return }
        startSeconds = min(duration, max(0, seconds))
        positionJumps += 1
        guard state != .stopped else { return }  // Play starts from there.
        run += 1
        heard = nil
        if isOnNetwork { network?.setEarlier(queue.earlier) }
        sink.seek(run: run, items: wanted, to: startSeconds, settings: settings)
    }

    public func setAllowsSeeking(_ value: Bool) {
        allowsSeeking = value
        defaults.set(!value, forKey: Key.disablesSeeking)
    }

    // MARK: - Normalization

    /// Music that is playing continues from the same place at its new level.
    public func setNormalization(_ value: Normalization) {
        guard value != normalization else { return }
        let before = wanted
        normalization = value
        defaults.set(value.mode.rawValue, forKey: Key.normalization)
        defaults.set(value.target, forKey: Key.loudnessTarget)
        defaults.set(value.protection, forKey: Key.peakProtection)
        if state != .stopped, !isWaitingToTurn { restart(insteadOf: before) }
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
        notice = String(localized: "The loudness of “\(current.album.title)” is not known yet, so it plays at its normal level.")
    }

    // MARK: - Output

    public func selectOutput(_ id: String?) {
        awaitedOutput = nil
        selectedOutputID = id
        defaults.set(id, forKey: Key.output)
        let (old, oldID, wasOnNetwork, seconds) = (sink, outputID, isOnNetwork, position)
        use(id ?? devices.defaultOutputID())
        guard state != .stopped else { return }
        guard wasOnNetwork || isOnNetwork else { return sink.change(settings) }
        guard outputID != oldID else { return }
        // The music continues at the same place on a different kind of output.
        if old !== sink { old.stop() }
        if isWaitingToTurn { return sink.pause() }
        run += 1
        heard = nil
        startSeconds = seconds
        positionJumps += 1
        if state == .paused { sink.pause() } else { sink.resume() }
        if isOnNetwork { network?.setEarlier(queue.earlier) }
        sink.seek(run: run, items: wanted, to: seconds, settings: settings)
    }

    /// True while the music comes from a renderer on the network.
    public var isOnNetwork: Bool { outputID?.hasPrefix(WiiMFinder.prefix) == true }

    /// Looks for WiiM devices on a network that Kvil does not know (WIIM-030).
    public func scanForDevices() { network?.scan() }

    /// The names of the WiiM devices by network address, for the media server (SRV-003).
    public func rendererAddresses() async -> [String: String] { await network?.addresses() ?? [:] }

    /// WIIM-013
    public func maximumVolume(of output: String) -> Double {
        defaults.dictionary(forKey: Key.maximumVolumes)?[output] as? Double ?? 1
    }

    public func setMaximumVolume(_ value: Double, of output: String) {
        var volumes = defaults.dictionary(forKey: Key.maximumVolumes) ?? [:]
        volumes[output] = min(1, max(0, value))
        defaults.set(volumes, forKey: Key.maximumVolumes)
        guard output == outputID else { return }
        maximumVolume = maximumVolume(of: output)
        network?.setMaximumVolume(maximumVolume)
        if isVolumeKnown, volume > maximumVolume { setVolume(maximumVolume) }
    }

    /// Pictures for the display of a WiiM, by album.
    public func setCovers(_ covers: @escaping @Sendable (Int64) async -> Data?) {
        network?.setCovers(covers)
    }

    /// Before Kvil quits. A WiiM would otherwise wait for files that no longer come.
    public func shutDown() async { await network?.shutDown() }

    /// Changes the volume of the output, within its limit. Never the volume of macOS.
    public func setVolume(_ value: Double) {
        guard isVolumeKnown else { return }
        volume = min(maximumVolume, max(0, value))
        if isOnNetwork {
            network?.setVolume(volume)
            return
        }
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
        listen?.finishedTracks += 1
        if let track = queue.currentTrack { onTrackPlayed?(track) }
    }

    /// Call when the queue has moved. The last listen ends if another album is current now.
    private func followListen(_ start: Listen.Start, after end: Listen.End) {
        if listen != nil, listenEntry == queue.current?.id {
            listen?.lastIndex = queue.trackIndex
            return
        }
        endListen(end)
        guard let current = queue.current, let track = queue.currentTrack else { return }
        listenEntry = current.id
        listen = Listen(
            id: UUID(), start: start, startedAt: .now, track: track.id, firstIndex: queue.trackIndex,
            trackCount: current.album.tracks.count, lastIndex: queue.trackIndex)
    }

    private func endListen(_ end: Listen.End) {
        listen?.end = end
        listen = nil
        listenEntry = nil
    }

    private func startCurrent(at seconds: Double = 0) {
        run += 1
        heard = nil
        startSeconds = seconds
        positionJumps += 1
        notice = nil
        awaitedOutput = nil
        guard queue.current != nil else {
            state = .stopped
            startSeconds = 0
            sink.stop()
            return
        }
        state = .playing
        if isOnNetwork { network?.setEarlier(queue.earlier) }
        if seconds > 0 {
            sink.resume()
            sink.seek(run: run, items: wanted, to: seconds, settings: settings)
        } else {
            sink.start(run: run, items: wanted, settings: settings)
        }
        noteMissingLoudness()
    }

    private func listOutputs() {
        networkOutputs = network?.outputs ?? []
        isNetworkBlocked = network?.isBlocked ?? false
        deviceSearch = network?.search ?? .automatic
        outputs = devices.outputs() + networkOutputs
    }

    private func networkChanged() {
        listOutputs()
        checkOutput()
        guard let awaitedOutput, state == .stopped,
            networkOutputs.contains(where: { $0.id == awaitedOutput })
        else { return }
        selectOutput(awaitedOutput)
    }

    private func handle(_ report: RendererReport) {
        guard report.outputID == outputID else { return }
        isVolumeKnown = true
        volume = report.volume
        otherPlayback = report.other
    }

    private func use(_ id: String?) {
        let isNew = outputID != id
        outputID = id
        if let name = outputs.first(where: { $0.id == id })?.name { outputName = name }
        maximumVolume = isOnNetwork ? id.map(maximumVolume(of:)) ?? 1 : 1
        if isNew {
            otherPlayback = nil
            isVolumeKnown = !isOnNetwork
            network?.setMaximumVolume(maximumVolume)
            network?.select(isOnNetwork ? id : nil)
        }
        guard !isOnNetwork else { return }
        volume = id.flatMap { defaults.dictionary(forKey: Key.volumes)?[$0] as? Double } ?? 1
    }

    private func handle(_ event: SinkEvent) {
        guard event.run == run, state != .stopped else { return }
        switch event.kind {
        case .started(let position):
            if let heard, heard != position { trackPlayed() }
            queue.move(to: position)
            followListen(.queue, after: .finished)
            noteMissingLoudness()
            heard = position
            positionJumps += 1
        case .skipped(let title):
            // It broke off partway, so it does not count as played.
            if queue.currentTrack?.title == title { heard = nil }
            notice = String(localized: "“\(title)” could not be played and was skipped.")
        case .finished:
            if heard != nil { trackPlayed() }
            if let end = wanted.last?.position, isSideEnd(end) { return waitToTurn(after: end) }
            // An album may have been queued just as the last one ended.
            if let next = queue.upcoming.first {
                queue.move(to: .init(entry: next.id, track: 0))
                followListen(.queue, after: .finished)
                startCurrent()
            } else {
                endListen(.finished)
                queue.finish()
                state = .stopped
                startSeconds = 0
            }
        case .folderUnavailable(let name):
            stop(String(localized: "The folder “\(name)” is not available. Playback stopped."))
        case .networkUnavailable: stop(Self.noNetwork + " " + Self.stopped)
        case .paused: if state == .playing { state = .paused }
        case .resumed: if state == .paused { state = .playing }
        case .stopped: halt()
        case .takenOver:
            halt()
            notice = String(localized: "Something else is playing on \(outputName). Kvil stopped.")
        case .outputFailed:
            listOutputs()
            if outputs.contains(where: { $0.id == outputID }) {
                stop(String(localized: "\(outputName) could not be started. Playback stopped."))
            } else {
                outputLost()
            }
        }
    }

    private func halt() {
        endListen(.interrupted)
        run += 1
        heard = nil
        state = .stopped
        startSeconds = 0
        positionJumps += 1
        sink.stop()
    }

    private func stop(_ reason: String) {
        halt()
        notice = reason
    }

    private static var noNetwork: String { String(localized: "This Mac lost its network connection.") }
    private static var stopped: String { String(localized: "Playback stopped.") }

    /// AUD-014: stop, select the system default and do not resume.
    private func outputLost() {
        let what =
            !isOnNetwork
            ? String(localized: "\(outputName) was disconnected.")
            : network?.hasLostNetwork == true ? Self.noNetwork : String(localized: "\(outputName) stopped responding.")
        if state != .stopped {
            stop(what + " " + Self.stopped)
        } else if selectedOutputID != nil {
            notice = what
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
    @discardableResult
    private func checkOutput() -> Bool {
        listOutputs()
        guard let outputID, !outputs.contains(where: { $0.id == outputID }) else { return false }
        outputLost()
        return true
    }
}
