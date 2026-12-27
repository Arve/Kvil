import Foundation
import Network
import os

public struct FoundWiiM: Equatable, Sendable {
    /// Stable across restarts and new addresses.
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The WiiM devices on the network. Faked in tests (TEST-001).
public protocol WiiMDirectory: Sendable {
    var devices: [FoundWiiM] { get }
    /// macOS does not let Kvil use the local network.
    var isBlocked: Bool { get }
    /// Whether Kvil looks for devices here. It does not on an unknown network until `scan`.
    var search: DeviceSearch { get }
    /// Looks for devices on the current network, although it is unknown (WIIM-030).
    func scan()
    /// The user chose a device, so from now on Kvil looks for devices on this network by itself.
    func remember()
    /// Yields when any of them changes.
    func changes() -> AsyncStream<Void>
    func open(_ id: String) async throws -> WiiMDevice
    /// Whether this Mac is on a network, and still has the address it reached a device from.
    func hasNetwork(from address: String?) -> Bool
    /// The names of the devices by network address, as far as they answer.
    func addresses() async -> [String: String]
    /// Whether this Mac is on another network than the one it reached a device from.
    func hasMoved(from address: String) -> Bool
    /// Hides a device that does not answer, until it is announced again.
    func forget(_ id: String)
}

/// Finds devices with Bonjour (WIIM-003). Browsing sends nothing to the devices themselves.
/// On an unknown network it sends nothing at all until the user asks (WIIM-030).
public final class WiiMFinder: WiiMDirectory {
    public static let service = "_linkplay._tcp"
    public static let prefix = "wiim:"

