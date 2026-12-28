import Foundation
import Testing

@testable import KvilNetwork

/// One at a time, or the test with 200 requests delays the one that measures time.
@Suite(.serialized)
struct HTTPTests {
    @Test("WIIM-009: byte ranges", arguments: [
        (nil, ByteRange.whole), ("bytes=0-", .part(0..<100)), ("bytes=10-19", .part(10..<20)),
        ("bytes=90-500", .part(90..<100)), ("bytes=-5", .part(95..<100)),
        ("bytes=-500", .part(0..<100)), ("bytes=100-", .outside), ("bytes=20-10", .outside),
        ("bytes=-0", .outside), ("bytes=1-2,5-6", .whole), ("bytes=x-y", .whole),
        ("bytes=5", .whole), ("bytes=0-9223372036854775807", .outside),
    ] as [(String?, ByteRange)])
    func ranges(field: String?, expected: ByteRange) {
        #expect(ByteRange(field, size: 100) == expected)
    }

    @Test("Chunked answers")
    func chunked() throws {
        #expect(
            try HTTPClient.joined(Data("3\r\nabc\r\n2;x=1\r\nde\r\n0\r\n\r\n".utf8))
                == Data("abcde".utf8))
        #expect(try HTTPClient.joined(Data("3\r\nabc\r\n2\r\nd".utf8)) == nil)
        #expect(throws: HTTPError.self) { try HTTPClient.joined(Data("zz\r\nabc".utf8)) }
        #expect(throws: HTTPError.self) { try HTTPClient.joined(Data("-1\r\nabc".utf8)) }
    }

    @Test("WIIM-008, WIIM-009: only lent files are served, unchanged, whole or in parts")
    func media() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kvil-\(UUID()).FLAC")
        let content = Data((0..<700_001).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try content.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = MediaServer()
        let port = try await server.start()
        defer { server.stop() }
        let path = server.lend(file)
        #expect(path.hasSuffix("/track.flac"))
        let url = try #require(URL(string: "http://127.0.0.1:\(port)\(path)"))
        let client = HTTPClient()

        let whole = try await client.request(url)
        #expect(whole.status == 200 && whole.body == content)
        #expect(whole.localHost == "127.0.0.1")
        let part = try await client.request(url, fields: ["Range": "bytes=300000-600000"])
        #expect(part.status == 206 && part.body == content[300_000...600_000])

        for wrong in ["/", "/etc/passwd", "/../../etc/passwd", "/\(UUID())/track.flac"] {
            let answer = try await client.request(URL(string: "http://127.0.0.1:\(port)\(wrong)")!)
            #expect(answer.status == 404, "\(wrong)")
        }
        #expect(try await client.request(url, method: "DELETE").status == 405)
        // Players wait for the end, and only have so many connections.
        let token = try #require(MediaServer.token(path))
        for _ in 0..<100 where server.isFetching(token) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!server.isFetching(token))
        let cover = server.lend(cover: { Data([0x89, 0x50, 0x4E, 0x47]) })
        let picture = try await client.request(URL(string: "http://127.0.0.1:\(port)\(cover)")!)
        #expect(picture.body.count == 4)
        server.forgetAll()
        #expect(try await client.request(url).status == 404)
    }

    @Test("A connection that reports several results counts only the first")
    func severalResults() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            let once = Connection.Once(done)
            once.finish(.success(()))
            once.finish(.failure(HTTPError.malformed))
            once.finish(.failure(CancellationError()))
        }
    }

    @Test("Devices that are hung up on again and again do no harm")
    func hangingUp() async throws {
        let server = HTTPServer { _ in .silence }
        let port = try await server.start()
        defer { server.stop() }
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        await withTaskGroup { group in
            for _ in 0..<200 {
                group.addTask { _ = try? await HTTPClient(timeout: 2).request(url) }
            }
        }
    }

    @Test("A device that never answers does not block for long")
    func timeout() async throws {
        let server = HTTPServer { _ in
            try? await Task.sleep(for: .seconds(3))
            return HTTPResponse()
        }
        let port = try await server.start()
        defer { server.stop() }
        let start = ContinuousClock.now
        await #expect(throws: (any Error).self) {
            try await HTTPClient(timeout: 0.2).request(URL(string: "http://127.0.0.1:\(port)/")!)
        }
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test("Running out of time is told from other faults")
    func timedOut() async throws {
        let server = HTTPServer { request in
            if request.path == "/slow" { try? await Task.sleep(for: .seconds(2)) }
            return .silence
        }
        let port = try await server.start()
        defer { server.stop() }
        func fault(_ path: String, _ timeout: Double) async -> HTTPError? {
            do {
                _ = try await HTTPClient(timeout: timeout).request(URL(string: "http://127.0.0.1:\(port)\(path)")!)
                return nil
            } catch { return error as? HTTPError }
        }
        #expect(await fault("/slow", 0.2) == .timedOut)
        #expect(await fault("/", 5) != .timedOut)
    }
}

struct WiiMDeviceTests {
    private struct Recording: Decodable {
        struct API: Decodable {
            struct Answers: Decodable { var getPlayerStatusEx: [String: String] }
            var answers: Answers
        }
        var api: API
    }

    @Test("WIIM-017: the recorded status of a WiiM Amp Ultra is understood")
    func recordedStatus() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/WiiM/amp-ultra.json")
        let recording = try JSONDecoder().decode(Recording.self, from: Data(contentsOf: file))
        let answer = try JSONEncoder().encode(recording.api.answers.getPlayerStatusEx)
        #expect(
            try WiiMDevice.status(answer)
                == .init(state: .playing, mode: 10, volume: 25, seconds: 13.24))
    }

    @Test("A description that points to another machine is not followed")
    func otherMachine() async throws {
        let server = HTTPServer { _ in
            HTTPResponse(body: .data(Data("""
                <root><device><service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <controlURL>http://203.0.113.9/control</controlURL></service></device></root>
                """.utf8)))
        }
        let port = try await server.start()
        defer { server.stop() }
        await #expect(throws: WiiMError.notUnderstood) {
            _ = try await WiiMDevice(
                descriptions: [URL(string: "http://127.0.0.1:\(port)/")!], apis: [])
        }
    }

    @Test("Names with special characters stay valid XML")
    func escaping() throws {
        let track = TrackDescription(
            title: "A & B <\"C\">\u{1}", artist: "Ævar", album: nil,
            url: URL(string: "http://127.0.0.1/x/track.m4a")!, cover: nil)
        let document = try XMLDocument(xmlString: WiiMDevice.didl(track))
        #expect(try document.nodes(forXPath: "//*[local-name()='title']").first?.stringValue
            == "A & B <\"C\">")
        // The metadata is a document inside the text of another one.
        let list = try XMLDocument(xmlString: WiiMDevice.context("R&B", [track, track]))
        #expect(try list.nodes(forXPath: "/PlayList/ListName").first?.stringValue == "R&B")
        #expect(try list.nodes(forXPath: "/PlayList/Tracks/Track2/Metadata").first?.stringValue
            == WiiMDevice.didl(track, 2))
        #expect(WiiMDevice.clock(3725.9) == "01:02:05")
        #expect(WiiMDevice.unhexed("5226616D703B42") == "R&B")
        #expect(WiiMDevice.unhexed("removed") == nil && WiiMDevice.unhexed("") == nil)
        #expect(WiiMDevice.seconds("01:02:05") == 3725)
        #expect(WiiMDevice.seconds("NOT_IMPLEMENTED") == nil)
    }
}
