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
/// Every device there can see that Kvil exists. Only devices that the user has allowed can see the
/// library, and that goes for a WiiM too, because any device can call itself one (SRV-003).
public final class LibraryServer: LibrarySharing {
    private struct State {
        var policy: SharingPolicy
        /// Where the running server can be reached.
        var port: UInt16?
        /// The network that the running server was started on.
        var startedAt: NetworkPlace?
        var hasFailed = false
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
    private let http: HTTPServer
    private let access: DeviceAccess
    private let stream = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let work = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))

    public convenience init(defaults: UserDefaults = .standard) {
        self.init(
            defaults: defaults, networks: SystemNetwork(), searches: SearchSocket(),
            identify: { await Neighbours.id(of: $0) }, name: { await Neighbours.name(of: $0) },
            isNear: { LocalNetwork.isNear($0) })
    }

    init(
        defaults: UserDefaults, networks: any NetworkSource, searches: any SearchListener,
        holding: Duration = .seconds(30),
        identify: @escaping DeviceAccess.Lookup, name: @escaping DeviceAccess.Lookup,
        isNear: @escaping @Sendable (_ host: String) -> Bool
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
        self.isNear = isNear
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
                let isAllowed = await access.isAllowed(
                    host, asks: ServerDescription.isBrowsing(request))
                guard isOpen() else { return .silence }
                guard isAllowed else { return ServerDescription.accessDenied }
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
        change { $0.policy.place = place }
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
        guard let search = ServerSearch(data) else { return }
        let matches = search.matches(server: id)
        guard !matches.isEmpty else { return }
        let server = locked.withLock { $0.policy.isOpen ? $0.port : nil }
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
