import Foundation
import KvilNetwork
import os

/// Plays on a WiiM. The device fetches the original files from this Mac (WIIM-008, WIIM-009).
///
/// Commands only note what is wanted. One worker then talks to the device, one request at a time,
/// so commands never overtake each other and quick changes are not sent one by one.
final class WiiMSink: NetworkOutput {
    struct Timing: Sendable {
        /// Between questions to the device. It also reports most changes by itself (D-059).
        var poll = Duration.seconds(1)
        /// The least time between questions when the device reports a lot, or an answer is doubtful.
        var quickPoll = Duration.milliseconds(300)
        /// After a command, the device may still answer with its old state for this long.
        var settle = Duration.milliseconds(1500)
        /// How long a track may take to start.
        var load = Duration.seconds(12)
        /// The same, while the device is still reading the file.
        var slowLoad = Duration.seconds(40)
        /// Between tracks, the device can say for a moment that it has stopped.
        var stop = Duration.milliseconds(2500)
        /// Without an answer for this long, the device is gone.
        var lost = Duration.seconds(4)
        /// The same while nothing plays, such as when the Mac wakes and joins the network again.
        var idleLost = Duration.seconds(30)
        /// After this Mac has been on another network for this long, the device is gone. Shorter
        /// changes happen while macOS joins a network.
        var moved = Duration.seconds(2)
    }

    /// Any gain would mean altering the music (WIIM-020).
    let capabilities = SinkCapabilities(
        decodesLocally: false, appliesGain: false, switchesSampleRate: false)
    let events: AsyncStream<SinkEvent>
    let reports: AsyncStream<RendererReport>

    fileprivate struct Request {
        var run: Int
        var start: PlaybackQueue.Position?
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
        /// The playing album from its first track, and the albums after it.
        var items: [SinkItem] = []
        var earlier: [SinkItem] = []
        var isPlaying = false
        var isStopped = true
        var volume: Int?
        var maximum = 100
        var covers: (@Sendable (Int64) async -> Data?)?
        var clock: SinkClock?
        var hasLostNetwork = false
        /// This Mac's address on the network of the device in use.
        var localHost: String?
    }
    fileprivate typealias Wishes = OSAllocatedUnfairLock<Wish>

    private let wish = Wishes(initialState: Wish())
    private let directory: any WiiMDirectory
    private let worker: Worker
    private let wake: AsyncStream<Void>.Continuation
    private let tasks: [Task<Void, Never>]

