import CryptoKit
import Darwin
import Foundation
import os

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
        _ = IPv4.withAddress(host, 9) { sendto(file, nil, 0, MSG_DONTWAIT, $0, $1) }
    }

    /// What the router calls the device, such as "iphone". Not to be trusted. Nil if there is no name,
    /// or if it takes too long.
    static func name(of host: String) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            let waiting = OSAllocatedUnfairLock<CheckedContinuation<String?, Never>?>(initialState: done)
            @Sendable func finish(_ name: String?) {
                waiting.withLock { waiting in
                    defer { waiting = nil }
                    return waiting
                }?.resume(returning: name)
            }
            let queue = DispatchQueue.global(qos: .userInitiated)
            queue.async { finish(lookUp(host).flatMap(shortName)) }
            queue.asyncAfter(deadline: .now() + 2) { finish(nil) }
        }
    }

    private static func lookUp(_ host: String) -> String? {
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = IPv4.withAddress(host, 0) {
            getnameinfo($0, $1, &name, socklen_t(name.count), nil, 0, NI_NAMEREQD)
        }
        guard result == 0 else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// The first part of a network name, without anything that could disturb a dialog.
    static func shortName(_ name: String) -> String? {
        let first = name.prefix { $0 != "." }
        let clean = first.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
        let text = String(String.UnicodeScalarView(clean)).prefix(40)
        return text.isEmpty ? nil : String(text)
    }
}
