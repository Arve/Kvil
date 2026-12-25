import Foundation
import MusicaNetwork
import os

/// Plays on a WiiM. The device fetches the original files from this Mac (WIIM-008, WIIM-009).
///
/// Commands only note what is wanted. One worker then talks to the device, one request at a time,
/// so commands never overtake each other and quick changes are not sent one by one.
final class WiiMSink: NetworkOutput {
    struct Timing: Sendable {
        /// Between questions to the device while Musica plays, and otherwise.
        var poll = Duration.seconds(1)
        var idlePoll = Duration.seconds(3)
        /// After a command, the device may still answer with its old state for this long.
        var settle = Duration.milliseconds(1500)
        /// How long a track may take to start.
        var load = Duration.seconds(12)
        /// Without an answer for this long, the device is gone.
        var lost = Duration.seconds(6)
    }

    /// Any gain would mean altering the music (WIIM-020).
    let capabilities = SinkCapabilities(
        decodesLocally: false, appliesGain: false, switchesSampleRate: false)
    let events: AsyncStream<SinkEvent>
    let reports: AsyncStream<RendererReport>

    fileprivate struct Request {
        var run: Int
        var seconds: Double
        /// Only the position changes, if the track is already loaded.
        var isSeek: Bool
    }
    /// What is wanted. The worker makes it so.
    fileprivate struct Wish {
        var output: String?
        /// The output as it was last listed.
        var inUse: AudioOutput?
        var request: Request?
        var run = 0
        var items: [SinkItem] = []
        var isPlaying = false
        var isStopped = true
        var volume: Int?
        var maximum = 100
        var covers: (@Sendable (Int64) async -> Data?)?
        var clock: SinkClock?
    }
    fileprivate typealias Wishes = OSAllocatedUnfairLock<Wish>

    private let wish = Wishes(initialState: Wish())
    private let directory: any WiiMDirectory
    private let worker: Worker
    private let wake: AsyncStream<Void>.Continuation
    private let tasks: [Task<Void, Never>]

    init(directory: any WiiMDirectory, timing: Timing = Timing()) {
        self.directory = directory
        let (events, eventsIn) = AsyncStream.makeStream(of: SinkEvent.self)
        let (reports, reportsIn) = AsyncStream.makeStream(of: RendererReport.self)
        let (wakes, wake) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.events = events
        self.reports = reports
        self.wake = wake
        let worker = Worker(
            wish: wish, directory: directory, timing: timing, events: eventsIn, reports: reportsIn)
        self.worker = worker
        let wish = wish
        tasks = [
            Task { for await _ in wakes { await worker.step() } },
            Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: timing.poll / 2)
                    if wish.withLock({ $0.output }) != nil { wake.yield() }
                }
            },
        ]
    }
    deinit { for task in tasks { task.cancel() } }

    private func ask(_ change: @Sendable (inout Wish) -> Void) {
        wish.withLock(change)
        wake.yield()
    }

    // MARK: - NetworkOutput

    var outputs: [AudioOutput] {
        let found = directory.devices.map { AudioOutput(id: $0.id, name: $0.name) }
        // Bonjour can lose sight of a device for a moment. The one in use stays until it no
        // longer answers.
        return wish.withLock { wish in
            guard let id = wish.output else { return found }
            if let inUse = found.first(where: { $0.id == id }) {
                wish.inUse = inUse
                return found
            }
            return found + [wish.inUse].compactMap { $0?.id == id ? $0 : nil }
        }
    }
    var isBlocked: Bool { directory.isBlocked }
    func changes() -> AsyncStream<Void> { directory.changes() }

    func select(_ id: String?) {
        let found = directory.devices.first { $0.id == id }
        ask {
            guard $0.output != id else { return }
            $0.inUse = found.map { AudioOutput(id: $0.id, name: $0.name) }
            $0.output = id
            $0.volume = nil
        }
    }
    func setVolume(_ volume: Double) { ask { $0.volume = Int((volume * 100).rounded()) } }
    func setMaximumVolume(_ volume: Double) {
        ask { $0.maximum = Int((volume * 100).rounded()) }
    }
    func setCovers(_ covers: @escaping @Sendable (Int64) async -> Data?) {
        ask { $0.covers = covers }
    }
    func shutDown() async {
        select(nil)
        await worker.step()
    }

    // MARK: - OutputSink

    var clock: SinkClock? { wish.withLock { $0.clock } }

    func start(run: Int, items: [SinkItem], settings: SinkSettings) {
        ask {
            $0.isPlaying = true
            $0.begin(run, items, Request(run: run, seconds: 0, isSeek: false))
        }
    }
    func seek(run: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings) {
        ask { $0.begin(run, items, Request(run: run, seconds: seconds, isSeek: true)) }
    }
    func append(run: Int, items: [SinkItem]) {
        ask { if $0.run == run { $0.items += items } }
    }
    /// The output is chosen with `select`, and the rest does not apply to a WiiM.
    func change(_ settings: SinkSettings) {}
    func setGain(_ gain: Float) {}
    func pause() { ask { $0.isPlaying = false } }
    func resume() { ask { $0.isPlaying = true } }
    func stop() {
        ask {
            $0.isStopped = true
            $0.request = nil
            $0.items = []
            $0.clock = nil
        }
    }
}

