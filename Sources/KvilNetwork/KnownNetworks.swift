import CryptoKit
import Foundation
import SystemConfiguration
import os

/// Where this Mac is, as far as macOS can tell.
public enum NetworkPlace: Equatable, Sendable {
    case none
    /// On a network without a router that can be recognised, or one that macOS is still joining.
    case unidentified
    /// One or more networks, each recognised by its router. Names are easy to copy, so they do not
    /// count.
    case networks(Set<String>)

    static func isTunnel(_ interface: String) -> Bool {
        ["utun", "ipsec", "ppp", "lo"].contains(where: interface.hasPrefix)
    }

    /// - Parameter services: The IPv4 state of each network service in macOS.
    init(services: [[String: Any]]) {
        var found: Set<String> = []
        var isComplete = true
        for service in services {
            // Tunnels run on top of a network that is judged by itself.
            let interface = service["InterfaceName"] as? String ?? ""
            guard !Self.isTunnel(interface) else { continue }
            let addresses = service["Addresses"] as? [String] ?? []
            guard addresses.contains(where: { !$0.hasPrefix("169.254.") }) else { continue }
            if let router = service["ARPResolvedHardwareAddress"] as? String, !router.isEmpty {
                let hash = SHA256.hash(data: Data(router.lowercased().utf8))
                found.insert(hash.map { String(format: "%02x", $0) }.joined())
            } else {
                isComplete = false
            }
        }
        self = !isComplete ? .unidentified : found.isEmpty ? .none : .networks(found)
    }
}

/// Tells where this Mac is. Faked in tests (TEST-001).
public protocol NetworkSource: Sendable {
    var place: NetworkPlace { get }
    /// Called on any queue, until the source is gone.
    func onChange(_ handler: @escaping @Sendable () -> Void)
}

/// Asks macOS only. Sends nothing to the network.
public final class SystemNetwork: NetworkSource {
    private static let pattern = "State:/Network/Service/[^/]+/IPv4"
    private final class Handler: Sendable {
        let call = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
    }
    private let handler = Handler()
    private let store: OSAllocatedUnfairLock<SCDynamicStore?>

    public init() {
        var context = SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { UnsafeRawPointer(Unmanaged<Handler>.fromOpaque($0).retain().toOpaque()) },
            release: { Unmanaged<Handler>.fromOpaque($0).release() }, copyDescription: nil)
        let store = SCDynamicStoreCreate(
            nil, "Kvil" as CFString,
            { _, _, info in
                guard let info else { return }
                Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue().call.withLock { $0 }?()
            }, &context)
        if let store {
            SCDynamicStoreSetNotificationKeys(store, nil, [Self.pattern] as CFArray)
            SCDynamicStoreSetDispatchQueue(store, DispatchQueue(label: "io.github.arve.kvil.network"))
        }
        self.store = OSAllocatedUnfairLock(uncheckedState: store)
    }
    deinit {
        store.withLockUnchecked { if let store = $0 { SCDynamicStoreSetDispatchQueue(store, nil) } }
    }

    public var place: NetworkPlace {
        store.withLockUnchecked { store in
            guard let store,
                let values = SCDynamicStoreCopyMultiple(store, nil, [Self.pattern] as CFArray)
            else { return .unidentified }
            return NetworkPlace(
                services: (values as? [String: [String: Any]] ?? [:]).values.map { $0 })
        }
    }

    /// The interfaces that `place` is about, such as "en0". Those of virtual machines are not among
    /// them.
    static func interfaces() -> Set<String> {
        guard let store = SCDynamicStoreCreate(nil, "Kvil" as CFString, nil, nil),
            let values = SCDynamicStoreCopyMultiple(store, nil, [pattern] as CFArray)
        else { return [] }
        let names = (values as? [String: [String: Any]] ?? [:]).values
            .compactMap { $0["InterfaceName"] as? String }
        return Set(names.filter { !NetworkPlace.isTunnel($0) })
    }

    public func onChange(_ handler: @escaping @Sendable () -> Void) {
        self.handler.call.withLock { $0 = handler }
    }
}

/// Whether Kvil looks for devices on the network this Mac is on (WIIM-030).
public enum DeviceSearch: Sendable {
    /// The network is known, or there is none.
    case automatic
    /// The network is unknown, and the user has not asked for a search. Nothing is sent.
    case waiting
    /// The user asked for a search on an unknown network.
    case requested
}

/// The rules for when to look for devices (D-066).
struct SearchPermission {
    private(set) var known: Set<String>
    private(set) var place = NetworkPlace.none
    private var requested: NetworkPlace?

    init(known: Set<String>, place: NetworkPlace) {
        self.known = known
        self.place = place
    }

    var search: DeviceSearch {
        switch place {
        case .none: return .automatic
        case .networks(let networks) where networks.isSubset(of: known): return .automatic
        default: return requested == place ? .requested : .waiting
        }
    }
    var allowsSearch: Bool { place != .none && search != .waiting }

    mutating func move(to new: NetworkPlace) {
        // The same network after a short loss needs no new request, if it is certain to be the same.
        if new == .none ? requested == .unidentified : requested != new { requested = nil }
        place = new
    }
    mutating func request() { if place != .none { requested = place } }
    /// The user chose a device here. Returns whether the network was new.
    mutating func remember() -> Bool {
        guard search == .requested, case .networks(let networks) = place else { return false }
        known.formUnion(networks)
        return true
    }
}
