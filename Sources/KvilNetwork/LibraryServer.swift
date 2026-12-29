import Foundation
import os

public struct SharingState: Equatable, Sendable {
    /// Sharing can be turned on only where Kvil would know the network again.
    public var isPossible = false
    /// The user has turned sharing on here.
    public var isOn = false
    /// It is on, but could not be started.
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
    func answer(_ device: DeviceQuestion.ID, isAllowed: Bool)
    /// Kvil asks again for every device.
    func forgetAnswers()
}

/// The UPnP Media Server (WIIM-001). Runs only on networks where the user turned it on (SRV-002).
/// Every device there can see that Kvil exists. Only the WiiM devices that Kvil itself has found,
/// and devices that the user has allowed, can see the library (SRV-003).
public final class LibraryServer: LibrarySharing {
    /// The network addresses of the WiiM devices that Kvil can play to.
    public typealias Players = @Sendable () async -> Set<String>
    private struct State {
        var policy: SharingPolicy
        /// Where the running server can be reached.
        var port: UInt16?
        /// The network that the running server was started on.
        var startedAt: NetworkPlace?
        var hasFailed = false
        var players: Set<String> = []
        var askedAt: ContinuousClock.Instant?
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
    private let players: Players
    private let isNear: @Sendable (_ host: String) -> Bool
    /// The shortest time between two rounds of asking for the players' addresses.
    private let patience: Duration
    /// Stays the same, so that players recognise the server.
    let id: String
    private let http: HTTPServer
    private let access: DeviceAccess
    private let stream = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let work = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let questions = AsyncStream.makeStream(
        of: Void.self, bufferingPolicy: .bufferingNewest(1))

    public convenience init(defaults: UserDefaults = .standard, players: @escaping Players) {
        self.init(
            defaults: defaults, networks: SystemNetwork(), searches: SearchSocket(),
            identify: { await Neighbours.id(of: $0) }, name: { await Neighbours.name(of: $0) },
            isNear: { LocalNetwork.isNear($0) }, players: players)
    }

    init(
        defaults: UserDefaults, networks: any NetworkSource, searches: any SearchListener,
        patience: Duration = .seconds(5), holding: Duration = .seconds(30),
        identify: @escaping DeviceAccess.Lookup, name: @escaping DeviceAccess.Lookup,
        isNear: @escaping @Sendable (_ host: String) -> Bool, players: @escaping Players
    ) {
        let id = defaults.string(forKey: Key.server) ?? UUID().uuidString.lowercased()
        defaults.set(id, forKey: Key.server)
        let policy = SharingPolicy(
            place: networks.place,
            networks: Set(defaults.stringArray(forKey: Key.networks) ?? []))
        let locked = OSAllocatedUnfairLock(uncheckedState: State(policy: policy))
        self.locked = locked
        self.id = id
        self.defaults = OSAllocatedUnfairLock(uncheckedState: defaults)
        self.networks = networks
        self.searches = searches
        self.players = players
        self.isNear = isNear
        self.patience = patience
        let changed = stream.continuation
        let access = DeviceAccess(
            defaults: defaults, holding: holding, identify: identify, name: name,
            changed: { changed.yield() })
        self.access = access
        // Also a VPN leads to this Mac, but only the networks themselves are shared with (D-091).
        http = HTTPServer(accepts: { $0.map(isNear) ?? false }) { request in
            let isOpen: @Sendable () -> Bool = { locked.withLock { $0.policy.isOpen } }
            guard let host = request.host, isOpen() else { return .silence }
            guard request.isMeantForThisAddress else {
                Self.log.notice("refused a request that was meant for another address")
                return .silence
            }
            if !ServerDescription.isPublic(request) {
                // An answer from the user counts first, also for a WiiM. Nobody is asked about one that
                // Kvil just has not looked up yet.
                let isAllowed = await access.isAllowed(
                    host, asks: ServerDescription.isBrowsing(request),
                    unless: {
                        if locked.withLock({ $0.players.contains(host) }) { return true }
                        return await players().contains(host)
                    })
                guard isOpen() else { return .silence }
                guard isAllowed else { return ServerDescription.accessDenied }
            }
            Self.log.notice("\(request.method, privacy: .public) \(request.path, privacy: .public)")
            return ServerDescription.answer(request, server: id)
        }
        networks.onChange { [weak self] in self?.moved() }
        let (jobs, asked) = (work.stream, questions.stream)
        Task { [weak self] in
            for await _ in jobs { await self?.reconcile() }
        }
        Task { [weak self] in
            for await _ in asked { await self?.findPlayers() }
        }
        moved()
        work.continuation.yield()
    }
    deinit {
        work.continuation.finish()
        questions.continuation.finish()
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
    public func answer(_ device: DeviceQuestion.ID, isAllowed: Bool) {
        access.answer(device, isAllowed)
    }
    public func forgetAnswers() { access.forget() }

    // MARK: - Running

    private func change(_ change: @Sendable (inout State) -> Void) {
        let (old, new) = locked.withLock { state in
            let old = state.policy
            change(&state)
            return (old, state.policy)
        }
        guard old != new else { return }
        // Whoever was asking is on a network that is closed now.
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
        change {
            // An address means something else on another network.
            if $0.policy.place != place { ($0.players, $0.askedAt) = ([], nil) }
            $0.policy.place = place
        }
    }

    /// Starts or stops what the rules ask for. One at a time.
    private func reconcile() async {
        // Starting again would break off what a WiiM is fetching.
        guard locked.withLock({ !$0.policy.isOpen || $0.startedAt != $0.policy.place }) else { return }
        searches.stop()
        http.stop()
        let place = locked.withLock { state in
            (state.port, state.startedAt, state.hasFailed) = (nil, nil, false)
            return state.policy.isOpen ? state.policy.place : nil
        }
        guard let place else {
            Self.log.notice("not sharing")
            return
        }
        do {
            let port = try await http.start()
            locked.withLock { $0.port = port }
            try searches.start { [weak self] data, host, port in self?.heard(data, host, port) }
            locked.withLock { $0.startedAt = place }
            questions.continuation.yield()
            Self.log.notice("sharing")
        } catch {
            http.stop()
            locked.withLock { ($0.port, $0.hasFailed) = (nil, true) }
            Self.log.error("could not share: \(error, privacy: .public)")
        }
        stream.continuation.yield()
    }

    /// Every device on an open network gets an answer (D-069).
    private func heard(_ data: Data, _ host: String, _ port: UInt16) {
        guard isNear(host), let search = ServerSearch(data) else { return }
        let matches = search.matches(server: id)
        guard !matches.isEmpty else { return }
        questions.continuation.yield()
        let server = locked.withLock { $0.policy.isOpen ? $0.port : nil }
        guard let server, let local = IPv4.localAddress(towards: host) else { return }
        Self.log.info("answered a search for \(search.target, privacy: .public)")
        for match in matches {
            searches.send(
                ServerSearch.answer(
                    match, server: id, location: "http://\(local):\(server)/description.xml"),
                to: host, port)
        }
    }

    private func findPlayers() async {
        let place = locked.withLock { state -> NetworkPlace? in
            if let askedAt = state.askedAt, ContinuousClock.now - askedAt < patience { return nil }
            state.askedAt = .now
            return state.policy.isOpen ? state.policy.place : nil
        }
        guard let place else { return }
        let found = await players()
        locked.withLock { state in
            // A WiiM that misses one question while it fetches music must not be cut off.
            guard state.policy.place == place, !found.isEmpty else { return }
            state.players = found
        }
    }
}
