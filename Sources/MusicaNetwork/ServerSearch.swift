import Darwin
import Foundation
import os

/// A question sent to every device on the network: who offers this? (SSDP, part of UPnP)
struct ServerSearch: Equatable {
    static let deviceType = "urn:schemas-upnp-org:device:MediaServer:1"
    static let serviceTypes = [
        "urn:schemas-upnp-org:service:ContentDirectory:1",
        "urn:schemas-upnp-org:service:ConnectionManager:1",
    ]
    var target: String
    /// What the device says about itself, if anything. Not to be trusted.
    var client: String?

    init?(_ data: Data) {
        guard data.count <= 4096 else { return nil }
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
        guard lines[0].hasPrefix("M-SEARCH * HTTP/1.") else { return nil }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard fields["man"] == "\"ssdp:discover\"", let target = fields["st"] else { return nil }
        self.target = target
        client = [fields["cpfn.upnp.org"], fields["user-agent"]].compactMap { $0 }
            .joined(separator: ", ").prefix(200).description
        if client?.isEmpty == true { client = nil }
    }

    /// What Musica has that fits the question.
    func matches(server: String) -> [String] {
        let all = ["upnp:rootdevice", "uuid:\(server)", Self.deviceType] + Self.serviceTypes
        return target == "ssdp:all" ? all : all.filter { $0 == target }
    }

    static func answer(_ match: String, server: String, location: String) -> Data {
        let id = "uuid:\(server)"
        return Data(
            [
                "HTTP/1.1 200 OK", "CACHE-CONTROL: max-age=1800", "EXT:", "LOCATION: \(location)",
                "SERVER: macOS/27 UPnP/1.0 Musica/1.0", "ST: \(match)",
                "USN: \(match == id ? id : "\(id)::\(match)")", "CONTENT-LENGTH: 0", "", "",
            ].joined(separator: "\r\n").utf8)
    }
}

/// Hears searches and sends answers. Faked in tests (TEST-001).
protocol SearchListener: Sendable {
    /// - Parameter heard: Gets the message and where it came from.
    func start(_ heard: @escaping @Sendable (Data, _ host: String, _ port: UInt16) -> Void) throws
    func send(_ data: Data, to host: String, _ port: UInt16)
    func stop()
}

/// Only listens. Musica never announces itself to the whole network (SRV-003).
final class SearchSocket: SearchListener {
    private static let group = "239.255.255.250"
    private static let port: UInt16 = 1900
    private let source = OSAllocatedUnfairLock<(file: Int32, reader: any DispatchSourceRead)?>(
        uncheckedState: nil)
    private let queue = DispatchQueue(label: "local.musica.search")

    deinit { stop() }

    func start(_ heard: @escaping @Sendable (Data, String, UInt16) -> Void) throws {
        stop()
        let file = socket(AF_INET, SOCK_DGRAM, 0)
        guard file >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        do {
            // Other apps on this Mac may listen for the same.
            var yes: Int32 = 1
            let size = socklen_t(MemoryLayout<Int32>.size)
            try check(setsockopt(file, SOL_SOCKET, SO_REUSEADDR, &yes, size))
            try check(setsockopt(file, SOL_SOCKET, SO_REUSEPORT, &yes, size))
            try check(fcntl(file, F_SETFL, O_NONBLOCK))
            try check(IPv4.withAddress("0.0.0.0", Self.port) { bind(file, $0, $1) })
            var joined = 0
            for address in LocalNetwork.addresses() {
                var request = ip_mreq()
                inet_pton(AF_INET, Self.group, &request.imr_multiaddr)
                inet_pton(AF_INET, address, &request.imr_interface)
                if setsockopt(
                    file, IPPROTO_IP, IP_ADD_MEMBERSHIP, &request,
                    socklen_t(MemoryLayout<ip_mreq>.size)) == 0
                {
                    joined += 1
                }
            }
            guard joined > 0 else { throw POSIXError(.ENETUNREACH) }
        } catch {
            close(file)
            throw error
        }
        let reader = DispatchSource.makeReadSource(fileDescriptor: file, queue: queue)
        reader.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 4097)
            // A few at a time, so that a flood cannot keep this going for ever.
            for _ in 0..<32 {
                var from = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let count = withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        recvfrom(file, &buffer, buffer.count, 0, $0, &length)
                    }
                }
                guard count > 0 else { return }
                heard(Data(buffer[..<count]), IPv4.text(from.sin_addr), from.sin_port.bigEndian)
            }
        }
        reader.setCancelHandler { close(file) }
        source.withLockUnchecked { $0 = (file, reader) }
        reader.resume()
    }

    func send(_ data: Data, to host: String, _ port: UInt16) {
        source.withLockUnchecked { source in
            guard let file = source?.file else { return }
            _ = data.withUnsafeBytes { bytes in
                IPv4.withAddress(host, port) {
                    sendto(file, bytes.baseAddress, bytes.count, MSG_DONTWAIT, $0, $1)
                }
            }
        }
    }

    func stop() {
        source.withLockUnchecked { source in
            source?.reader.cancel()
            source = nil
        }
    }

    private func check(_ result: Int32) throws {
        if result < 0 { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}
