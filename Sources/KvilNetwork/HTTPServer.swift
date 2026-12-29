import Foundation
import Network
import os

public struct HTTPRequest: Sendable {
    public var method: String
    public var path: String
    /// Names in lower case.
    public var fields: [String: String]
    public var body: Data
    /// The IPv4 address of the other side.
    var host: String?
    /// The IPv4 address and port of this Mac that the request came to.
    var local: (address: String, port: UInt16)?

    /// Whether the request was meant for the address it came to. A web page can make a browser on the
    /// network ask Kvil on its behalf, but then the browser names the site of that page. Some
    /// players leave out the port or the whole field, which browsers never do.
    var isMeantForThisAddress: Bool {
        guard let field = fields["host"] else { return true }
        guard let local else { return false }
        return field == local.address || field == "\(local.address):\(local.port)"
    }
}

public struct HTTPResponse: Sendable {
    public enum Body: Sendable {
        case data(Data)
        /// A whole file. The server handles ranges. It is only ever opened for reading.
        case file(URL)
    }
    public var status: Int
    public var fields: [String: String]
    public var body: Body
    /// Called once at the end, with the number of bytes sent, also if the other side hung up.
    var onEnd: (@Sendable (Int) -> Void)?
    /// Hangs up without a word.
    static let silence = HTTPResponse(0)

    public init(_ status: Int = 200, fields: [String: String] = [:], body: Body = .data(Data())) {
        self.status = status
        self.fields = fields
        self.body = body
    }
}

