import Foundation
import os

public struct SharingState: Equatable, Sendable {
    /// Sharing can be turned on only where Kvil would know the network again.
    public var isPossible = false
    /// The user has turned sharing on here.
    public var isOn = false
    /// It is on, but not working right now. Kvil tries again by itself.
    public var hasFailed = false
    /// A device that waits for the user's answer.
    public var question: DeviceQuestion?
    /// How many devices the user has answered for.
    public var answered = 0
    public init() {}
}

/// Shares the library with other devices. Faked in tests (TEST-001).
public protocol LibrarySharing: Sendable {
    var state: SharingState { get }
    /// Yields when the state changes. For one reader.
    func changes() -> AsyncStream<Void>
    func setOn(_ isOn: Bool)
    /// Stops sharing for now, without changing what the user has turned on (SRV-001).
    func setPaused(_ isPaused: Bool)
    func answer(_ device: DeviceQuestion.ID, isAllowed: Bool)
    /// Kvil asks again for every device.
    func forgetAnswers()
}

/// The UPnP Media Server (WIIM-001). Runs only on networks where the user turned it on (SRV-002).
/// Every device there can see that Kvil exists. Only devices that the user has allowed can see the
/// library, and that goes for a WiiM too, because any device can call itself one (SRV-003).
public final class LibraryServer: LibrarySharing {
    private struct State {
        var policy: SharingPolicy
        var isPaused: Bool
        var isOpen: Bool { policy.isOpen && !isPaused }
        /// Where the running server can be reached.
        var port: UInt16?
        /// The network that the running server was started on.
        var startedAt: NetworkPlace?
        var hasFailed = false
        /// Tries in a row that did not work.
        var failures = 0
        var retry: Task<Void, Never>?
    }
    private enum Key {
        static let networks = "sharingNetworks"
        static let server = "sharingServer"
    }
    private static let log = Logger(subsystem: "io.github.arve.kvil", category: "server")

