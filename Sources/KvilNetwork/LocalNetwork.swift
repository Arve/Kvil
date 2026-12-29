import Darwin
import Foundation

/// Whether this Mac itself is on a network. Asks macOS only and sends nothing.
public enum LocalNetwork {
    /// With the address this Mac had when it reached a device, tells whether it still has it.
    /// Without one, any address on a network will do.
    public static func isConnected(from address: String? = nil) -> Bool {
        let addresses = addresses()
        return address.map(addresses.contains) ?? !addresses.isEmpty
    }

    /// This Mac is on a network, but no longer has the address it reached a device from.
    public static func hasMoved(from address: String) -> Bool {
        let addresses = addresses()
        return !addresses.isEmpty && !addresses.contains(address)
    }

    /// The IPv4 addresses in use, without this Mac's own loopback, VPN tunnels and the addresses
    /// that macOS makes up when there is no network.
    static func addresses() -> Set<String> { Set(networks().map(\.address)) }

    /// Whether a device is on one of the networks this Mac is on, and not behind a router, on a VPN
    /// or in a virtual machine (D-091). This Mac's loopback does not count, because a program that
    /// passes on requests from elsewhere would use it.
    static func isNear(_ host: String) -> Bool {
        let interfaces = SystemNetwork.interfaces()
        return isNear(host, networks().filter { interfaces.contains($0.interface) })
    }
    static func isNear(_ host: String, _ networks: [Network]) -> Bool {
        guard let host = IPv4.number(host) else { return false }
        return networks.contains { network in
            guard let address = IPv4.number(network.address), let mask = IPv4.number(network.mask),
                mask != 0
            else { return false }
            return address & mask == host & mask
        }
    }

    struct Network {
        var interface: String
        var address: String
        var mask: String
    }
    private static func networks() -> [Network] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [Network] = []
        for entry in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let item = entry?.pointee, let address = item.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET)
            else { continue }
            let flags = Int32(bitPattern: item.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
                flags & (IFF_LOOPBACK | IFF_POINTOPOINT) == 0
            else { continue }
            let text = text(address)
            guard !text.hasPrefix("169.254.") else { continue }
            // Without a mask, the network is only the address itself.
            found.append(
                Network(
                    interface: String(cString: item.ifa_name), address: text,
                    mask: item.ifa_netmask.map(Self.text) ?? "255.255.255.255"))
        }
        return found
    }
    private static func text(_ address: UnsafeMutablePointer<sockaddr>) -> String {
        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4.text($0.pointee.sin_addr) }
    }
}
