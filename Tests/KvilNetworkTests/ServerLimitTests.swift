import Foundation
import Network
import Testing
import os

@testable import KvilNetwork

/// The real server on this Mac only (TEST-001). One at a time, because some measure time.
@Suite(.serialized)
struct ServerLimitTests {
    private static func open(_ port: UInt16) async throws -> Connection {
        let connection = Connection(
            NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp))
        try await connection.open(on: DispatchQueue(label: "test"))
        return connection
    }
    private static func status(_ port: UInt16) async -> Int? {
        try? await HTTPClient(timeout: 2).request(URL(string: "http://127.0.0.1:\(port)/")!).status
    }
    private static func server(
        _ limits: HTTPServer.Limits, _ onLoss: @escaping @Sendable () -> Void = {},
        _ body: HTTPResponse.Body = .data(Data("x".utf8))
    ) -> HTTPServer {
        HTTPServer(accepts: { _ in true }, limits: limits, onLoss: onLoss) { _ in HTTPResponse(body: body) }
    }

    @Test("SRV-002: too many connections are hung up on, until there is room again", arguments: [
        HTTPServer.Limits(total: 3, perDevice: 9), .init(total: 9, perDevice: 3),
    ])
    func room(limits: HTTPServer.Limits) async throws {
        let server = Self.server(limits)
        let port = try await server.start()
        defer { server.stop() }
        var idle: [Connection] = []
        for _ in 0..<2 { idle.append(try await Self.open(port)) }
        #expect(await Self.status(port) == 200, "There is room for a third")
        #expect(await eventually { server.connectionCount == 2 })
        idle.append(try await Self.open(port))
        #expect(await eventually { server.connectionCount == 3 })
        #expect(await Self.status(port) == nil)
        #expect(server.connectionCount == 3)
        idle.removeFirst().close()
        #expect(await eventually { server.connectionCount == 2 })
        #expect(await Self.status(port) == 200)
        for connection in idle { connection.close() }
    }

    @Test("SRV-002: the limits leave room for all that the servers can have open")
    func files() {
        let limits = HTTPServer.Limits()
        #expect(limits.perDevice < limits.total && 2 * 2 * limits.total < 256)
    }

    @Test("SRV-002: a device that does not receive its answer is given up")
    func stuck() async throws {
        let server = Self.server(.init(total: 4, perDevice: 4, patience: 0.3), {}, .data(Data(count: 30_000_000)))
        let port = try await server.start()
        defer { server.stop() }
        let device = try await Self.open(port)
        try await device.send(Data("GET / HTTP/1.1\r\n\r\n".utf8))
        #expect(await eventually { server.connectionCount == 1 })
        #expect(await eventually { server.connectionCount == 0 })
        device.close()
    }

    @Test("WIIM-008: a player may stop reading a file for as long as it likes, also when the server is lost")
    func pause() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kvil-\(UUID()).flac")
        try Data(count: 30_000_000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let losses = OSAllocatedUnfairLock(initialState: 0)
        let server = Self.server(
            .init(total: 4, perDevice: 4, patience: 0.2), { losses.withLock { $0 += 1 } }, .file(file))
        let port = try await server.start()
        let player = try await Self.open(port)
        try await player.send(Data("GET / HTTP/1.1\r\n\r\n".utf8))
        try await Task.sleep(for: .milliseconds(600))
        #expect(server.connectionCount == 1)

        // The system ends the server. It gets the same port again, and the file is still being sent.
        server.listener?.cancel()
        #expect(await eventually { losses.withLock { $0 } == 1 && server.listener == nil })
        #expect(await Self.status(port) == nil)
        #expect(try await server.start() == port)
        #expect(try await server.start() == port)
        let again = try await HTTPClient(timeout: 5).request(
            URL(string: "http://127.0.0.1:\(port)/")!, fields: ["Range": "bytes=0-9"])
        #expect(again.status == 206 && again.body.count == 10)
        var received = 0
        // Asking once more after the end is an error.
        while let part = try? await player.receive() { received += part.count }
        #expect(received > 30_000_000)

        server.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(losses.withLock { $0 } == 1, "Stopping it is no loss")
    }
}

private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