    private struct State {
        var browser: NWBrowser?
        var found: [String: (name: String, endpoint: NWEndpoint)] = [:]
        var isBlocked = false
        var permission: SearchPermission
    }
    private let state: OSAllocatedUnfairLock<State>
    private let stream = AsyncStream.makeStream(
        of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let queue = DispatchQueue(label: "io.github.arve.kvil.wiim.finder")

    private static let log = Logger(subsystem: "io.github.arve.kvil", category: "wiim")
    private let service: String

    private let networks: any NetworkSource
    private let defaults: OSAllocatedUnfairLock<UserDefaults>
    static let knownNetworks = "knownNetworks"

    public init(
        service: String = WiiMFinder.service, networks: any NetworkSource = SystemNetwork(),
        defaults: UserDefaults = .standard
    ) {
        self.service = service
        self.networks = networks
        self.defaults = OSAllocatedUnfairLock(uncheckedState: defaults)
        let known = Set(defaults.stringArray(forKey: Self.knownNetworks) ?? [])
        state = OSAllocatedUnfairLock(
            uncheckedState: State(permission: SearchPermission(known: known, place: networks.place)))
        networks.onChange { [weak self] in self?.queue.async { [weak self] in self?.moved() } }
        // The network may have changed just before the line above.
        queue.async { [weak self] in
            self?.moved()
            self?.browse()
        }
    }
    deinit { state.withLockUnchecked { $0.browser }?.cancel() }

    public var devices: [FoundWiiM] {
        state.withLockUnchecked { $0.found.map { FoundWiiM(id: $0.key, name: $0.value.name) } }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
    public var isBlocked: Bool { state.withLockUnchecked { $0.isBlocked } }
    public var search: DeviceSearch { state.withLockUnchecked { $0.permission.search } }
    public func changes() -> AsyncStream<Void> { stream.stream }

    public func scan() {
        queue.async { [weak self] in
            guard let self else { return }
            state.withLockUnchecked { $0.permission.request() }
            browse()
            stream.continuation.yield()
        }
    }

    public func remember() {
        let known = state.withLockUnchecked { $0.permission.remember() ? $0.permission.known : nil }
        guard let known else { return }
        defaults.withLockUnchecked { $0.set(known.sorted(), forKey: Self.knownNetworks) }
        stream.continuation.yield()
    }

    /// On `queue`. Anything found on the network before is forgotten.
    private func moved() {
        let place = networks.place
        let old: NWBrowser?? = state.withLockUnchecked { state in
            guard state.permission.place != place else { return nil }
            state.permission.move(to: place)
            defer { (state.browser, state.found, state.isBlocked) = (nil, [:], false) }
            return .some(state.browser)
        }
        guard let old else { return }
        old?.cancel()
        browse()
        stream.continuation.yield()
    }

    public func open(_ id: String) async throws -> WiiMDevice {
        guard let endpoint = state.withLockUnchecked({ $0.found[id]?.endpoint }) else {
            throw WiiMError.notUnderstood
        }
        let host = try await Self.address(of: endpoint, on: queue)
        let usual = WiiMDevice.usualAddresses(host)
        return try await WiiMDevice(descriptions: usual.descriptions, apis: usual.apis)
    }

    public func addresses() async -> [String: String] {
        let found = state.withLockUnchecked { $0.found.values.map { ($0.name, $0.endpoint) } }
        var addresses: [String: String] = [:]
        for (name, endpoint) in found {
            if let host = try? await Self.address(of: endpoint, on: queue) { addresses[host] = name }
        }
        return addresses
    }

    public func hasNetwork(from address: String?) -> Bool { LocalNetwork.isConnected(from: address) }

    public func hasMoved(from address: String) -> Bool { LocalNetwork.hasMoved(from: address) }

    public func forget(_ id: String) {
        state.withLockUnchecked { _ = $0.found.removeValue(forKey: id) }
        stream.continuation.yield()
        // A new search reports the device again if it is still there.
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.browse() }
    }

    /// On `queue`.
    private func browse() {
        let permission = state.withLockUnchecked { $0.permission }
        let place = switch permission.place {
        case .none: "no network"
        case .unidentified: "a network that cannot be recognised"
        case .networks: "a network with a router"
        }
        Self.log.notice("on \(place, privacy: .public), search: \(String(describing: permission.search), privacy: .public)")
        guard permission.allowsSearch else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: service, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(.dns(let code)) where code == Self.policyDenied: self?.set(isBlocked: true)
            case .ready: self?.set(isBlocked: false)
            case .failed:
                self?.queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.browse() }
            default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            guard let self, let browser else { return }
            var found: [String: (name: String, endpoint: NWEndpoint)] = [:]
            for result in results {
                guard case .service(let name, _, _, _) = result.endpoint else { continue }
                var id = name
                if case .bonjour(let record) = result.metadata, let uuid = record["uuid"] { id = uuid }
                found[Self.prefix + id] = (name, result.endpoint)
            }
            state.withLockUnchecked { if $0.browser === browser { $0.found = found } }
            stream.continuation.yield()
        }
        let old = state.withLockUnchecked { state in
            defer { state.browser = browser }
            return state.browser
        }
        old?.cancel()
        browser.start(queue: queue)
    }

    private static let policyDenied: DNSServiceErrorType = -65570

    private func set(isBlocked: Bool) {
        let isNew = state.withLockUnchecked { state in
            defer { state.isBlocked = isBlocked }
            return state.isBlocked != isBlocked
        }
        if isNew { stream.continuation.yield() }
    }

    /// Bonjour gives a name. Connecting to it is how the Network framework tells the address.
    private static func address(of endpoint: NWEndpoint, on queue: DispatchQueue) async throws -> String {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = Connection(NWConnection(to: endpoint, using: parameters))
        let late = DispatchWorkItem { connection.close() }
        queue.asyncAfter(deadline: .now() + 5, execute: late)
        defer {
            late.cancel()
            connection.close()
        }
        try await connection.open(on: queue)
        guard case .hostPort(let host, _)? = connection.raw.currentPath?.remoteEndpoint else {
            throw WiiMError.notUnderstood
        }
        return HTTPClient.text(host)
    }
}