    init(directory: any WiiMDirectory, server: MediaServer = MediaServer(), timing: Timing = Timing()) {
        self.directory = directory
        let (events, eventsIn) = AsyncStream.makeStream(of: SinkEvent.self)
        let (reports, reportsIn) = AsyncStream.makeStream(of: RendererReport.self)
        let (wakes, wake) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.events = events
        self.reports = reports
        self.wake = wake
        let worker = Worker(
            wish: wish, directory: directory, server: server, timing: timing, wake: wake, events: eventsIn,
            reports: reportsIn)
        self.worker = worker
        let wish = wish
        tasks = [
            Task { for await _ in wakes { await worker.step() } },
            Task {
                var movedSince: SuspendingClock.Instant?
                while !Task.isCancelled {
                    try? await Task.sleep(for: timing.poll / 4)
                    // Not left to the worker, which may be waiting for an answer that never comes.
                    let (id, host) = wish.withLock { ($0.output, $0.localHost) }
                    if let id, let host, directory.hasMoved(from: host) {
                        let since = movedSince ?? .now
                        movedSince = since
                        if SuspendingClock.now - since >= timing.moved {
                            movedSince = nil
                            wish.withLock { $0.lose(id, hasNetwork: false) }
                            directory.forget(id)
                        }
                    } else {
                        movedSince = nil
                    }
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
    var search: DeviceSearch { directory.search }
    func scan() { directory.scan() }
    func addresses() async -> [String: String] { await directory.addresses() }
    var hasLostNetwork: Bool { wish.withLock { $0.hasLostNetwork } }
    func changes() -> AsyncStream<Void> { directory.changes() }

    func select(_ id: String?) {
        let found = directory.devices.first { $0.id == id }
        if found != nil { directory.remember() }
        ask {
            guard $0.output != id else { return }
            $0.inUse = found.map { AudioOutput(id: $0.id, name: $0.name) }
            $0.output = id
            $0.localHost = nil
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
    func setEarlier(_ items: [SinkItem]) { wish.withLock { $0.earlier = items } }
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
    fileprivate mutating func lose(_ id: String, hasNetwork: Bool) {
        guard output == id else { return }
        hasLostNetwork = !hasNetwork
        output = nil
        localHost = nil
        request = nil
        clock = nil
    }

    fileprivate mutating func begin(_ run: Int, _ items: [SinkItem], _ request: WiiMSink.Request) {
        self.run = run
        self.items = earlier + items
        earlier = []
        self.request = request
        self.request?.start = items.first?.position
        isStopped = false
        clock = nil
    }
}

private actor Worker {
    private let wish: WiiMSink.Wishes
    private let directory: any WiiMDirectory
    private let timing: WiiMSink.Timing
    private let wake: AsyncStream<Void>.Continuation
    /// The device reported a change that has not been looked at.
    private let hasNews = OSAllocatedUnfairLock(initialState: false)
    private var subscriptions: [WiiMDevice.Subscription] = []
    private var subscribedAt: ContinuousClock.Instant?
    private var isDoubtful = false
    /// What plays when it is not Kvil's, and when the device was asked for its name.
    private var other: (mode: Int, title: String?, playback: OtherPlayback)?
    private var otherAt = ContinuousClock.now
    private let events: AsyncStream<SinkEvent>.Continuation
    private let reports: AsyncStream<RendererReport>.Continuation
    private let server: MediaServer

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
        /// The track before a jump. The device can go on reporting it for a moment.
        var leftBehind: PlaybackQueue.Position?
        var stoppedSince: ContinuousClock.Instant?
        /// Where the device was, and when.
        var place = 0.0
        var placeAt = ContinuousClock.now
        /// While paused, the device let go of the track.
        var needsReload = false
        /// The device was told to play it, but has not said that it will.
        var isUnconfirmed = false
    }
    private var playing: Playing?
    /// What the device was given last. Files that cannot be read are left out.
    private struct Playlist {
        var name: String
        var positions: [PlaybackQueue.Position] = []
        var unreadable: Set<PlaybackQueue.Position> = []
        /// The device did not take more tracks. They follow when the playlist has ended.
        var isClosed = false
    }
    private var playlist: Playlist?
    /// A playlist that the device has not said that it has taken. The same one is offered again, so
    /// that it does not matter if the device takes the first one late.
    private struct Offer {
        var run: Int
        var start: PlaybackQueue.Position
        var playlist: Playlist
        var tracks: [TrackDescription]
        var since = ContinuousClock.now
    }
    private var offer: Offer?
    /// The device answers questions, but did not take the playlist. It is offered again.
    private struct IsSlow: Error {}
    /// Every track lent to the device for the playlist.
    private var tokens: [String: PlaybackQueue.Position] = [:]
    private static let log = Logger(subsystem: "io.github.arve.kvil", category: "wiim")
    private var logged = ""
    private var refusedInRow = 0
    /// Something else has been seen playing this many times in a row.
    private var strangers = 0

    private var polledAt: ContinuousClock.Instant?
    private var commandAt = ContinuousClock.now
    private var volumeAt: ContinuousClock.Instant?
    /// Time that the Mac sleeps does not count.
    private var failingSince: SuspendingClock.Instant?
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(
        wish: WiiMSink.Wishes, directory: any WiiMDirectory, server: MediaServer, timing: WiiMSink.Timing,
        wake: AsyncStream<Void>.Continuation, events: AsyncStream<SinkEvent>.Continuation,
        reports: AsyncStream<RendererReport>.Continuation
    ) {
        self.wish = wish
        self.directory = directory
        self.server = server
        self.timing = timing
        self.wake = wake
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
        } catch is IsSlow {
            failingSince = nil
        } catch {
            let since = failingSince ?? .now
            failingSince = since
            let limit = wish.withLock { $0.isStopped } ? timing.idleLost : timing.lost
            if SuspendingClock.now - since >= limit { lose() }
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
        if let device, !directory.hasMoved(from: device.localHost) {
            // Reads the device once more (WIIM-011), and stops it only if the music is Kvil's.
            if let place = try? await device.place(), isOurs(place) { try? await device.stop() }
            _ = try? await device.status()
            await device.unsubscribe(subscriptions)
        }
        forgetDevice()
    }

    private func forgetDevice() {
        server.stop()
        (output, device, playing, polledAt, failingSince, volumeAt) = (nil, nil, nil, nil, nil, nil)
        (tokens, playlist, offer) = ([:], nil, nil)
        (subscriptions, subscribedAt, other, isDoubtful) = ([], nil, nil, false)
        strangers = 0
    }

    private func connect() async throws {
        guard let output else { return }
        if device == nil {
            port = try await server.start()
            let device = try await directory.open(output)
            self.device = device
            wish.withLock { if $0.output == output { $0.localHost = device.localHost } }
        } else if let now = try? await server.start(), now != port {
            // The server had stopped by itself, and could not get its old port back. The device has
            // addresses that lead nowhere, so it gets a new playlist the next time it is told to play.
            note("a new port for the files")
            (port, playlist, offer, subscribedAt) = (now, nil, nil, nil)
        }
        try await subscribe()
    }

    /// Without this, changes are only noticed by asking.
    private func subscribe() async throws {
        guard let device else { return }
        if let subscribedAt, ContinuousClock.now - subscribedAt < WiiMDevice.subscriptionTime / 2 {
            return
        }
        // The volume first, so that the user does not have to wait for it.
        guard polledAt != nil else { return }
        subscribedAt = .now
        let old = subscriptions
        let path = server.listen { [hasNews, wake] in
            hasNews.withLock { $0 = true }
            wake.yield()
        }
        guard let address = URL(string: "http://\(device.localHost):\(port)\(path)") else { return }
        subscriptions = await device.subscribe(address)
        note("subscribed to \(subscriptions.count) services")
        await device.unsubscribe(old)
    }

    /// The directory tells the player, which then treats it like any lost output (WIIM-027).
    private func lose() {
        guard let lost = output else { return }
        let hasNetwork = directory.hasNetwork(from: device?.localHost)
        note(hasNetwork ? "lost: no answer" : "lost: this Mac has no network")
        forgetDevice()
        wish.withLock { $0.lose(lost, hasNetwork: hasNetwork) }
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
        guard let start = request.start, let device else { return }
        if var current = playing, let playlist, !current.needsReload, now.isPlaying || request.isSeek,
            let position = tokenPosition(try await device.place())
        {
            // The playlist may now have to end sooner (VIN-010).
            if request.isSeek, current.hasStarted, current.position == start, position == start,
                matches(now.items)
            {
                try await device.seek(to: request.seconds)
                note("seek \(Int(request.seconds))")
                commandAt = .now
                current.run = request.run
                current.place = request.seconds
                current.placeAt = .now
                playing = current
                setClock()
                emit(.started(start))
                return
            }
            // Another track of the same playlist keeps the session on the device.
            if now.isPlaying, let index = playlist.positions.firstIndex(of: start), matches(now.items) {
                strangers = 0
                playing = Playing(
                    run: request.run, position: start, seconds: request.seconds,
                    leftBehind: position == start ? nil : position)
                note("jump to \(index)")
                return try await self.start(at: index, in: playlist.name, on: device)
            }
        }
        try await load(from: start, at: request.seconds, run: request.run)
    }

    /// The device's playlist goes on as wanted. More at the end is fine, because it can be added.
    private func matches(_ items: [SinkItem]) -> Bool {
        guard let playlist, let first = items.first(where: { !playlist.unreadable.contains($0.position) }),
            let index = playlist.positions.firstIndex(of: first.position)
        else { return false }
        let wanted = items.map(\.position).filter { !playlist.unreadable.contains($0) }
        return wanted.starts(with: playlist.positions[index...])
    }

    /// Gives the device a playlist that starts with a track, or the first readable one after it.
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
        guard var first = items.firstIndex(where: { $0.position == position }) else { return }
        search: while true {
            guard first < items.count else { return end(run, .finished) }
            let fault = await fault(items[first].track.url)
            guard let fault else { break search }
            if let reason = Self.reason(fault) { return end(run, reason) }
            emit(.skipped(title: items[first].track.title), run)
            first += 1
        }
        if isFresh { try await limitVolume(device) }
        let start = items[first]
        if offer?.run != run || offer?.start != start.position {
            server.forgetAll()
            tokens = [:]
            var new = Playlist(name: start.album?.title ?? start.track.title)
            let tracks = await describe(items, for: device, in: &new)
            offer = Offer(run: run, start: start.position, playlist: new, tracks: tracks)
        }
        guard let offer, let index = offer.playlist.positions.firstIndex(of: start.position) else { return }
        playlist = offer.playlist
        playing = Playing(
            run: run, position: start.position, seconds: start.position == position ? seconds : 0)
        strangers = 0
        note("playlist of \(offer.tracks.count), start at \(index)")
        do {
            try await device.give(offer.playlist.name, offer.tracks)
            self.offer = nil
            try await self.start(at: index, in: offer.playlist.name, on: device)
        } catch WiiMError.refused {
            note("playlist refused")
            self.offer = nil
            return end(run, .outputFailed)
        } catch HTTPError.timedOut {
            await noteSilence(device, "the playlist")
            _ = try await device.status()  // Fails if the device is gone.
            guard ContinuousClock.now - offer.since > timing.slowLoad else { throw IsSlow() }
            self.offer = nil
            end(run, .outputFailed)
        }
    }

    /// A device that does not answer this may still do it, so it is not told twice. `follow` sees
    /// whether the track starts, and whether the device is still there.
    private func start(at index: Int, in name: String, on device: WiiMDevice) async throws {
        do {
            try await device.jump(to: index, in: name)
        } catch HTTPError.timedOut {
            playing?.isUnconfirmed = true
            await noteSilence(device, "play")
        }
        commandAt = .now
        playing?.loadedAt = .now
    }

    /// Tells the log what the device holds instead, to find out why it does not answer.
    private func noteSilence(_ device: WiiMDevice, _ command: String) async {
        guard let status = try? await device.status() else { return note("no reply to \(command), or to a question") }
        let place = try? await device.place()
        let holds =
            if let place {
                if isOurs(place) {
                    "a track from this playlist"
                } else if place.address.isEmpty {
                    "no track"
                } else if URL(string: place.address)?.host() == device.localHost {
                    "an earlier track from this Mac, port "
                        + (URL(string: place.address)?.port == Int(port) ? "in use" : "no longer in use")
                } else {
                    "a track from elsewhere"
                }
            } else {
                "no answer"
            }
        note("no reply to \(command). State: \(status.state), mode \(status.mode). It holds: \(holds)")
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
    private func refuse(_ item: SinkItem, _ run: Int) async -> Bool {
        // The device cannot fetch what this Mac cannot read.
        if let reason = await fault(item.track.url).flatMap(Self.reason) {
            end(run, reason)
            return false
        }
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
        let isUrgent = hasNews.withLock { $0 } || isDoubtful
        if let polledAt, ContinuousClock.now - polledAt < (isUrgent ? timing.quickPoll : timing.poll) {
            return
        }
        hasNews.withLock { $0 = false }
        isDoubtful = false
        let status = try await device.status()
        // While Kvil plays nothing there, one question is enough.
        let place = playing == nil ? nil : try await device.place()
        polledAt = .now
        // A newer wish makes these answers old.
        guard wish.withLock({ [output] in $0.request == nil && $0.output == output }) else { return }
        if let place { try await follow(status, place) }
        if playing?.needsReload ?? true, status.state == .playing {
            let isNew = other?.mode != status.mode || other?.title != status.title
            if isNew || ContinuousClock.now - otherAt > timing.poll * 5 {
                let (title, artist) = try await device.nowPlaying()
                other = (status.mode, status.title, OtherPlayback(title: title, artist: artist))
                otherAt = .now
            }
        } else {
            other = nil
        }
        if volumeAt.map({ ContinuousClock.now - $0 > timing.settle }) ?? true,
            wish.withLock({ $0.volume == nil })
        {
            report(status.volume, other?.playback)
        }
    }

    private func follow(_ status: WiiMDevice.Status, _ place: WiiMDevice.Place) async throws {
        guard var current = playing, !current.needsReload else { return }
        let isSettled = ContinuousClock.now - commandAt > timing.settle
        let position = identify(status, place, current)
        noteState(status, position)
        if status.state != .stopped { playing?.stoppedSince = nil }
        switch status.state {
        case .loading: break
        case .stopped:
            // Taking over at once would break off a change of track that is under way.
            let since = current.stoppedSince ?? .now
            playing?.stoppedSince = since
            // After the last track of a playlist that took no more, there is nothing to wait for.
            let isOver = playlist?.isClosed == true && isAtEnd(current, since)
                && playlist?.positions.last == current.position
            guard current.hasStarted, isSettled,
                isOver || ContinuousClock.now - since >= timing.stop
            else { break }
            if current.isPaused {
                playing?.needsReload = true
            } else if isAtEnd(current, since) {
                try await advance(current)
            } else {
                end(current.run, .stopped)
            }
            return
        case .playing, .paused:
            guard let position, !hasChangedSource(status) else {
                guard current.hasStarted, isSettled else { break }
                // An input is certain. An address is asked for twice, in case the two answers were
                // from before and after a change.
                strangers += 1
                isDoubtful = true
                if strangers >= 2 || hasChangedSource(status) { return end(current.run, .takenOver) }
                break
            }
            strangers = 0
            if status.state == .paused, !current.hasStarted { break }
            if position != current.position {
                guard try await move(&current, to: position, isSettled) else { break }
            }
            refusedInRow = 0
            if !current.hasStarted {
                current.hasStarted = true
                emit(.started(current.position))
                if current.seconds > 0 {
                    try await device?.seek(to: current.seconds)
                    commandAt = .now
                    (current.place, current.placeAt) = (current.seconds, .now)
                    playing = current
                    setClock()
                    return
                }
            }
            current.stoppedSince = nil
            // After a seek, the old position can still be reported for a moment. The two answers
            // can also be from different tracks. The position belongs with the address.
            let agrees = abs(status.seconds - place.seconds) < 2
            let seconds = agrees ? status.seconds : place.seconds
            // Back at the start while about to end: the track ended between the two answers.
            // Believing it would hide the end when the device stops.
            let hasJustEnded = !agrees && seconds < 2 && isAtEnd(current, .now)
            if hasJustEnded {
                isDoubtful = true
            } else if isSettled || abs(seconds - expected(current)) < 2.5 {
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
            try await sendMore()
            return
        }
        guard let playing, !playing.hasStarted, let item = item(playing.position) else { return }
        // A large file from a slow share is not a file that cannot be played.
        let isReading = status.state == .loading
            || tokens.contains { $0.value == playing.position && server.isFetching($0.key) }
        let limit = isReading || playing.isUnconfirmed ? timing.slowLoad : timing.load
        if ContinuousClock.now - playing.loadedAt > limit {
            note("did not start")
            // The fault is hardly in the file.
            if playing.isUnconfirmed { return end(playing.run, .outputFailed) }
            if await refuse(item, playing.run) { try await advance(playing) }
        }
    }

    /// Follows the device to another track. Returns false if there is nothing to follow.
    private func move(
        _ current: inout Playing, to position: PlaybackQueue.Position, _ isSettled: Bool
    ) async throws -> Bool {
        let run = current.run
        let items = wish.withLock { $0.run == run ? $0.items : [] }
        guard let old = items.firstIndex(where: { $0.position == current.position }),
            let new = items.firstIndex(where: { $0.position == position })
        else { return false }
        if !current.hasStarted {
            // Still the old track, or the device went past one that it cannot play.
            guard isSettled, position != current.leftBehind, new > old else { return false }
            for item in items[old..<new] { emit(.skipped(title: item.track.title), current.run) }
            current.seconds = 0
        } else if new > old {
            // Someone who presses Next twice on the device has not met a broken track.
            if new > old + 1, isAtEnd(current, .now) {
                for item in items[(old + 1)..<new] {
                    emit(.skipped(title: item.track.title), current.run)
                }
            }
            emit(.started(position))
        } else if isAtEnd(current, .now), playlist?.positions.last == current.position {
            // The device repeats its playlist, but Kvil does not repeat (QUE-002).
            note("stopping a repeat")
            if old + 1 == items.count { try await device?.stop() }
            try await advance(current)
            return false
        } else if position.entry != current.position.entry {
            // Back from the first track of an album restarts that album (QUE-003).
            guard let playlist, let device,
                let index = playlist.positions.firstIndex(where: { $0.entry == current.position.entry })
            else { return false }
            note("restarting the album")
            playing = Playing(
                run: current.run, position: playlist.positions[index], seconds: 0, leftBehind: position)
            try await device.jump(to: index, in: playlist.name)
            commandAt = .now
            return false
        } else {
            emit(.started(position))
        }
        current.position = position
        (current.place, current.placeAt) = (0, .now)
        return true
    }

    /// Bluetooth and other inputs can leave the last address in place. 0, 2, 10 and 20 are the
    /// ways of playing from the network.
    private func hasChangedSource(_ status: WiiMDevice.Status) -> Bool {
        ![0, 2, 10, 20].contains(status.mode)
    }

    /// By the address, or by the title if the device does not tell the address.
    private func identify(
        _ status: WiiMDevice.Status, _ place: WiiMDevice.Place, _ current: Playing
    ) -> PlaybackQueue.Position? {
        if let position = tokenPosition(place) { return position }
        guard place.address.isEmpty, let title = status.title, let playlist else { return nil }
        let items = wish.withLock { $0.run == current.run ? $0.items : [] }
        let index = items.firstIndex { $0.position == current.position } ?? 0
        return (items[index...] + items[..<index]).first {
            $0.track.title == title && playlist.positions.contains($0.position)
        }?.position
    }

    /// Albums queued since the playlist was made go to its end.
    private func sendMore() async throws {
        guard let current = playing, var list = playlist, !list.isClosed, let device else { return }
        let items = wish.withLock { $0.run == current.run ? $0.items : [] }
        guard let last = items.lastIndex(where: { list.positions.contains($0.position) }) else { return }
        let more = items[(last + 1)...].filter { !list.unreadable.contains($0.position) }
        guard !more.isEmpty else { return }
        let tracks = await describe(Array(more), for: device, in: &list)
        if !tracks.isEmpty {
            do {
                try await device.append(tracks, to: list.name)
                note("added \(tracks.count)")
            } catch WiiMError.refused {
                // They follow by themselves later, but with a gap.
                note("adding refused")
                list = playlist ?? list
                list.isClosed = true
            }
        }
        playlist = list
    }

    /// The playlist ended, or its track did not start. Goes on with what comes after it.
    private func advance(_ current: Playing) async throws {
        let items = wish.withLock { $0.run == current.run ? $0.items : [] }
        guard let index = items.firstIndex(where: { $0.position == current.position }),
            index + 1 < items.count
        else { return end(current.run, .finished) }
        try await load(from: items[index + 1].position, at: 0, run: current.run)
    }

    // MARK: - Helpers

    private func expected(_ current: Playing, _ time: ContinuousClock.Instant = .now) -> Double {
        current.place + (current.isPaused ? 0 : (time - current.placeAt) / .seconds(1))
    }
    private func isAtEnd(_ current: Playing, _ time: ContinuousClock.Instant) -> Bool {
        guard let duration = item(current.position)?.track.duration else { return true }
        return expected(current, time) >= duration - 2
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

    /// Lends the files that can be read, and notes the others.
    private func describe(
        _ items: [SinkItem], for device: WiiMDevice, in list: inout Playlist
    ) async -> [TrackDescription] {
        func address(_ path: String) -> URL { URL(string: "http://\(device.localHost):\(port)\(path)")! }
        let covers = wish.withLock { $0.covers }
        var pictures: [Int64: URL] = [:]
        var tracks: [TrackDescription] = []
        for item in items {
            guard await fault(item.track.url) == nil else {
                list.unreadable.insert(item.position)
                continue
            }
            let path = server.lend(item.track.url)
            if let token = MediaServer.token(path) { tokens[token] = item.position }
            list.positions.append(item.position)
            if let covers, let id = item.album?.id, pictures[id] == nil {
                pictures[id] = address(server.lend { await covers(id) })
            }
            tracks.append(
                TrackDescription(
                    title: item.track.title, artist: item.track.artist ?? item.album?.artist,
                    album: item.album?.title, url: address(path),
                    cover: item.album.flatMap { pictures[$0.id] }))
        }
        return tracks
    }

    // For finding faults with real devices. Stays in the log of this Mac, without names of music.
    private func note(_ text: String) { Self.log.notice("\(text, privacy: .public)") }
    private func noteState(_ status: WiiMDevice.Status, _ position: PlaybackQueue.Position?) {
        let index = position.flatMap { playlist?.positions.firstIndex(of: $0) }
        let text = "\(status.state), mode \(status.mode), track \(index.map(String.init) ?? "unknown")"
        guard text != logged else { return }
        logged = text
        note(text + ", at \(Int(status.seconds)) s")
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

    /// Why playback has to stop, or nil if only the track is at fault.
    private static func reason(_ fault: TrackFault) -> SinkEvent.Kind? {
        switch fault {
        case .file: nil
        case .folder(let name): .folderUnavailable(name: name)
        case .network: .networkUnavailable
        }
    }

    private static let files = DispatchQueue(label: "io.github.arve.kvil.wiim.files", qos: .userInitiated)
    /// Nil if the file can be read. Can be slow on a network share.
    private func fault(_ url: URL) async -> TrackFault? {
        await withCheckedContinuation { [directory] done in
            Self.files.async {
                let isFine = FileManager.default.isReadableFile(atPath: url.path)
                done.resume(
                    returning: isFine
                        ? nil : TrackFault(url, hasNetwork: { directory.hasNetwork(from: nil) }))
            }
        }
    }
}