extension WiiMSink.Wish {
    fileprivate mutating func begin(_ run: Int, _ items: [SinkItem], _ request: WiiMSink.Request) {
        self.run = run
        self.items = items
        self.request = request
        isStopped = false
        clock = nil
    }
}

private actor Worker {
    private let wish: WiiMSink.Wishes
    private let directory: any WiiMDirectory
    private let timing: WiiMSink.Timing
    private let events: AsyncStream<SinkEvent>.Continuation
    private let reports: AsyncStream<RendererReport>.Continuation
    private let server = MediaServer()

    /// The output in use, also while it cannot be reached.
    private var output: String?
    private var device: WiiMDevice?
    private var port: UInt16 = 0

    /// The track the device has or should have, and what is known about it.
    private struct Playing {
        var run: Int
        var position: PlaybackQueue.Position
        var loadedAt = ContinuousClock.now
        /// Continue here once it has started.
        var seconds: Double
        /// The device has been seen playing it.
        var hasStarted = false
        var isPaused = false
        /// The kind of source the device says it plays, to notice when it changes.
        var mode: Int?
        /// The track sent ahead.
        var next: PlaybackQueue.Position?
        /// Where the device was, and when.
        var place = 0.0
        var placeAt = ContinuousClock.now
        /// While paused, the device let go of the track.
        var needsReload = false
    }
    private var playing: Playing?
    /// Every track lent to the device since the last start.
    private var tokens: [String: PlaybackQueue.Position] = [:]
    private var refusedInRow = 0
    /// Something else has been seen playing this many times in a row.
    private var strangers = 0

    private var polledAt: ContinuousClock.Instant?
    private var commandAt = ContinuousClock.now
    private var volumeAt: ContinuousClock.Instant?
    private var failingSince: ContinuousClock.Instant?
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(
        wish: WiiMSink.Wishes, directory: any WiiMDirectory, timing: WiiMSink.Timing,
        events: AsyncStream<SinkEvent>.Continuation,
        reports: AsyncStream<RendererReport>.Continuation
    ) {
        self.wish = wish
        self.directory = directory
        self.timing = timing
        self.events = events
        self.reports = reports
    }

    /// Does whatever is due. Steps never overlap.
    func step() async {
        if isBusy { await withCheckedContinuation { waiting.append($0) } }
        isBusy = true
        defer {
            if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
        }
        await changeOutput()
        guard output != nil else { return }
        do {
            try await connect()
            try await changeVolume()
            try await changeMusic()
            try await poll()
            failingSince = nil
        } catch {
            let since = failingSince ?? .now
            failingSince = since
            if ContinuousClock.now - since >= timing.lost { lose() }
        }
    }

    // MARK: - Output

    private func changeOutput() async {
        let wanted = wish.withLock { $0.output }
        guard wanted != output else { return }
        await leave()
        output = wanted
    }

    private func leave() async {
        if let device {
            // Reads the device once more (WIIM-011), and stops it only if the music is Musica's.
            if let place = try? await device.place(), isOurs(place) { try? await device.stop() }
            _ = try? await device.status()
        }
        forgetDevice()
    }

    private func forgetDevice() {
        server.stop()
        (output, device, playing, polledAt, failingSince, volumeAt) = (nil, nil, nil, nil, nil, nil)
        tokens = [:]
        strangers = 0
    }

    private func connect() async throws {
        guard device == nil, let output else { return }
        port = try await server.start()
        device = try await directory.open(output)
    }

    /// The directory tells the player, which then treats it like any lost output (WIIM-027).
    private func lose() {
        guard let lost = output else { return }
        forgetDevice()
        wish.withLock {
            guard $0.output == lost else { return }
            $0.output = nil
            $0.request = nil
            $0.clock = nil
        }
        directory.forget(lost)
    }

    // MARK: - Commands

    private func changeVolume() async throws {
        guard let device, let volume = wish.withLock({ $0.volume }) else { return }
        try await device.setVolume(volume)
        volumeAt = .now
        wish.withLock { if $0.volume == volume { $0.volume = nil } }
    }

    private func changeMusic() async throws {
        guard let device else { return }
        let now = wish.withLock { $0 }
        if now.isStopped {
            guard playing != nil else { return }
            if isOurs(try await device.place()) { try await device.stop() }
            playing = nil
            return
        }
        if let request = now.request {
            try await serve(request, now)
            wish.withLock { if $0.request?.run == request.run { $0.request = nil } }
            return
        }
        guard let current = playing, current.hasStarted, current.isPaused == now.isPlaying else { return }
        if now.isPlaying {
            var isLoaded = !current.needsReload
            if isLoaded { isLoaded = isOurs(try await device.place()) }
            guard isLoaded else {
                return try await load(from: current.position, at: current.place, run: current.run)
            }
            try await device.play()
        } else {
            try await device.pause()
        }
        commandAt = .now
        playing?.isPaused = !now.isPlaying
        setClock()
    }

    private func serve(_ request: WiiMSink.Request, _ now: WiiMSink.Wish) async throws {
        guard let first = now.items.first, let device else { return }
        if request.isSeek, var current = playing, current.position == first.position,
            current.hasStarted, !current.needsReload,
            case let place = try await device.place(), tokenPosition(place) == first.position
        {
            try await device.seek(to: request.seconds)
            commandAt = .now
            current.run = request.run
            current.place = request.seconds
            current.placeAt = .now
            playing = current
            setClock()
            emit(.started(first.position))
            return
        }
        try await load(from: first.position, at: request.seconds, run: request.run)
    }

    /// Hands the device a track, or the first one after it that it accepts.
    private func load(from position: PlaybackQueue.Position, at seconds: Double, run: Int) async throws {
        guard let device else { return }
        let isFresh = playing == nil
        guard wish.withLock({ $0.isPlaying }) else {
            // Nothing is sent before the user presses Play, so the device can go on with whatever
            // it is doing.
            playing = Playing(
                run: run, position: position, seconds: seconds, hasStarted: true, isPaused: true,
                place: seconds, needsReload: true)
            setClock()
            return
        }
        let items = wish.withLock { $0.run == run ? $0.items : [] }
        guard let first = items.firstIndex(where: { $0.position == position }) else { return }
        for item in items[first...] {
            switch await Self.check(item.track.url) {
            case .missingFolder(let name): return end(run, .folderUnavailable(name: name))
            case .unreadable:
                emit(.skipped(title: item.track.title), run)
                continue
            case .fine: break
            }
            if isFresh { try await limitVolume(device) }
            server.forgetAll()
            tokens = [:]
            playing = Playing(
                run: run, position: item.position,
                seconds: item.position == position ? seconds : 0)
            strangers = 0
            do {
                try await device.load(describe(item, for: device))
                try await device.play()
                commandAt = .now
                playing?.loadedAt = .now
                return
            } catch WiiMError.refused {
                guard refuse(item, run) else { return }
            }
        }
        end(run, .finished)
    }

    /// WIIM-025
    private func limitVolume(_ device: WiiMDevice) async throws {
        let maximum = wish.withLock { $0.maximum }
        guard try await device.status().volume > maximum else { return }
        try await device.setVolume(maximum)
        volumeAt = .now
        report(maximum, nil)
    }

    /// WIIM-024. Returns false if it gives up, because the fault is hardly in the files.
    private func refuse(_ item: SinkItem, _ run: Int) -> Bool {
        emit(.skipped(title: item.track.title), run)
        refusedInRow += 1
        guard refusedInRow >= 3 else { return true }
        refusedInRow = 0
        end(run, .outputFailed)
        return false
    }

    private func end(_ run: Int, _ kind: SinkEvent.Kind) {
        playing = nil
        wish.withLock { if $0.run == run { $0.clock = nil } }
        emit(kind, run)
    }

    // MARK: - Following the device

    private func poll() async throws {
        guard let device else { return }
        let interval = playing == nil ? timing.idlePoll : timing.poll
        if let polledAt, ContinuousClock.now - polledAt < interval * 0.9 { return }
        let status = try await device.status()
        let place = try await device.place()
        polledAt = .now
        // A newer wish makes these answers old.
        guard wish.withLock({ [output] in $0.request == nil && $0.output == output }) else { return }
        var other: OtherPlayback?
        if playing != nil { try await follow(status, place) }
        if playing?.needsReload ?? true, status.state == .playing {
            let (title, artist) = try await device.nowPlaying()
            other = OtherPlayback(title: title, artist: artist)
        }
        if volumeAt.map({ ContinuousClock.now - $0 > timing.settle }) ?? true,
            wish.withLock({ $0.volume == nil })
        {
            report(status.volume, other)
        }
    }

    private func follow(_ status: WiiMDevice.Status, _ place: WiiMDevice.Place) async throws {
        guard var current = playing, !current.needsReload else { return }
        let isSettled = ContinuousClock.now - commandAt > timing.settle
        let position = tokenPosition(place)
        switch status.state {
        case .loading: break
        case .stopped:
            if current.isPaused {
                playing?.needsReload = true
            } else if current.hasStarted, isAtEnd(current) {
                return try await advance(current)
            } else if current.hasStarted, isSettled {
                return end(current.run, .stopped)
            }
        case .playing, .paused:
            guard let position, !hasChangedSource(current, status, isSettled) else {
                // Twice, in case the two answers were from before and after a change.
                strangers += current.hasStarted && isSettled ? 1 : 0
                if strangers >= 2 { return end(current.run, .takenOver) }
                break
            }
            strangers = 0
            if status.state == .paused, !current.hasStarted { break }
            refusedInRow = 0
            if !current.hasStarted {
                current.hasStarted = true
                emit(.started(current.position))
                if current.seconds > 0, position == current.position {
                    try await device?.seek(to: current.seconds)
                    commandAt = .now
                    (current.place, current.placeAt) = (current.seconds, .now)
                    playing = current
                    setClock()
                    return
                }
            }
            if isSettled { current.mode = status.mode }
            if position != current.position {
                current.position = position
                current.next = nil
                (current.place, current.placeAt) = (0, .now)
                emit(.started(position))
            }
            // After a seek, the old position can still be reported for a moment. The two answers
            // can also be from different tracks. The position belongs with the address.
            let seconds = abs(status.seconds - place.seconds) < 2 ? status.seconds : place.seconds
            if isSettled || abs(seconds - expected(current)) < 2.5 {
                (current.place, current.placeAt) = (seconds, .now)
            }
            if isSettled, current.isPaused != (status.state == .paused) {
                current.isPaused.toggle()
                let (isPlaying, run) = (!current.isPaused, current.run)
                wish.withLock { if $0.run == run { $0.isPlaying = isPlaying } }
                emit(isPlaying ? .resumed : .paused, run)
            }
            playing = current
            setClock()
            try await sendNext()
            return
        }
        if let playing, !playing.hasStarted, ContinuousClock.now - playing.loadedAt > timing.load,
            let item = item(playing.position)
        {
            if refuse(item, playing.run) { try await advance(playing) }
        }
    }

    /// Another kind of source, such as Bluetooth, can leave the last address in place.
    private func hasChangedSource(
        _ current: Playing, _ status: WiiMDevice.Status, _ isSettled: Bool
    ) -> Bool {
        isSettled && current.mode.map { $0 != status.mode } ?? false
    }

    private func sendNext() async throws {
        guard let current = playing, current.next == nil, !current.isPaused, let device else { return }
        let items = wish.withLock { $0.run == current.run ? $0.items : [] }
        guard let index = items.firstIndex(where: { $0.position == current.position }),
            index + 1 < items.count, await Self.check(items[index + 1].track.url) == .fine
        else { return }
        let next = items[index + 1]
        playing?.next = next.position
        // If it is refused, it is tried once more when this track ends, and then skipped.
        do { try await device.loadNext(describe(next, for: device)) } catch WiiMError.refused {}
    }

    /// The track ended without the next one following by itself.
    private func advance(_ current: Playing) async throws {
        let items = wish.withLock { $0.run == current.run ? $0.items : [] }
        guard let index = items.firstIndex(where: { $0.position == current.position }),
            index + 1 < items.count
        else { return end(current.run, .finished) }
        try await load(from: items[index + 1].position, at: 0, run: current.run)
    }

    // MARK: - Helpers

    private func expected(_ current: Playing) -> Double {
        current.place
            + (current.isPaused ? 0 : (ContinuousClock.now - current.placeAt) / .seconds(1))
    }
    private func isAtEnd(_ current: Playing) -> Bool {
        guard let duration = item(current.position)?.track.duration else { return true }
        return expected(current) >= duration - 2
    }
    private func item(_ position: PlaybackQueue.Position) -> SinkItem? {
        wish.withLock { $0.items.first { $0.position == position } }
    }
    private func tokenPosition(_ place: WiiMDevice.Place) -> PlaybackQueue.Position? {
        MediaServer.token(place.address).flatMap { tokens[$0] }
    }
    private func isOurs(_ place: WiiMDevice.Place) -> Bool { tokenPosition(place) != nil }

    private func setClock() {
        guard let playing else { return }
        let clock = SinkClock(
            run: playing.run, position: playing.position, seconds: playing.place,
            limit: 10,  // Stops by itself if the device goes silent.
            since: playing.isPaused ? nil : playing.placeAt)
        wish.withLock { if $0.run == playing.run, !$0.isStopped { $0.clock = clock } }
    }

    private func describe(_ item: SinkItem, for device: WiiMDevice) -> TrackDescription {
        let path = server.lend(item.track.url)
        if let token = MediaServer.token(path) { tokens[token] = item.position }
        func address(_ path: String) -> URL { URL(string: "http://\(device.localHost):\(port)\(path)")! }
        let covers = wish.withLock { $0.covers }
        let cover = covers.flatMap { covers in
            item.album.map { album in address(server.lend { await covers(album.id) }) }
        }
        return TrackDescription(
            title: item.track.title, artist: item.track.artist ?? item.album?.artist,
            album: item.album?.title, seconds: item.track.duration, url: address(path), cover: cover)
    }

    private func emit(_ kind: SinkEvent.Kind, _ run: Int? = nil) {
        guard let run = run ?? playing?.run else { return }
        events.yield(SinkEvent(run: run, kind: kind))
    }
    private func report(_ volume: Int, _ other: OtherPlayback?) {
        guard let output else { return }
        reports.yield(
            RendererReport(outputID: output, volume: Double(volume) / 100, other: other))
    }

    private enum FileState: Equatable, Sendable { case fine, unreadable, missingFolder(String) }

    private static let files = DispatchQueue(label: "local.musica.wiim.files", qos: .userInitiated)
    /// AUD-015. Can be slow on a network share.
    private static func check(_ url: URL) async -> FileState {
        await withCheckedContinuation { done in
            files.async {
                let manager = FileManager.default
                let folder = url.deletingLastPathComponent()
                if manager.isReadableFile(atPath: url.path) {
                    done.resume(returning: .fine)
                } else if manager.fileExists(atPath: folder.path) {
                    done.resume(returning: .unreadable)
                } else {
                    done.resume(returning: .missingFolder(folder.lastPathComponent))
                }
            }
        }
    }
}