/// A small HTTP server. Answers one request on each connection.
public final class HTTPServer: Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse
    private static let bodyLimit = 1_000_000
    private static let step = 262_144

    private let handler: Handler
    private let accepts: @Sendable (_ host: String?) -> Bool
    private let queue = DispatchQueue(label: "io.github.arve.kvil.http.server")
    private struct State {
        var listener: NWListener?
        var port: UInt16?
        var connections: [ObjectIdentifier: Connection] = [:]
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    public convenience init(handler: @escaping Handler) {
        self.init(accepts: { _ in true }, handler: handler)
    }
    /// - Parameter accepts: Whether a device at an IPv4 address gets any answer. Asked before anything
    ///   is read.
    init(accepts: @escaping @Sendable (_ host: String?) -> Bool, handler: @escaping Handler) {
        self.accepts = accepts
        self.handler = handler
    }
    deinit { stop() }

    /// Returns the port, chosen by the system.
    @discardableResult
    public func start() async throws -> UInt16 {
        if let port = state.withLockUnchecked({ $0.port }) { return port }
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] raw in self?.accept(raw) }
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    done.resume(returning: listener?.port?.rawValue ?? 0)
                case .waiting(let error), .failed(let error):
                    listener?.stateUpdateHandler = nil
                    listener?.cancel()
                    done.resume(throwing: error)
                case .cancelled:
                    listener?.stateUpdateHandler = nil
                    done.resume(throwing: CancellationError())
                default: break
                }
            }
            listener.start(queue: queue)
        }
        state.withLockUnchecked {
            $0.listener = listener
            $0.port = port
        }
        return port
    }

    public func stop() {
        let old = state.withLockUnchecked { state in
            defer { state = State() }
            return state
        }
        old.listener?.cancel()
        for connection in old.connections.values { connection.close() }
    }

    private func accept(_ raw: NWConnection) {
        guard accepts(Self.host(raw.endpoint)) else { return raw.cancel() }
        let connection = Connection(raw)
        state.withLockUnchecked { $0.connections[ObjectIdentifier(connection)] = connection }
        Task { [weak self] in
            // Its own queue, because reading from a network share can block.
            let work = DispatchQueue(label: "io.github.arve.kvil.http.connection", qos: .userInitiated)
            do {
                try await connection.open(on: work)
                try await self?.answer(connection, on: work)
            } catch {}  // The other side hung up, which players do all the time.
            connection.close()
            self?.state.withLockUnchecked {
                $0.connections[ObjectIdentifier(connection)] = nil
            }
        }
    }

    private func answer(_ connection: Connection, on work: DispatchQueue) async throws {
        let late = DispatchWorkItem { connection.close() }
        work.asyncAfter(deadline: .now() + 10, execute: late)
        guard let request = try await Self.read(connection) else { return }
        late.cancel()
        let response = await handler(request)
        guard response.status != 0 else { return }
        try await Self.send(response, request, connection, work)
    }

    private static func read(_ connection: Connection) async throws -> HTTPRequest? {
        var data = Data()
        while true {
            guard let more = try await connection.receive() else { return nil }
            data += more
            guard let head = try HTTPHead(from: &data) else { continue }
            let length = head.fields["content-length"].flatMap { Int($0) } ?? 0
            guard (0...bodyLimit).contains(length) else { throw HTTPError.tooLarge }
            while data.count < length {
                guard let more = try await connection.receive() else { return nil }
                data += more
            }
            var local: (address: String, port: UInt16)?
            if let end = connection.raw.currentPath?.localEndpoint, let address = host(end),
                case .hostPort(_, let port) = end
            {
                local = (address, port.rawValue)
            }
            return HTTPRequest(
                method: head.line[0], path: head.line[1], fields: head.fields,
                body: data.prefix(length), host: host(connection.raw.endpoint), local: local)
        }
    }

    private static func host(_ endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4: return HTTPClient.text(host)
        case .ipv6(let address): return address.asIPv4.map { HTTPClient.text(.ipv4($0)) }
        default: return nil
        }
    }

    private static func send(
        _ response: HTTPResponse, _ request: HTTPRequest, _ connection: Connection,
        _ work: DispatchQueue
    ) async throws {
        var response = response
        let onEnd = response.onEnd
        var sent = 0
        defer { onEnd?(sent) }
        var file: (handle: FileHandle, range: Range<Int>)?
        var length = 0
        switch response.body {
        case .data(let data): length = data.count
        case .file(let url):
            let opened: (FileHandle, Int)? = await onQueue(work) {
                guard let handle = try? FileHandle(forReadingFrom: url),
                    let size = try? handle.seekToEnd()
                else { return nil }
                return (handle, Int(size))
            }
            guard let (handle, size) = opened else {
                response = HTTPResponse(404)
                break
            }
            response.fields["Accept-Ranges"] = "bytes"
            switch ByteRange(request.fields["range"], size: size) {
            case .whole: file = (handle, 0..<size)
            case .part(let range):
                response.status = 206
                response.fields["Content-Range"] =
                    "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)"
                file = (handle, range)
            case .outside:
                response = HTTPResponse(416, fields: ["Content-Range": "bytes */\(size)"])
            }
            length = file?.range.count ?? 0
        }
        var head = "HTTP/1.1 \(response.status) \(reason(response.status))\r\n"
        response.fields["Content-Length"] = "\(length)"
        response.fields["Connection"] = "close"
        for (name, value) in response.fields { head += "\(name): \(value)\r\n" }
        try await connection.send(Data((head + "\r\n").utf8))
        if request.method != "HEAD" {
            if let file {
                var position = file.range.lowerBound
                while position < file.range.upperBound {
                    let wanted = min(step, file.range.upperBound - position)
                    let start = position
                    let part: Data? = await onQueue(work) {
                        try? file.handle.seek(toOffset: UInt64(start))
                        return try? file.handle.read(upToCount: wanted)
                    }
                    // Hanging up early tells the player that something is missing.
                    guard let part, !part.isEmpty else { return }
                    try await connection.send(part)
                    position += part.count
                    sent += part.count
                }
            } else if case .data(let data) = response.body, !data.isEmpty {
                try await connection.send(data)
            }
        }
        // The caller closes the connection, which first delivers what is still on its way.
    }

    private static func onQueue<T: Sendable>(
        _ queue: DispatchQueue, _ work: @escaping @Sendable () -> T
    ) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 206: "Partial Content"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 416: "Range Not Satisfiable"
        case 500: "Internal Server Error"
        default: "Status"
        }
    }
}

/// The part of a file that a player asks for.
enum ByteRange: Equatable {
    case whole
    case part(Range<Int>)
    case outside

    init(_ field: String?, size: Int) {
        // Several ranges at once are allowed to be ignored.
        guard let field, field.hasPrefix("bytes="), !field.contains(",") else {
            self = .whole
            return
        }
        let ends = field.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard ends.count == 2 else {
            self = .whole
            return
        }
        switch (Int(ends[0]), Int(ends[1])) {
        case (let first?, let last) where last != nil || ends[1].isEmpty:
            let end = min(size, (last ?? size - 1).addingReportingOverflow(1).partialValue)
            self = first >= 0 && first < end ? .part(first..<end) : .outside
        case (nil, let count?) where ends[0].isEmpty:
            self = count > 0 && size > 0 ? .part(max(0, size - count)..<size) : .outside
        default: self = .whole
        }
    }
}
