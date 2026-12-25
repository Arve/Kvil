import CryptoKit
import Darwin
import Foundation

/// Recognises devices on the local network by their hardware address, which macOS keeps for every
/// device it has exchanged data with. macOS shows the list only to apps that may use the local
/// network. Other programs, such as test tools, get an empty one.
enum Neighbours {
    /// Nil if the device is not on the local network.
    static func id(of host: String) async -> String? {
        for attempt in 0..<4 {
            if let address = hardwareAddress(of: host) {
                return SHA256.hash(data: Data(address)).map { String(format: "%02x", $0) }.joined()
            }
            // macOS asks for the address when there is something to send. An empty packet to the port
            // that is meant for throwing things away tells the device nothing about Musica.
            if attempt == 0 { nudge(host) }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    static func hardwareAddress(of host: String) -> [UInt8]? {
        var wanted = in_addr()
        guard inet_pton(AF_INET, host, &wanted) == 1 else { return nil }
        var name: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_LLINFO]
        var size = 0
        guard sysctl(&name, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        // Room for devices that appear between the two calls.
        size += 4096
        var table = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 6, &table, &size, nil, 0) == 0 else { return nil }
        return find(wanted.s_addr, in: table.prefix(size))
    }

    /// The table is a list of messages: a header, the network address and the hardware address.
    static func find(_ wanted: in_addr_t, in table: ArraySlice<UInt8>) -> [UInt8]? {
        table.withUnsafeBytes { table in
            var start = 0
            let header = MemoryLayout<rt_msghdr>.size
            while start + header <= table.count {
                let length = Int(table.loadUnaligned(fromByteOffset: start, as: UInt16.self))
                guard length >= header, start + length <= table.count else { return nil }
                defer { start += length }
                let network = start + header
                guard network + MemoryLayout<sockaddr_in>.size <= start + length else { continue }
                let found = table.loadUnaligned(fromByteOffset: network, as: sockaddr_in.self)
                guard found.sin_addr.s_addr == wanted else { continue }
                // Addresses are padded to four bytes.
                let link = network + (Int(found.sin_len) + 3) & ~3
                let fixed = 8  // of sockaddr_dl, before its data
                guard link + fixed <= start + length, table[link + 1] == UInt8(AF_LINK) else { continue }
                let (nameLength, addressLength) = (Int(table[link + 5]), Int(table[link + 6]))
                let data = link + fixed + nameLength
                guard addressLength == 6, data + 6 <= start + length else { continue }
                let address = Array(table[data..<data + 6])
                if address.contains(where: { $0 != 0 }) { return address }
            }
            return nil
        }
    }

    private static func nudge(_ host: String) {
        let file = socket(AF_INET, SOCK_DGRAM, 0)
        guard file >= 0 else { return }
        defer { close(file) }
        _ = withAddress(host, 9) { sendto(file, nil, 0, MSG_DONTWAIT, $0, $1) }
    }

    /// This Mac's address as the other device sees it. Sends nothing.
    static func localAddress(towards host: String) -> String? {
        let file = socket(AF_INET, SOCK_DGRAM, 0)
        guard file >= 0 else { return nil }
        defer { close(file) }
        guard withAddress(host, 9, { connect(file, $0, $1) }) == 0 else { return nil }
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(file, $0, &length) }
        }
        return result == 0 ? text(address.sin_addr) : nil
    }

    static func text(_ address: in_addr) -> String {
        var address = address
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &address, &text, socklen_t(text.count))
        return String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    static func withAddress<T>(
        _ host: String, _ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T
    ) -> T {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &address.sin_addr)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }
}
