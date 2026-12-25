import Foundation
import os

public struct SharingState: Equatable, Sendable {
    public enum Place: Sendable {
        case none
        /// Sharing cannot be turned on, because Musica would not know the network again.
        case unidentified
        case network
    }
    public var place = Place.none
    /// The user has turned sharing on here.
    public var isOn = false
    /// It is on, but could not be started.
    public var hasFailed = false
    public var devices: [SharingDevice] = []
    public init() {}
}

/// Shares the library with players on the network. Faked in tests (TEST-001).
public protocol LibrarySharing: Sendable {
    var state: SharingState { get }
    /// Yields when the state changes. For one reader.
    func changes() -> AsyncStream<Void>
    func setOn(_ isOn: Bool)
    func approve(_ device: String, _ isApproved: Bool)
    /// Names of known players by network address, offered for approval.
    func suggest(_ players: [String: String]) async
}

/// The UPnP Media Server (WIIM-001). Runs only on networks where the user turned it on, and answers
/// only devices that the user approved (SRV-002, SRV-003). Others get no answer at all.
public final class LibraryServer: LibrarySharing {
    private struct State {
        var policy: SharingPolicy
        /// Where the running server can be reached.
        var port: UInt16?
        var hasFailed = false
        /// Names of known players, by address.
        var players: [String: String] = [:]
        /// Addresses being looked up. Players repeat their searches.
        var lookups: Set<String> = []
    }
    private enum Key {
        static let networks = "sharingNetworks"
        static let devices = "sharingDevices"
        static let server = "sharingServer"
    }
    private static let log = Logger(subsystem: "local.musica.app", category: "server")

    private let locked: OSAllocatedUnfairLock<State>
    private let defaults: OSAllocatedUnfairLock<UserDefaults>
    private let networks: any NetworkSource
    private let searches: any SearchListener
    private let identify: @Sendable (String) async -> String?
    /// Stays the same, so that players recognise the server.
    let id: String
    private let http: HTTPServer
    private let stream = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let work = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))

    public convenience init(defaults: UserDefaults = .standard) {
        self.init(
            defaults: defaults, networks: SystemNetwork(), searches: SearchSocket(),
            identify: { await Neighbours.id(of: $0) })
    }

    init(
        defaults: UserDefaults, networks: any NetworkSource, searches: any SearchListener,
        identify: @escaping @Sendable (String) async -> String?
    ) {
        let id = defaults.string(forKey: Key.server) ?? UUID().uuidString.lowercased()
        defaults.set(id, forKey: Key.server)
        var policy = SharingPolicy(
            networks: Set(defaults.stringArray(forKey: Key.networks) ?? []),
            approved: defaults.dictionary(forKey: Key.devices) as? [String: String] ?? [:])
        policy.move(to: networks.place)
        let locked = OSAllocatedUnfairLock(uncheckedState: State(policy: policy))
        self.locked = locked
        self.id = id
        self.defaults = OSAllocatedUnfairLock(uncheckedState: defaults)
        self.networks = networks
        self.searches = searches
        self.identify = identify
        http = HTTPServer { request in
            guard let host = request.host, let device = await identify(host),
                locked.withLock({ $0.policy.allows(device) })
            else {
                Self.log.notice("request from a device that is not approved")
                return .silence
            }
            Self.log.notice("\(request.method, privacy: .public) \(request.path, privacy: .public)")
            return ServerDescription.answer(request, server: id)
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
        searches.stop()
        http.stop()
    }

    // MARK: - LibrarySharing

    public var state: SharingState {
        locked.withLock { locked in
            var state = SharingState()
            state.place =
                switch locked.policy.place {
                case .none: .none
                case .unidentified: .unidentified
                case .networks: .network
                }
            state.isOn = locked.policy.isOpen
            state.hasFailed = state.isOn && locked.hasFailed
            state.devices = state.isOn ? locked.policy.devices : []
            return state
        }
    }
    public func changes() -> AsyncStream<Void> { stream.stream }

    public func setOn(_ isOn: Bool) {
        change { $0.policy.setOpen(isOn) }
        let players = locked.withLock { $0.players }
        if isOn { Task { [weak self] in await self?.suggest(players) } }
    }
    public func approve(_ device: String, _ isApproved: Bool) {
        change { $0.policy.approve(device, isApproved) }
    }
    public func suggest(_ players: [String: String]) async {
        locked.withLock { $0.players = players }
        guard locked.withLock({ $0.policy.isOpen }) else { return }
        for (host, name) in players {
            if let id = await identify(host) { change { $0.policy.see(id, name: name, at: host) } }
        }
    }

    // MARK: - Running

    private func change(_ change: @Sendable (inout State) -> Void) {
        let (old, new) = locked.withLock { state in
            let old = state.policy
            change(&state)
            return (old, state.policy)
        }
        guard old != new else { return }
        if old.networks != new.networks || old.approved != new.approved {
            defaults.withLockUnchecked {
                $0.set(new.networks.sorted(), forKey: Key.networks)
                $0.set(new.approved, forKey: Key.devices)
            }
        }
        if old.isOpen != new.isOpen || old.place != new.place { work.continuation.yield() }
        stream.continuation.yield()
    }

    /// The rules follow the network at once, before anything has been stopped.
    private func moved() {
        let place = networks.place
        change {
            if $0.policy.place != place { $0.players = [:] }
            $0.policy.move(to: place)
        }
    }

    /// Starts or stops what the rules ask for. One at a time.
    private func reconcile() async {
        searches.stop()
        http.stop()
        locked.withLock { ($0.port, $0.hasFailed) = (nil, false) }
        guard locked.withLock({ $0.policy.isOpen }) else {
            Self.log.notice("not sharing")
            return
        }
        do {
            let port = try await http.start()
            locked.withLock { $0.port = port }
            try searches.start { [weak self] data, host, port in self?.heard(data, host, port) }
            Self.log.notice("sharing")
        } catch {
            http.stop()
            locked.withLock { ($0.port, $0.hasFailed) = (nil, true) }
            Self.log.error("could not share: \(error, privacy: .public)")
        }
        stream.continuation.yield()
    }

    private func heard(_ data: Data, _ host: String, _ port: UInt16) {
        guard let search = ServerSearch(data) else { return }
        let matches = search.matches(server: id)
        let isNew = locked.withLock {
            !matches.isEmpty && $0.lookups.count < SharingPolicy.limit
                && $0.lookups.insert("\(host):\(port) \(search.target)").inserted
        }
        guard isNew else { return }
        Task { [weak self] in
            guard let self else { return }
            let device = await identify(host)
            let server = locked.withLock { state -> UInt16? in
                state.lookups.remove("\(host):\(port) \(search.target)")
                return device.map(state.policy.allows) == true ? state.port : nil
            }
            guard let device else {
                Self.log.notice("search from a device that cannot be recognised")
                return
            }
            change { $0.policy.see(device, name: $0.players[host], at: host) }
            Self.log.notice("search for \(search.target, privacy: .public), \(server == nil ? "not approved" : "answered", privacy: .public)")
            guard let server, let local = Neighbours.localAddress(towards: host) else { return }
            for match in matches {
                searches.send(
                    ServerSearch.answer(
                        match, server: id, location: "http://\(local):\(server)/description.xml"),
                    to: host, port)
            }
        }
    }
}
