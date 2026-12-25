import Foundation

/// A device on the network that has asked for a music server, or a WiiM that Musica knows.
public struct SharingDevice: Identifiable, Equatable, Sendable {
    /// Made from its hardware address, so that it survives a new network address.
    public var id: String
    public var name: String
    /// Nil if it has not been seen since Musica started.
    public var address: String?
    public var isApproved: Bool
}

/// What the user allows (SRV-002, SRV-003, D-067). Everything is closed unless listed here.
struct SharingPolicy: Equatable, Sendable {
    /// Too many devices would only come from somebody making them up.
    static let limit = 50

    var place = NetworkPlace.none
    private(set) var networks: Set<String>
    private(set) var approved: [String: String]
    private var seen: [String: SharingDevice] = [:]

    init(networks: Set<String> = [], approved: [String: String] = [:]) {
        self.networks = networks
        self.approved = approved
    }

    /// The server runs only here. Every network that this Mac is on must have sharing turned on.
    var isOpen: Bool {
        guard case .networks(let here) = place else { return false }
        return here.isSubset(of: networks)
    }
    func allows(_ device: String) -> Bool { isOpen && approved[device] != nil }

    var devices: [SharingDevice] {
        var all = seen
        for (id, name) in approved where all[id] == nil {
            all[id] = SharingDevice(id: id, name: name, address: nil, isApproved: true)
        }
        return all.values
            .map {
                var device = $0
                device.isApproved = approved[$0.id] != nil
                return device
            }
            .sorted { ($0.isApproved ? 0 : 1, $0.name, $0.id) < ($1.isApproved ? 0 : 1, $1.name, $1.id) }
    }

    mutating func move(to new: NetworkPlace) {
        guard new != place else { return }
        if new != .none { seen = [:] }
        place = new
    }
    mutating func setOpen(_ isOpen: Bool) {
        guard case .networks(let here) = place else { return }
        if isOpen { networks.formUnion(here) } else { networks.subtract(here) }
    }
    /// - Parameter name: The device's own name if Musica knows it. Better than the address.
    mutating func see(_ id: String, name: String?, at address: String) {
        guard isOpen, seen[id] != nil || seen.count < Self.limit else { return }
        let name = name ?? approved[id] ?? seen[id]?.name ?? "Device at \(address)"
        seen[id] = SharingDevice(id: id, name: name, address: address, isApproved: false)
        if approved[id] != nil { approved[id] = name }
    }
    mutating func approve(_ id: String, _ isApproved: Bool) {
        if !isApproved {
            if let name = approved.removeValue(forKey: id), seen[id] == nil {
                // Still listed, so that a mistake can be undone.
                seen[id] = SharingDevice(id: id, name: name, address: nil, isApproved: false)
            }
        } else if let device = seen[id] {
            approved[id] = device.name
        }
    }
}
