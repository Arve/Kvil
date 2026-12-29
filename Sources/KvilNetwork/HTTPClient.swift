import Foundation
import Network
import os

struct HTTPAnswer: Sendable {
    var status: Int
    /// Names in lower case.
    var fields: [String: String] = [:]
    var body: Data
    /// This Mac's address as the device sees it.
    var localHost: String?
}

/// Small requests to one device on the local network.
///
/// Not URLSession, because its transport security rules reject devices that sign their own
/// certificate and are reached by address.
struct HTTPClient: Sendable {
    var timeout = 5.0
    private static let limit = 4_000_000
    private let queue = DispatchQueue(label: "io.github.arve.kvil.http.client")

    init(timeout: Double = 5) { self.timeout = timeout }

    func request(
        _ url: URL, method: String = "GET", fields: [String: String] = [:], body: Data = Data()
    ) async throws -> HTTPAnswer {
        guard let host = url.host(), let scheme = url.scheme,
            // A URL can hold a port that is too high, and a device can send such a URL.
            let number = UInt16(exactly: url.port ?? (scheme == "https" ? 443 : 80)),
            let port = NWEndpoint.Port(rawValue: number)
        else { throw HTTPError.malformed }
        let connection = Connection(
            NWConnection(
                host: NWEndpoint.Host(host), port: port,
                using: scheme == "https" ? Self.unverifiedTLS(queue) : .tcp))
        let isLate = OSAllocatedUnfairLock(initialState: false)
        let late = DispatchWorkItem {
            isLate.withLock { $0 = true }
            connection.close()
        }
        queue.asyncAfter(deadline: .now() + timeout, execute: late)
        defer {
            late.cancel()
            connection.close()
        }
        do {
            try await connection.open(on: queue)
            var path = url.path(percentEncoded: true)
            if path.isEmpty { path = "/" }
            if let query = url.query(percentEncoded: true) { path += "?" + query }
            var head = "\(method) \(path) HTTP/1.1\r\nHost: \(host):\(port.rawValue)\r\n"
            head += "Connection: close\r\n"
            if !body.isEmpty { head += "Content-Length: \(body.count)\r\n" }
            for (name, value) in fields { head += "\(name): \(value)\r\n" }
            try await connection.send(Data((head + "\r\n").utf8) + body)
            var answer = try await read(connection)
            if case .hostPort(let local, _)? = connection.raw.currentPath?.localEndpoint {
                answer.localHost = Self.text(local)
            }
            return answer
        } catch {
            // A connection that Kvil closes itself reports different errors, or just its end.
            throw isLate.withLock { $0 } ? HTTPError.timedOut : error
        }
    }

    /// Without the name of the interface, which other devices do not understand.
    static func text(_ host: NWEndpoint.Host) -> String {
        String("\(host)".prefix { $0 != "%" })
    }

    private func read(_ connection: Connection) async throws -> HTTPAnswer {
        var data = Data()
        var head: HTTPHead?
        while head == nil {
            guard let more = try await connection.receive() else { throw HTTPError.malformed }
            data += more
            head = try HTTPHead(from: &data)
        }
        guard let head, let status = Int(head.line[1]) else { throw HTTPError.malformed }
        let length = head.fields["content-length"].flatMap { Int($0) }
        let isChunked = head.fields["transfer-encoding"]?.lowercased() == "chunked"
        while true {
            if isChunked {
                if let body = try Self.joined(data) {
                    return HTTPAnswer(status: status, fields: head.fields, body: body)
                }
            } else if let length, data.count >= length {
                return HTTPAnswer(
                    status: status, fields: head.fields, body: data.prefix(max(0, length)))
            }
            guard data.count < Self.limit else { throw HTTPError.tooLarge }
            guard let more = try await connection.receive() else {
                if isChunked || length != nil { throw HTTPError.malformed }
                return HTTPAnswer(status: status, fields: head.fields, body: data)
            }
            data += more
        }
    }

    /// The content of a chunked body, or nil if some of it is still to come.
    static func joined(_ data: Data) throws -> Data? {
        var rest = data[...]
        var body = Data()
        let newline = Data("\r\n".utf8)
        while let end = rest.range(of: newline) {
            let line = String(decoding: rest[..<end.lowerBound], as: UTF8.self)
            let digits = line.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
            guard let size = Int(digits, radix: 16), (0...limit).contains(size) else {
                throw HTTPError.malformed
            }
            if size == 0 { return body }
            guard rest.distance(from: end.upperBound, to: rest.endIndex) >= size + 2 else {
                return nil
            }
            body += rest[end.upperBound..<end.upperBound + size]
            rest = rest[(end.upperBound + size + 2)...]
        }
        return nil
    }

    /// A WiiM signs its own certificate, so there is nothing to compare it with. Nothing secret is
    /// ever sent.
    private static func unverifiedTLS(_ queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tls.securityProtocolOptions, { _, _, done in done(true) }, queue)
        return NWParameters(tls: tls)
    }
}
