import Darwin
import Foundation
import Network
import Testing
import os

@testable import KvilNetwork

/// Answers every connection with the same bytes, whatever is asked, and hangs up.
/// Reachable only from this Mac.
private final class RawServer: Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "kvil.test.raw")

    init(_ parts: [String]) throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
        let queue = queue
        listener.newConnectionHandler = { raw in
            let connection = Connection(raw)
            Task {
                try? await connection.open(on: queue)
                _ = try? await connection.receive()
                for part in parts {
                    try? await connection.send(Data(part.utf8))
                    try? await Task.sleep(for: .milliseconds(20))
                }
                connection.close()
            }
        }
    }
    func start() async -> URL {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [listener] in
                guard case .ready = $0 else { return }
                listener.stateUpdateHandler = nil
                done.resume()
            }
            listener.start(queue: queue)
        }
        return URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")!
    }
    func stop() { listener.cancel() }
}

@Suite(.serialized)
struct OddAnswersTests {
    private func ask(_ parts: String...) async throws -> HTTPAnswer {
        let server = try RawServer(parts)
        let url = await server.start()
        defer { server.stop() }
        return try await HTTPClient(timeout: 5).request(url)
    }

    @Test("An answer in pieces, in chunks or without a length is put together")
    func whole() async throws {
        let pieces = try await ask("HTTP/1.1 200 OK\r\nConte", "nt-Length: 5\r\n\r\nab", "cdeXX")
        #expect(pieces.status == 200 && pieces.body == Data("abcde".utf8))
        let chunks = try await ask(
            "HTTP/1.1 201 Created\r\nTransfer-Encoding: Chunked\r\n\r\n3\r\nab", "c\r\n0\r\n\r\n")
        #expect(chunks.status == 201 && chunks.body == Data("abc".utf8))
        let open = try await ask("HTTP/1.1 200 OK\r\nno colon here\r\n\r\nto the ", "end")
        #expect(open.body == Data("to the end".utf8) && open.fields.isEmpty)
    }

    @Test("Answers that break off or make no sense are errors", arguments: [
        "", "HTTP/1.1 200 OK\r\n", "nonsense\r\n\r\n", "HTTP/1.1 fine\r\n\r\n",
        "HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nshort",
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nab",
        "X: " + String(repeating: "x", count: 40_000),
    ])
    func broken(_ answer: String) async throws {
        await #expect(throws: (any Error).self) { try await ask(answer) }
    }

