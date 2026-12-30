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
    /// More connections than this are hung up on before anything is read. macOS lets an app have 256
    /// files and connections open, and a connection that sends a file takes two of them. Kvil has two
    /// servers.
    struct Limits {
        var total = 48
        var perDevice = 12
        /// How long a device may take to receive an answer that is not a file. Files have no limit,
        /// because a player that is paused stops reading, also for hours.
        var patience = 30.0
    }
    private static let bodyLimit = 1_000_000
    private static let step = 262_144
    private static let log = Logger(subsystem: "io.github.arve.kvil", category: "http")

    private let handler: Handler
    private let accepts: @Sendable (_ host: String?) -> Bool
    private let limits: Limits
    private let onLoss: @Sendable () -> Void
    private let queue = DispatchQueue(label: "io.github.arve.kvil.http.server")
    private struct State {
        var listener: NWListener?
        /// Nil while nobody can connect.
        var port: UInt16?
        /// Tried first after a loss, because devices may have been given addresses with it.
        var lastPort: UInt16?
        var connections: [ObjectIdentifier: (connection: Connection, host: String?)] = [:]
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    public convenience init(handler: @escaping Handler) {
        self.init(accepts: { _ in true }, handler: handler)
    }
    /// - Parameters:
    ///   - accepts: Whether a device at an IPv4 address gets any answer. Asked before anything is read.
    ///   - onLoss: Called when nobody can connect any more, although `stop` was not called. `start`
    ///     works again then.
    init(
        accepts: @escaping @Sendable (_ host: String?) -> Bool, limits: Limits = Limits(),
        onLoss: @escaping @Sendable () -> Void = {}, handler: @escaping Handler
    ) {
        self.accepts = accepts
        self.limits = limits
        self.onLoss = onLoss
        self.handler = handler
    }
    deinit { stop() }

    /// Returns the port, chosen by the system. After a loss, or a stop that keeps the port, it is the
    /// same as before, if possible.
    @discardableResult
    public func start() async throws -> UInt16 {
        let (port, last) = state.withLockUnchecked { ($0.port, $0.lastPort) }
        if let port { return port }
        if let last, let port = try? await listen(on: last) { return port }
        return try await listen(on: nil)
    }

    private func listen(on wanted: UInt16?) async throws -> UInt16 {
        let listener: NWListener
        if let wanted, let port = NWEndpoint.Port(rawValue: wanted) {
            // Files that are still being sent occupy the port otherwise.
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            listener = try NWListener(using: parameters, on: port)
        } else {
            listener = try NWListener(using: .tcp)
        }
        listener.newConnectionHandler = { [weak self] raw in self?.accept(raw) }
        return try await withCheckedThrowingContinuation { done in
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    guard let self, let listener else { return done.resume(throwing: CancellationError()) }
                    let port = listener.port?.rawValue ?? 0
                    self.state.withLockUnchecked {
                        ($0.listener, $0.port, $0.lastPort) = (listener, port, port)
                    }
                    self.watch(listener)
                    done.resume(returning: port)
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
    }

    /// The system can end a listener at any time. What is being sent goes on.
    private func watch(_ listener: NWListener) {
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .waiting, .failed, .cancelled: break
            default: return
            }
            guard let listener else { return }
            listener.stateUpdateHandler = nil
            listener.cancel()
            let isLost = self?.state.withLockUnchecked { state in
                // Otherwise it was stopped on purpose.
                guard state.listener === listener else { return false }
                (state.listener, state.port) = (nil, nil)
                return true
            }
            guard let self, isLost == true else { return }
            Self.log.error("the server stopped by itself: \(String(describing: state), privacy: .public)")
            self.onLoss()
        }
    }

    var connectionCount: Int { state.withLockUnchecked { $0.connections.count } }
    /// Lets tests end it as the system would.
    var listener: NWListener? { state.withLockUnchecked { $0.listener } }

    /// - Parameter keepsPort: Whether devices may still use the addresses they have after the next start.
    public func stop(keepsPort: Bool = false) {
        let old = state.withLockUnchecked { state in
            defer { state = State(lastPort: keepsPort ? state.lastPort : nil) }
            return state
        }
        old.listener?.cancel()
        for (connection, _) in old.connections.values { connection.close() }
    }

    private func accept(_ raw: NWConnection) {
        let host = Self.host(raw.endpoint)
        guard accepts(host) else { return raw.cancel() }
        let connection = Connection(raw)
        let hasRoom = state.withLockUnchecked { state in
            guard state.connections.count < limits.total,
                state.connections.values.count(where: { $0.host == host }) < limits.perDevice
            else { return false }
            state.connections[ObjectIdentifier(connection)] = (connection, host)
            return true
        }
        guard hasRoom else {
            Self.log.debug("too many connections")
            return raw.cancel()
        }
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
        let stuck = DispatchWorkItem { connection.raw.forceCancel() }
        if case .data = response.body {
            work.asyncAfter(deadline: .now() + limits.patience, execute: stuck)
        }
        defer { stuck.cancel() }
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
