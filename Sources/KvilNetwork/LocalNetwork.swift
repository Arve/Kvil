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
    static func addresses() -> Set<String> {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: Set<String> = []
        for entry in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let item = entry?.pointee, let address = item.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET)
            else { continue }
            let flags = Int32(bitPattern: item.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0,
                flags & (IFF_LOOPBACK | IFF_POINTOPOINT) == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
                NI_NUMERICHOST) == 0
            else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if !text.hasPrefix("169.254.") { found.insert(text) }
        }
        return found
    }
}