    @Test("An answer that is far too long is not kept")
    func tooLarge() async throws {
        let part = String(repeating: "x", count: 1_100_000)
        await #expect(throws: HTTPError.tooLarge) {
            try await ask("HTTP/1.1 200 OK\r\n\r\n", part, part, part, part)
        }
    }

    @Test("An address without a host is refused before anything is sent")
    func noHost() async {
        await #expect(throws: HTTPError.malformed) {
            try await HTTPClient().request(URL(string: "file:///x")!)
        }
    }

    @Test("A port that cannot exist is refused before anything is sent", arguments: [65_536, 99_999])
    func impossiblePort(_ port: Int) async throws {
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/control"))
        await #expect(throws: HTTPError.malformed) { try await HTTPClient().request(url) }
    }

    // MARK: - The server

    /// Sends the bytes as they are, and returns everything that comes back.
    private func send(_ port: UInt16, _ parts: String..., stop: Bool = false) async throws -> String {
        let connection = Connection(
            NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp))
        defer { connection.close() }
        try await connection.open(on: DispatchQueue(label: "kvil.test.client"))
        for part in parts {
            try await connection.send(Data(part.utf8))
            try await Task.sleep(for: .milliseconds(20))
        }
        if stop { return "" }
        var answer = Data()
        while let more = try? await connection.receive() { answer += more }
        return String(decoding: answer, as: UTF8.self)
    }

    @Test("The server puts requests together, and hangs up on those that make no sense")
    func server() async throws {
        let heard = OSAllocatedUnfairLock<[String]>(initialState: [])
        let server = HTTPServer { request in
            heard.withLock { $0.append(String(decoding: request.body, as: UTF8.self)) }
            return HTTPResponse(request.path == "/odd" ? 299 : 200, body: .data(request.body))
        }
        let port = try await server.start()
        defer { server.stop() }
        #expect(try await server.start() == port, "It is started only once")

        let answer = try await send(port, "POST / HT", "TP/1.1\r\nContent-Length: 4\r\n\r\nab", "cd")
        #expect(answer.hasPrefix("HTTP/1.1 200 OK\r\n") && answer.hasSuffix("\r\n\r\nabcd"))
        #expect(try await send(port, "GET /odd HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 299 Status\r\n"))
        #expect(heard.withLock { $0 } == ["abcd", ""])

        let start = ContinuousClock.now
        #expect(try await send(port, "POST / HTTP/1.1\r\nContent-Length: 1000001\r\n\r\n") == "")
        #expect(try await send(port, "POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n") == "")
        #expect(try await send(port, "nonsense\r\n\r\n") == "")
        #expect(ContinuousClock.now - start < .seconds(5), "At once, not when the time for a request is up")
        _ = try await send(port, "POST / HTTP/1.1\r\nContent-Length: 4\r\n\r\nab", stop: true)
        _ = try await send(port, "GET", stop: true)
        #expect(heard.withLock { $0.count } == 2, "The handler never saw any of them")
    }

    @Test("WIIM-009: a file that is gone or a range outside it is told, and nothing is sent")
    func missingFile() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kvil-\(UUID()).xyz")
        try Data("0123456789".utf8).write(to: file)
        let server = MediaServer()
        let port = try await server.start()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"
        let url = URL(string: base + server.lend(file))!
        let client = HTTPClient()

        let outside = try await client.request(url, fields: ["Range": "bytes=50-"])
        #expect(outside.status == 416 && outside.body.isEmpty)
        #expect(outside.fields["content-range"] == "bytes */10")
        #expect(try await client.request(url).fields["content-type"] == "application/octet-stream")
        try FileManager.default.removeItem(at: file)
        #expect(try await client.request(url).status == 404)

        let cover = URL(string: base + server.lend(cover: { nil }))!
        #expect(try await client.request(cover).status == 404, "An album without a cover")
        #expect(try await client.request(URL(string: base + "/events/x")!, method: "NOTIFY").status == 412)
    }

    @Test("WIIM-009: the kind of each audio file", arguments: [
        ("a.FLAC", "audio/flac"), ("a.mp3", "audio/mpeg"), ("a.m4a", "audio/m4a"), ("a.aac", "audio/aac"),
        ("a.wave", "audio/wav"), ("a.aifc", "audio/aiff"), ("a.caf", "audio/x-caf"),
    ])
    func kinds(_ name: String, _ kind: String) {
        #expect(AudioType.of(URL(fileURLWithPath: "/" + name)) == kind)
    }

    @Test("SRV-001: what a player may ask the server, and how a wrong question is refused")
    func services() throws {
        func ask(_ path: String, _ service: String, _ action: String, _ body: String = "") -> (Int, String) {
            let request = HTTPRequest(
                method: "POST", path: path,
                fields: ["soapaction": "\"urn:schemas-upnp-org:service:\(service):1#\(action)\""],
                body: Data("<e><u>\(body)</u></e>".utf8))
            let answer = ServerDescription.answer(request, server: "id")
            guard case .data(let data) = answer.body else { return (answer.status, "") }
            return (answer.status, String(decoding: data, as: UTF8.self))
        }
        func library(_ action: String, _ body: String = "") -> (Int, String) {
            ask("/directory", "ContentDirectory", action, body)
        }
        func connections(_ action: String, _ body: String = "") -> (Int, String) {
            ask("/connections", "ConnectionManager", action, body)
        }
        #expect(library("GetSearchCapabilities").1.contains("<SearchCaps></SearchCaps>"))
        #expect(library("GetSortCapabilities").1.contains("<SortCaps></SortCaps>"))
        #expect(library("GetSystemUpdateID").1.contains("<Id>1</Id>"))
        #expect(connections("GetCurrentConnectionIDs").1.contains("<ConnectionIDs>0</ConnectionIDs>"))
        let info = connections("GetCurrentConnectionInfo", "<ConnectionID>0</ConnectionID>")
        #expect(info.0 == 200 && info.1.contains("<Direction>Output</Direction>") && info.1.contains("<Status>OK</Status>"))

        for (answer, code) in [
            (library("Browse"), 402), (library("Browse", "<ObjectID>0</ObjectID><BrowseFlag>x</BrowseFlag>"), 402),
            (library("Browse", "<broken"), 402), (connections("GetProtocolInfo").0 == 200 ? library("Nothing") : (0, ""), 401),
            (connections("Nothing"), 401), (ask("/directory", "ConnectionManager", "Browse"), 401),
            (connections("GetCurrentConnectionInfo", "<ConnectionID>7</ConnectionID>"), 706),
        ] { #expect(answer.0 == 500 && answer.1.contains("<errorCode>\(code)</errorCode>"), "\(answer)") }
        let nameless = HTTPRequest(method: "POST", path: "/directory", fields: ["soapaction": "x"], body: Data())
        #expect(ServerDescription.answer(nameless, server: "id").status == 500)
        #expect(!ServerDescription.isPublic(nameless) && !ServerDescription.isBrowsing(nameless))
    }

    @Test("META-024: a refusal by a service is told from other answers")
    func refusals() throws {
        func error(_ status: Int, _ fields: [String: String] = [:]) throws -> AlbumArtError? {
            AlbumArtError(refusal: try #require(
                HTTPURLResponse(url: URL(string: "https://example.org")!, statusCode: status, httpVersion: nil, headerFields: fields)))
        }
        #expect(try error(200) == nil && error(404) == nil && error(500) == nil)
        let busy = try #require(try error(503, ["X-RateLimit-Zone": "global"]))
        #expect(busy.isRefusal && busy.isForEveryone && busy.status == 503)
        let own = try #require(try error(429, ["X-RateLimit-Zone": "ip"]))
        #expect(own.isRefusal && !own.isForEveryone)
        #expect(AlbumArtError(status: 0, network: URLError(.timedOut)) != AlbumArtError(status: 0, network: URLError(.notConnectedToInternet)))
    }

    // MARK: - The device

    /// A device that answers its description properly, and everything else as told.
    private func device(
        _ answer: @escaping @Sendable (HTTPRequest) -> HTTPResponse
    ) async throws -> (HTTPServer, WiiMDevice) {
        let server = HTTPServer { request in
            guard request.path == "/description.xml" else {
                return request.path.hasSuffix("getPlayerStatusEx")
                    ? HTTPResponse(body: .data(Data(#"{"vol":"5","status":"loading"}"#.utf8))) : answer(request)
            }
            let services = ["schemas-upnp-org:service:AVTransport:1", "schemas-wiimu-com:service:PlayQueue:1"].map {
                "<service><serviceType>urn:\($0)</serviceType><controlURL>/control</controlURL></service>"
            }
            return HTTPResponse(body: .data(Data("<root>\(services.joined())</root>".utf8)))
        }
        let base = URL(string: "http://127.0.0.1:\(try await server.start())")!
        return (server, try await WiiMDevice(
            descriptions: [base.appending(path: "description.xml")], apis: [base], timeout: 2))
    }

    @Test("WIIM-004: a device that answers something else than was asked is not misread")
    func wrongAnswers() async throws {
        let answer = OSAllocatedUnfairLock<(Int, String)>(initialState: (200, "<x/>"))
        let (server, device) = try await device { _ in
            let (status, text) = answer.withLock { $0 }
            return HTTPResponse(status, body: .data(Data(text.utf8)))
        }
        defer { server.stop() }
        func set(_ status: Int, _ text: String) { answer.withLock { $0 = (status, text) } }

        #expect(try await device.status() == .init(state: .loading, mode: 0, volume: 5, seconds: 0))
        await #expect(throws: WiiMError.notUnderstood) { try await device.play() }
        set(200, "not XML")
        await #expect(throws: WiiMError.notUnderstood) { try await device.play() }
        set(500, "<f><errorCode>701</errorCode></f>")
        await #expect(throws: WiiMError.refused) { try await device.pause() }
        await #expect(throws: WiiMError.refused) { try await device.setVolume(5) }
        set(200, "<GetPositionInfoResponse/>")
        let place = try await device.place()
        #expect(place.address == "" && place.seconds == 0)
        for text in ["nonsense", "{}", #"{"metaData":{"title":"unknow","artist":""}}"#] {
            set(200, text)
            let playing = try await device.nowPlaying()
            #expect(playing.title == nil && playing.artist == nil, "\(text)")
        }
        set(200, #"{"metaData":{"title":"Song","artist":"Unknown"}}"#)
        #expect(try await device.nowPlaying().title == "Song")
    }

    @Test("WIIM-017: a status is read whichever way its numbers are written")
    func statuses() throws {
        func read(_ text: String) throws -> WiiMDevice.Status { try WiiMDevice.status(Data(text.utf8)) }
        #expect(
            try read(#"{"vol":7,"status":"pause","mode":31,"curpos":"2500","Title":"41"}"#)
                == .init(state: .paused, mode: 31, volume: 7, seconds: 2.5, title: "A"))
        #expect(try read(#"{"vol":"7"}"#) == .init(state: .stopped, mode: 0, volume: 7, seconds: 0))
        for text in ["", "[]", "{}", #"{"vol":"loud"}"#] {
            #expect(throws: WiiMError.notUnderstood) { try read(text) }
        }
        #expect(WiiMDevice.unhexed("4") == nil && WiiMDevice.unhexed("zz") == nil)
        #expect(WiiMDevice.unhexed("") == nil && WiiMDevice.unhexed("FF") == nil)
        #expect(WiiMDevice.clock(-3) == "00:00:00" && WiiMDevice.clock(.infinity) == "00:00:00")
        #expect(WiiMDevice.clock(3725.9) == "01:02:05" && WiiMDevice.seconds("01:02:05") == 3725)
        #expect(WiiMDevice.seconds("NOT_IMPLEMENTED") == nil && WiiMDevice.seconds("1:x:2") == nil)
    }

    @Test("WIIM-003: the usual addresses of a device")
    func addresses() {
        let usual = WiiMDevice.usualAddresses("192.0.2.7")
        #expect(usual.descriptions.map(\.absoluteString) == [
            "http://192.0.2.7:49152/description.xml", "http://192.0.2.7:59152/description.xml",
        ])
        #expect(usual.apis.map(\.absoluteString) == ["https://192.0.2.7", "http://192.0.2.7"])
    }
}

/// Asks macOS only. Nothing here is sent to the network (TEST-001).
struct ThisMacTests {
    @Test("WIIM-030: whether this Mac is on a network, and has moved")
    func moved() {
        // An address set aside for documentation, which no Mac has.
        let nowhere = "192.0.2.1"
        let mine = LocalNetwork.addresses()
        #expect(!mine.contains("127.0.0.1") && !mine.contains { $0.hasPrefix("169.254.") })
        #expect(LocalNetwork.isConnected() == !mine.isEmpty)
        #expect(!LocalNetwork.isConnected(from: nowhere))
        #expect(LocalNetwork.hasMoved(from: nowhere) == !mine.isEmpty)
        for address in mine {
            #expect(LocalNetwork.isConnected(from: address) && !LocalNetwork.hasMoved(from: address))
        }
    }

    @Test("WIIM-030: two questions to macOS about the network get the same answer")
    func place() {
        let source = SystemNetwork()
        source.onChange {}
        #expect(source.place == SystemNetwork().place)
    }

    @Test("WIIM-028: a device that is not found cannot be opened, and one that is hidden is told")
    func finder() async throws {
        final class Nowhere: NetworkSource {
            var place: NetworkPlace { .unidentified }
            func onChange(_ handler: @escaping @Sendable () -> Void) {}
        }
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        // On a network that is not recognised, the finder sends nothing.
        let finder = WiiMFinder(networks: Nowhere(), defaults: UserDefaults(suiteName: suite)!)
        await #expect(throws: WiiMError.notUnderstood) { _ = try await finder.open("wiim:x") }
        #expect(await finder.addresses().isEmpty && !finder.isBlocked)
        #expect(!finder.hasNetwork(from: "192.0.2.1"))
        #expect(finder.hasMoved(from: "192.0.2.1") == LocalNetwork.hasMoved(from: "192.0.2.1"))
        var changes = finder.changes().makeAsyncIterator()
        finder.forget("wiim:x")
        #expect(await changes.next() != nil)
    }

    // MARK: - Neighbours

    /// One entry of macOS's table of devices.
    private func entry(
        _ address: String, _ hardware: [UInt8], name: String = "en0", family: Int32 = AF_LINK
    ) -> [UInt8] {
        var network = sockaddr_in()
        network.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        network.sin_family = sa_family_t(AF_INET)
        inet_pton(AF_INET, address, &network.sin_addr)
        let link = [UInt8(8 + name.utf8.count + hardware.count), UInt8(family), 0, 0, 6,
            UInt8(name.utf8.count), UInt8(hardware.count), 0] + Array(name.utf8) + hardware
        var header = rt_msghdr()
        let size = MemoryLayout<rt_msghdr>.size + MemoryLayout<sockaddr_in>.size + link.count
        header.rtm_msglen = UInt16(size)
        return withUnsafeBytes(of: header, Array.init) + withUnsafeBytes(of: network, Array.init) + link
    }
    private func find(_ address: String, _ table: [UInt8]) -> [UInt8]? {
        var wanted = in_addr()
        inet_pton(AF_INET, address, &wanted)
        return Neighbours.find(wanted.s_addr, in: table[...])
    }

    @Test("PRIV-004: a device is recognised by its hardware address, and by nothing else")
    func neighbours() {
        let (phone, tablet) = ([1, 2, 3, 4, 5, 6] as [UInt8], [9, 8, 7, 6, 5, 4] as [UInt8])
        let table = entry("192.0.2.1", phone) + entry("192.0.2.2", tablet, name: "bridge100")
        #expect(find("192.0.2.1", table) == phone && find("192.0.2.2", table) == tablet)
        #expect(find("192.0.2.3", table) == nil && find("192.0.2.1", []) == nil)
        // Not known yet, of another kind, or cut short.
        #expect(find("192.0.2.1", entry("192.0.2.1", [])) == nil)
        #expect(find("192.0.2.1", entry("192.0.2.1", [0, 0, 0, 0, 0, 0])) == nil)
        #expect(find("192.0.2.1", entry("192.0.2.1", phone, family: AF_INET6)) == nil)
        #expect(find("192.0.2.2", Array(table.dropLast(3))) == nil)
        // A later entry counts when an earlier one says nothing.
        #expect(find("192.0.2.1", entry("192.0.2.1", []) + entry("192.0.2.1", phone)) == phone)
        // A message too short for an address is skipped, and an impossible length ends the search.
        var short = Array(entry("192.0.2.1", phone).prefix(MemoryLayout<rt_msghdr>.size))
        (short[0], short[1]) = (UInt8(short.count), 0)
        #expect(find("192.0.2.1", short + entry("192.0.2.1", phone)) == phone)
        (short[0], short[1]) = (1, 0)
        #expect(find("192.0.2.1", short + entry("192.0.2.1", phone)) == nil)
        #expect(Neighbours.hardwareAddress(of: "not an address") == nil)
    }
}