    private let locked: OSAllocatedUnfairLock<State>
    private let defaults: OSAllocatedUnfairLock<UserDefaults>
    private let networks: any NetworkSource
    private let searches: any SearchListener
    private let isNear: @Sendable (_ host: String) -> Bool
    /// Stays the same, so that players recognise the server.
    let id: String
    let http: HTTPServer
    /// How long to wait before each new try after a failure. The last one is repeated.
    private let retries: [Duration]
    private let access: DeviceAccess
    private let stream = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let work = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))

    /// Paused until `setPaused(false)`.
    public convenience init(defaults: UserDefaults = .standard, library: any ServedLibrary) {
        self.init(
            defaults: defaults, library: library, isPaused: true, networks: SystemNetwork(), searches: SearchSocket(),
            identify: { await Neighbours.id(of: $0) }, name: { await Neighbours.name(of: $0) },
            isNear: { LocalNetwork.isNear($0) })
    }

    init(
        defaults: UserDefaults, library: (any ServedLibrary)? = nil, isPaused: Bool = false,
        networks: any NetworkSource, searches: any SearchListener,
        holding: Duration = .seconds(30), retries: [Duration] = [.seconds(5), .seconds(30), .seconds(60)],
        identify: @escaping DeviceAccess.Lookup, name: @escaping DeviceAccess.Lookup,
        isNear: @escaping @Sendable (_ host: String) -> Bool
    ) {
        let id = defaults.string(forKey: Key.server) ?? UUID().uuidString.lowercased()
        defaults.set(id, forKey: Key.server)
        let policy = SharingPolicy(
            place: networks.place,
            networks: Set(defaults.stringArray(forKey: Key.networks) ?? []))
        let locked = OSAllocatedUnfairLock(uncheckedState: State(policy: policy, isPaused: isPaused))
        self.locked = locked
        self.id = id
        self.defaults = OSAllocatedUnfairLock(uncheckedState: defaults)
        self.networks = networks
        self.searches = searches
        self.isNear = isNear
        self.retries = retries
        let again = work.continuation
        let changed = stream.continuation
        let access = DeviceAccess(
            defaults: defaults, holding: holding, identify: identify, name: name,
            changed: { changed.yield() })
        self.access = access
        // Also a VPN leads to this Mac, but only the networks themselves are shared with (D-091).
        http = HTTPServer(
            accepts: { $0.map(isNear) ?? false },
            onLoss: {
                locked.withLock { ($0.port, $0.startedAt, $0.hasFailed) = (nil, nil, true) }
                Self.retry(locked, after: retries, again)
                changed.yield()
            }
        ) { request in
            let isOpen: @Sendable () -> Bool = { locked.withLock { $0.isOpen } }
            guard let host = request.host, isOpen() else { return .silence }
            guard request.isMeantForThisAddress else {
                Self.log.notice("refused a request that was meant for another address")
                return .silence
            }
            var isAllowed = false
            if ServerDescription.isPublic(request) {
                if ServerDescription.isAskingForVersion(request) {
                    isAllowed = await access.isAllowed(host, asks: false)
                }
            } else {
                isAllowed = await access.isAllowed(
                    host, asks: ServerDescription.isWorthAsking(request))
                guard isOpen() else { return .silence }
                guard isAllowed else { return ServerDescription.accessDenied }
            }
            Self.log.notice("asked for \(ServerDescription.kind(request), privacy: .public)")
            return await ServerDescription.answer(
                request, server: id, library: isAllowed ? library : nil)
        }
        networks.onChange { [weak self] in self?.moved() }
        let jobs = work.stream
        Task { [weak self] in
            for await _ in jobs { await self?.reconcile() }
        }
        moved()
        work.continuation.yield()
    }
    deinit {
        work.continuation.finish()
        locked.withLock { $0.retry?.cancel() }
        searches.stop()
        http.stop()
    }

    // MARK: - LibrarySharing

    public var state: SharingState {
        let (question, answered) = access.state
        return locked.withLock { locked in
            var state = SharingState()
            (state.question, state.answered) = (question, answered)
            if case .networks = locked.policy.place { state.isPossible = true }
            state.isOn = locked.policy.isOpen
            state.hasFailed = state.isOn && locked.hasFailed
            return state
        }
    }
    public func changes() -> AsyncStream<Void> { stream.stream }
    public func setOn(_ isOn: Bool) { change { $0.policy.setOpen(isOn) } }
    public func setPaused(_ isPaused: Bool) { change { $0.isPaused = isPaused } }
    public func answer(_ device: DeviceQuestion.ID, isAllowed: Bool) {
        access.answer(device, isAllowed)
    }
    public func forgetAnswers() { access.forget() }

    // MARK: - Running

    private func change(_ change: @Sendable (inout State) -> Void) {
        let (old, new, isSame) = locked.withLock { state in
            let (old, wasPaused) = (state.policy, state.isPaused)
            change(&state)
            return (old, state.policy, old == state.policy && wasPaused == state.isPaused)
        }
        guard !isSame else { return }
        // Whoever was asking cannot reach Kvil now, or could not before.
        access.withdraw()
        if old.networks != new.networks {
            defaults.withLockUnchecked { $0.set(new.networks.sorted(), forKey: Key.networks) }
        }
        work.continuation.yield()
        stream.continuation.yield()
    }

    /// The rules follow the network at once, before anything has been stopped.
    private func moved() {
        let place = networks.place
        change { $0.policy.place = place }
    }

    /// Starts or stops what the rules ask for. One at a time.
    private func reconcile() async {
        // Starting again would break off what a WiiM is fetching.
        guard locked.withLock({ !$0.isOpen || $0.startedAt != $0.policy.place || $0.port == nil })
        else { return }
        searches.stop()
        http.stop(keepsPort: true)
        let place = locked.withLock { state in
            state.retry?.cancel()
            (state.port, state.startedAt, state.retry) = (nil, nil, nil)
            return state.isOpen ? state.policy.place : nil
        }
        guard let place else {
            locked.withLock { ($0.hasFailed, $0.failures) = (false, 0) }
            Self.log.notice("not sharing")
            return
        }
        do {
            let port = try await http.start()
            locked.withLock { $0.port = port }
            try searches.start { [weak self] data, host, port in self?.heard(data, host, port) }
            locked.withLock { ($0.startedAt, $0.hasFailed, $0.failures) = (place, false, 0) }
            Self.log.notice("sharing")
        } catch {
            http.stop()
            locked.withLock { ($0.port, $0.hasFailed) = (nil, true) }
            Self.log.error("could not share: \(error, privacy: .public)")
            Self.retry(locked, after: retries, work.continuation)
        }
        stream.continuation.yield()
    }

    private static func retry(
        _ locked: OSAllocatedUnfairLock<State>, after waits: [Duration],
        _ work: AsyncStream<Void>.Continuation
    ) {
        locked.withLock { state in
            let wait = waits[min(state.failures, waits.count - 1)]
            state.failures += 1
            state.retry?.cancel()
            state.retry = Task {
                try? await Task.sleep(for: wait)
                if !Task.isCancelled { work.yield() }
            }
        }
    }

    /// Every device on an open network gets an answer (D-069).
    private func heard(_ data: Data, _ host: String, _ port: UInt16) {
        guard let search = ServerSearch(data) else { return }
        let matches = search.matches(server: id)
        guard !matches.isEmpty else { return }
        let server = locked.withLock { $0.isOpen ? $0.port : nil }
        // Last, because it looks up the Mac's networks, and most messages are not for Kvil (PERF-004).
        guard let server, isNear(host), let local = IPv4.localAddress(towards: host) else { return }
        Self.log.info("answered a search for \(search.target, privacy: .public)")
        for match in matches {
            searches.send(
                ServerSearch.answer(
                    match, server: id, location: "http://\(local):\(server)/description.xml"),
                to: host, port)
        }
    }
}
