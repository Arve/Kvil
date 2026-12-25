import Foundation
import os

public struct SharingState: Equatable, Sendable {
    /// Sharing can be turned on only where Musica would know the network again.
    public var isPossible = false
    /// The user has turned sharing on here.
    public var isOn = false
    /// It is on, but could not be started.
    public var hasFailed = false
    public init() {}
}

/// Shares the library with WiiM devices. Faked in tests (TEST-001).
public protocol LibrarySharing: Sendable {
    var state: SharingState { get }
    /// Yields when the state changes. For one reader.
    func changes() -> AsyncStream<Void>
    func setOn(_ isOn: Bool)
}

/// The UPnP Media Server (WIIM-001). Runs only on networks where the user turned it on, and answers
/// only the WiiM devices that Musica itself has found (SRV-002, SRV-003). Others get no answer.
public final class LibraryServer: LibrarySharing {
    /// The network addresses of the WiiM devices that Musica can play to.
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
        /// Devices whose ignored searches are in the log already.
        var ignored: Set<String> = []
    }
    private enum Key {
        static let networks = "sharingNetworks"
        static let server = "sharingServer"
    }
    private static let log = Logger(subsystem: "local.musica.app", category: "server")

    private let locked: OSAllocatedUnfairLock<State>
    private let defaults: OSAllocatedUnfairLock<UserDefaults>
    private let networks: any NetworkSource
    private let searches: any SearchListener
    private let players: Players
    /// The shortest time between two rounds of asking for the players' addresses.
    private let patience: Duration
    /// Stays the same, so that players recognise the server.
    let id: String
    private let http: HTTPServer
    private let stream = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let work = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let questions = AsyncStream.makeStream(
        of: Void.self, bufferingPolicy: .bufferingNewest(1))

    public convenience init(defaults: UserDefaults = .standard, players: @escaping Players) {
        self.init(
            defaults: defaults, networks: SystemNetwork(), searches: SearchSocket(),
            players: players)
    }

    init(
        defaults: UserDefaults, networks: any NetworkSource, searches: any SearchListener,
        patience: Duration = .seconds(5), players: @escaping Players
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
        self.patience = patience
        http = HTTPServer { request in
            guard let host = request.host,
                locked.withLock({ $0.policy.isOpen && $0.players.contains(host) })
            else { return .silence }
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
        locked.withLock { locked in
            var state = SharingState()
            if case .networks = locked.policy.place { state.isPossible = true }
            state.isOn = locked.policy.isOpen
            state.hasFailed = state.isOn && locked.hasFailed
            return state
        }
    }
    public func changes() -> AsyncStream<Void> { stream.stream }
    public func setOn(_ isOn: Bool) { change { $0.policy.setOpen(isOn) } }

    // MARK: - Running

    private func change(_ change: @Sendable (inout State) -> Void) {
        let (old, new) = locked.withLock { state in
            let old = state.policy
            change(&state)
            return (old, state.policy)
        }
        guard old != new else { return }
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

    /// Players repeat their searches every few seconds, so a WiiM that is not known yet, or has a new
    /// address, gets its answer the next time.
    private func heard(_ data: Data, _ host: String, _ port: UInt16) {
        guard let search = ServerSearch(data) else { return }
        let matches = search.matches(server: id)
        guard !matches.isEmpty else { return }
        questions.continuation.yield()
        let server = locked.withLock {
            $0.policy.isOpen && $0.players.contains(host) ? $0.port : nil
        }
        guard let server, let local = IPv4.localAddress(towards: host) else {
            let isNew = locked.withLock { $0.ignored.count < 50 && $0.ignored.insert(host).inserted }
            if isNew {
                Self.log.notice("ignored a search for \(search.target, privacy: .public) from \(search.client ?? "a device that does not say what it is", privacy: .public)")
            }
            return
        }
        Self.log.notice("answered a search for \(search.target, privacy: .public)")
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
