import Foundation
import Network
import Testing
import os

@testable import KvilNetwork

struct SharingPolicyTests {
    @Test("SRV-002: closed by default, and open only on networks where it was turned on")
    func networks() {
        var policy = SharingPolicy()
        #expect(!policy.isOpen)
        policy.place = .networks(["home"])
        #expect(!policy.isOpen)
        policy.setOpen(true)
        #expect(policy.isOpen)
        for place in [NetworkPlace.networks(["cafe"]), .networks(["home", "cafe"]), .unidentified, .none] {
            policy.place = place
            #expect(!policy.isOpen)
        }
        // An unidentified network cannot be opened.
        policy.place = .unidentified
        policy.setOpen(true)
        #expect(!policy.isOpen && policy.networks == ["home"])
        policy.place = .networks(["home"])
        #expect(policy.isOpen)
        policy.setOpen(false)
        #expect(!policy.isOpen && policy.networks.isEmpty)
    }
}

struct ServerSearchTests {
    static func search(_ target: String, man: String = "\"ssdp:discover\"") -> Data {
        Data("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMan: \(man)\r\nMX: 2\r\nST: \(target)\r\n\r\n".utf8)
    }

    @Test("WIIM-001: searches for a media server are understood, others are not Kvil's")
    func matches() throws {
        func count(_ target: String) throws -> Int {
            try #require(ServerSearch(Self.search(target))).matches(server: "id").count
        }
        #expect(try count("ssdp:all") == 5)
        #expect(try count(ServerSearch.deviceType) == 1 && count("uuid:id") == 1)
        #expect(try count("urn:schemas-upnp-org:service:ContentDirectory:1") == 1)
        #expect(try count("urn:dial-multiscreen-org:service:dial:1") == 0 && count("uuid:other") == 0)
        #expect(ServerSearch(Self.search("ssdp:all", man: "x")) == nil)
        #expect(ServerSearch(Data("NOTIFY * HTTP/1.1\r\nNTS: ssdp:alive\r\n\r\n".utf8)) == nil)
        #expect(ServerSearch(Data([0xFF, 0, 1])) == nil && ServerSearch(Data()) == nil)
    }
}

/// The real server on this Mac only, with fake searches, devices and networks (TEST-001).
struct LibraryServerTests {
    private final class FakeNetwork: NetworkSource {
        let state = OSAllocatedUnfairLock<(NetworkPlace, (@Sendable () -> Void)?)>(
            uncheckedState: (.networks(["home"]), nil))
        var place: NetworkPlace { state.withLockUnchecked { $0.0 } }
        func onChange(_ handler: @escaping @Sendable () -> Void) {
            state.withLockUnchecked { $0.1 = handler }
        }
        func move(to place: NetworkPlace) {
            state.withLockUnchecked {
                $0.0 = place
                return $0.1
            }?()
        }
    }
    private final class FakeSearches: SearchListener {
        struct State {
            var heard: (@Sendable (Data, String, UInt16) -> Void)?
            var answers: [String] = []
            var fails = false
            var starts = 0
        }
        let state = OSAllocatedUnfairLock(uncheckedState: State())
        func start(_ heard: @escaping @Sendable (Data, String, UInt16) -> Void) throws {
            try state.withLockUnchecked {
                $0.starts += 1
                if $0.fails { throw POSIXError(.EADDRINUSE) }
                $0.heard = heard
            }
        }
        func send(_ data: Data, to host: String, _ port: UInt16) {
            state.withLockUnchecked { $0.answers.append(String(decoding: data, as: UTF8.self)) }
        }
        func stop() { state.withLockUnchecked { $0.heard = nil } }

        var isListening: Bool { state.withLockUnchecked { $0.heard != nil } }
        var answers: [String] { state.withLockUnchecked { $0.answers } }
        func search(_ target: String = ServerSearch.deviceType) {
            hear(ServerSearchTests.search(target))
        }
        func hear(_ data: Data) {
            state.withLockUnchecked { $0.heard }?(data, "127.0.0.1", 5000)
        }
    }
    private final class Setup {
        let network = FakeNetwork()
        /// One for each server, because an old one stops its own when it goes away.
        private(set) var searches = FakeSearches()
        /// What this Mac is recognised as when it plays the part of another device.
        let device = OSAllocatedUnfairLock<String?>(initialState: "phone")
        /// The addresses that count as being on this Mac's networks.
        let near = OSAllocatedUnfairLock<Set<String>>(initialState: ["127.0.0.1"])
        /// How often the Mac's networks were looked up.
        let lookups = OSAllocatedUnfairLock(initialState: 0)
        let suite = "kvil-test-\(UUID())"
        let defaults: UserDefaults
        private(set) var server: LibraryServer
        let retries: [Duration]
        let library: (any ServedLibrary)?
        /// - Parameter isAllowed: The user has allowed the device before.
        init(isAllowed: Bool = false, retries: [Duration] = [.seconds(60)], library: (any ServedLibrary)? = nil) {
            self.retries = retries
            self.library = library
            defaults = UserDefaults(suiteName: suite)!
            if isAllowed { defaults.set(["phone": true], forKey: "sharingAnswers") }
            server = Self.make(defaults, network, searches, device, near, lookups, retries, library)
        }
        deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }
        func restart() {
            searches = FakeSearches()
            server = Self.make(defaults, network, searches, device, near, lookups, retries, library)
        }
        private static func make(
            _ defaults: UserDefaults, _ network: FakeNetwork, _ searches: FakeSearches,
            _ device: OSAllocatedUnfairLock<String?>,
            _ near: OSAllocatedUnfairLock<Set<String>>,
            _ lookups: OSAllocatedUnfairLock<Int>, _ retries: [Duration],
            _ library: (any ServedLibrary)?
        ) -> LibraryServer {
            LibraryServer(
                defaults: defaults, library: library, networks: network, searches: searches,
                holding: .milliseconds(300), retries: retries, identify: { _ in device.withLock { $0 } },
                name: { _ in "iphone" },
                isNear: { host in
                    lookups.withLock { $0 += 1 }
                    return near.withLock { $0.contains(host) }
                })
        }
        /// Where the last answer says the server is.
        var location: URL? {
            searches.answers.last?.components(separatedBy: "\r\n")
                .first { $0.hasPrefix("LOCATION: ") }.flatMap { URL(string: String($0.dropFirst(10))) }
        }
        /// Searches again and again, as players do.
        func isFound() async -> Bool {
            let before = searches.answers.count
            return await eventually {
                self.searches.search()
                return self.searches.answers.count > before
            }
        }
    }
    @Test("SRV-002, SRV-003: nothing runs until turned on, and then a device just finds it")
    func opening() async throws {
        let s = Setup()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!s.searches.isListening && s.server.state.isPossible && !s.server.state.isOn)
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        #expect(try await HTTPClient(timeout: 2).request(url).status == 200)
        let count = s.searches.answers.count
        s.searches.search("urn:dial-multiscreen-org:service:dial:1")
        #expect(s.searches.answers.count == count)
        s.searches.search("ssdp:all")
        #expect(s.searches.answers.count == count + 5)
        s.server.setOn(false)
        #expect(await eventually { !s.searches.isListening })
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
    }

    @Test("SRV-002, PERF-004: messages that are not for Kvil cost no look at the Mac's networks")
    func otherMessages() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        let (lookups, answers) = (s.lookups.withLock { $0 }, s.searches.answers.count)
        for _ in 0..<50 {
            s.searches.hear(Data("NOTIFY * HTTP/1.1\r\nNTS: ssdp:alive\r\n\r\n".utf8))
            s.searches.search("urn:dial-multiscreen-org:service:dial:1")
        }
        #expect(s.lookups.withLock { $0 } == lookups && s.searches.answers.count == answers)
        // A search for Kvil is looked up once, and one from elsewhere still gets no answer.
        s.searches.search()
        #expect(s.lookups.withLock { $0 } == lookups + 1 && s.searches.answers.count == answers + 1)
        s.near.withLock { $0 = [] }
        s.searches.search()
        #expect(s.lookups.withLock { $0 } == lookups + 2 && s.searches.answers.count == answers + 1)
    }

    private static func browse(_ base: URL) async throws -> Int {
        try await HTTPClient(timeout: 5).request(
            URL(string: "/directory", relativeTo: base)!.absoluteURL, method: "POST",
            fields: ["SOAPACTION": "\"\(ServerSearch.serviceTypes[0])#Browse\""],
            body: Data("<a><ObjectID>0</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag></a>".utf8)
        ).status
    }

    @Test("SRV-003: a new device sees that Kvil exists, and browses only when the user allows it")
    func strangers() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        #expect(try await HTTPClient(timeout: 2).request(url).status == 200)
        // Anything but browsing is refused without a question.
        #expect(try await HTTPClient(timeout: 2).request(url.deletingLastPathComponent().appending(path: "track")).status == 500)
        #expect(s.server.state.question == nil)
        // Nobody answers. The question stays, and is asked only once.
        #expect(try await Self.browse(url) == 500)
        #expect(try await Self.browse(url) == 500)
        #expect(s.server.state.question == DeviceQuestion(id: "phone", name: "iphone"))
        // The device gets its answer while it waits.
        async let waiting = Self.browse(url)
        s.server.answer("phone", isAllowed: true)
        #expect(try await waiting == 200)
        #expect(s.server.state.question == nil && s.server.state.answered == 1)
        s.server.forgetAnswers()
        #expect(try await Self.browse(url) == 500)
        s.server.answer("phone", isAllowed: false)
        #expect(try await Self.browse(url) == 500)
        #expect(s.server.state.question == nil && s.server.state.answered == 1)
    }

    @Test("SRV-003: a device that cannot be recognised again is refused without a question")
    func unrecognised() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        s.device.withLock { $0 = nil }
        #expect(try await Self.browse(#require(s.location)) == 500)
        #expect(s.server.state.question == nil && s.server.state.answered == 0)
    }

    @Test("SRV-003: a question without an answer goes away, and the device must wait before it asks again")
    func expiry() async throws {
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        func access(pause: Duration) -> DeviceAccess {
            DeviceAccess(
                defaults: UserDefaults(suiteName: suite)!, holding: .zero, lifetime: .milliseconds(400), pause: pause,
                identify: { $0 }, name: { _ in "iphone" }, changed: {})
        }
        let strict = access(pause: .seconds(600))
        #expect(await !strict.isAllowed("a", asks: true))
        #expect(strict.state.question?.id == "a")
        #expect(await eventually { strict.state.question == nil })
        // Too late, and not a refusal either.
        strict.answer("a", true)
        #expect(strict.state.answered == 0)
        #expect(await !strict.isAllowed("a", asks: true))
        #expect(strict.state.question == nil)
        // Another device is not affected, and "Ask Again" ends the wait.
        #expect(await !strict.isAllowed("b", asks: true))
        #expect(strict.state.question?.id == "b")
        #expect(await eventually { strict.state.question == nil })
        strict.forget()
        #expect(await !strict.isAllowed("a", asks: true))
        #expect(strict.state.question?.id == "a")
        // When the wait is over, the device may ask again.
        let patient = access(pause: .zero)
        #expect(await !patient.isAllowed("a", asks: true))
        #expect(await eventually { patient.state.question == nil })
        #expect(await !patient.isAllowed("a", asks: true))
        #expect(patient.state.question?.id == "a")
    }

    @Test("SRV-002, D-091: a device outside the network, such as on a VPN, gets no answer at all")
    func outside() async throws {
        let s = Setup(isAllowed: true)
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        #expect(try await Self.browse(url) == 200)
        // The user has allowed it, and that does not help.
        s.near.withLock { $0 = [] }
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
        await #expect(throws: (any Error).self) { try await Self.browse(url) }
        let count = s.searches.answers.count
        s.searches.search()
        #expect(s.searches.answers.count == count)
    }

    @Test("D-091: a request meant for another address is refused, as from a web page that poses as Kvil")
    func otherHost() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        let port = try #require(url.port)
        func answers(_ host: String?) async throws -> Bool {
            let raw = Connection(NWConnection(host: "127.0.0.1", port: .init(rawValue: UInt16(port))!, using: .tcp))
            defer { raw.close() }
            try await raw.open(on: DispatchQueue(label: "kvil.test.host"))
            let field = host.map { "Host: \($0)\r\n" } ?? ""
            try await raw.send(Data("GET /description.xml HTTP/1.1\r\n\(field)\r\n".utf8))
            return try await raw.receive().map { String(decoding: $0, as: UTF8.self).contains(" 200 OK") } ?? false
        }
        // Some players leave out the port, or the whole field. Browsers never leave out the field.
        for host in ["127.0.0.1:\(port)", "127.0.0.1", nil] {
            #expect(try await answers(host), "\(host ?? "none")")
        }
        for host in ["example.com:\(port)", "example.com", "localhost:\(port)", "127.0.0.1:1", "127.0.0.2:\(port)", "127.0.0.1.example.com", ""] {
            #expect(try await !answers(host), "\(host)")
        }
    }

    @Test("SRV-003: a question goes away with the network, and an answer survives a restart")
    func questions() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        #expect(try await Self.browse(#require(s.location)) == 500)
        s.network.move(to: .networks(["cafe"]))
        #expect(s.server.state.question == nil)
        // Too late.
        s.server.answer("phone", isAllowed: true)
        #expect(s.server.state.answered == 0)
        s.network.move(to: .networks(["home"]))
        #expect(await s.isFound())
        #expect(await eventually { s.searches.isListening })
        #expect(await s.isFound())
        #expect(try await Self.browse(#require(s.location)) == 500)
        s.server.answer("phone", isAllowed: true)
        s.restart()
        #expect(await s.isFound())
        #expect(try await Self.browse(#require(s.location)) == 200)
    }

    @Test("SRV-003: a flood of devices gives few questions, and names cannot disturb the dialog")
    func limits() async {
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let access = DeviceAccess(
            defaults: UserDefaults(suiteName: suite)!, holding: .zero,
            identify: { $0 }, name: { _ in nil }, changed: {})
        for number in 0..<20 {
            #expect(await !access.isAllowed("\(number)", asks: true))
        }
        #expect(access.state.question?.name == "A device at 0")
        for number in 0..<20 { access.answer("\(number)", false) }
        #expect(access.state.question == nil && access.state.answered == DeviceAccess.limit)
        #expect(Neighbours.shortName("Kitchen-iPad.lan") == "Kitchen-iPad")
        #expect(Neighbours.shortName("a\n\u{202E}b\"") == "ab" && Neighbours.shortName(".lan") == nil)
        #expect(Neighbours.shortName(String(repeating: "a", count: 200))?.count == 40)
    }

    @Test("SRV-002: another network closes the server at once, and coming home opens it again")
    func networks() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        s.network.move(to: .networks(["cafe"]))
        #expect(!s.server.state.isOn)
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
        #expect(await eventually { !s.searches.isListening })
        s.network.move(to: .unidentified)
        s.server.setOn(true)
        #expect(!s.server.state.isOn && !s.server.state.isPossible)
        s.network.move(to: .networks(["home"]))
        #expect(await s.isFound())
    }

    @Test("SRV-001: a pause stops everything but keeps the choice, and the address works again afterwards")
    func pause() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        #expect(try await Self.browse(url) == 500)
        #expect(s.server.state.question != nil)
        s.server.setPaused(true)
        #expect(s.server.state.isOn && s.server.state.question == nil)
        // At once, before the server has been stopped, and after it.
        let answers = s.searches.answers.count
        s.searches.search()
        #expect(s.searches.answers.count == answers)
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
        #expect(await eventually { !s.searches.isListening && s.server.http.listener == nil })
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
        #expect(!s.server.state.hasFailed)

        s.server.setPaused(false)
        #expect(await s.isFound())
        #expect(s.location == url)
        #expect(try await HTTPClient(timeout: 2).request(url).status == 200)

        // Coming home and turning it on change nothing during a pause, and turning it off is remembered.
        s.server.setPaused(true)
        #expect(await eventually { !s.searches.isListening })
        s.network.move(to: .networks(["cafe"]))
        s.network.move(to: .networks(["home"]))
        s.server.setOn(false)
        s.server.setOn(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!s.searches.isListening && s.server.http.listener == nil)
        s.server.setOn(false)
        s.server.setPaused(false)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!s.searches.isListening && !s.server.state.isOn)
    }

    @Test("SRV-001: a server that starts paused does nothing until a window opens")
    func startsPaused() async throws {
        let s = Setup()
        s.defaults.set(["home"], forKey: "sharingNetworks")
        let searches = FakeSearches()
        let server = LibraryServer(
            defaults: s.defaults, isPaused: true, networks: s.network, searches: searches,
            identify: { _ in nil }, name: { _ in nil }, isNear: { _ in true })
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.state.isOn && !searches.isListening && server.http.listener == nil)
        server.setPaused(false)
        #expect(await eventually { searches.isListening })
    }

    @Test("SRV-002: the choice and the identity of the server survive a restart")
    func restart() async throws {
        let s = Setup()
        s.server.setOn(true)
        let id = s.server.id
        s.restart()
        #expect(s.server.id == id && s.server.state.isOn)
        #expect(await s.isFound())
    }

    @Test("SRV-002: a server that cannot start says so, and can be tried again")
    func failure() async throws {
        let s = Setup()
        s.searches.state.withLockUnchecked { $0.fails = true }
        s.server.setOn(true)
        #expect(await eventually { s.server.state.hasFailed })
        s.searches.state.withLockUnchecked { $0.fails = false }
        s.server.setOn(false)
        s.server.setOn(true)
        #expect(await eventually { s.searches.isListening && !s.server.state.hasFailed })
    }

    @Test("SRV-002: a server that cannot start tries again by itself, until it is turned off")
    func retrying() async throws {
        let s = Setup(retries: [.milliseconds(20), .milliseconds(50)])
        s.searches.state.withLockUnchecked { $0.fails = true }
        s.server.setOn(true)
        #expect(await eventually { s.server.state.hasFailed })
        #expect(await eventually { s.searches.state.withLockUnchecked { $0.starts } >= 4 })
        s.searches.state.withLockUnchecked { $0.fails = false }
        #expect(await s.isFound() && !s.server.state.hasFailed)

        s.searches.state.withLockUnchecked { $0.fails = true }
        s.server.http.listener?.cancel()
        #expect(await eventually { s.server.state.hasFailed })
        s.server.setOn(false)
        try await Task.sleep(for: .milliseconds(100))
        let starts = s.searches.state.withLockUnchecked { $0.starts }
        try await Task.sleep(for: .milliseconds(200))
        #expect(s.searches.state.withLockUnchecked { $0.starts } == starts && !s.server.state.hasFailed)
    }

    @Test("SRV-002: a server that the system ends says so at once, and comes back by itself")
    func loss() async throws {
        let s = Setup(isAllowed: true, retries: [.milliseconds(300)])
        s.server.setOn(true)
        #expect(await s.isFound())
        let answers = s.searches.answers.count
        s.server.http.listener?.cancel()
        #expect(await eventually { s.server.state.hasFailed })
        s.searches.search()
        #expect(s.searches.answers.count == answers, "No address that leads nowhere")
        #expect(await s.isFound() && !s.server.state.hasFailed)
        #expect(try await HTTPClient(timeout: 2).request(try #require(s.location)).status == 200)
    }

    @Test("WIIM-001: the description is complete, and the empty library can be browsed")
    func description() async throws {
        let s = Setup(isAllowed: true)
        s.server.setOn(true)
        #expect(await s.isFound())
        let base = try #require(s.location)
        let client = HTTPClient(timeout: 2)
        let root = try XMLDocument(data: try await client.request(base).body)
        func texts(_ document: XMLDocument, _ name: String) throws -> [String] {
            try document.nodes(forXPath: "//*[local-name()='\(name)']").compactMap(\.stringValue)
        }
        #expect(try texts(root, "UDN") == ["uuid:\(s.server.id)"])
        #expect(try texts(root, "deviceType") == [ServerSearch.deviceType])
        for path in try texts(root, "SCPDURL") {
            let url = try #require(URL(string: path, relativeTo: base)).absoluteURL
            let service = try XMLDocument(data: try await client.request(url).body)
            // Every argument refers to a variable that exists.
            let known = Set(try service.nodes(forXPath: "//*[local-name()='stateVariable']/*[local-name()='name']").compactMap(\.stringValue))
            #expect(try !known.isEmpty && known.isSuperset(of: texts(service, "relatedStateVariable")))
        }

        func call(_ path: String, _ service: String, _ action: String, _ body: String) async throws -> (Int, XMLDocument) {
            let answer = try await client.request(
                URL(string: path, relativeTo: base)!.absoluteURL, method: "POST",
                fields: ["SOAPACTION": "\"urn:schemas-upnp-org:service:\(service):1#\(action)\""],
                body: Data("<s:Envelope xmlns:s=\"x\"><s:Body><u:\(action) xmlns:u=\"y\">\(body)</u:\(action)></s:Body></s:Envelope>".utf8))
            return (answer.status, try XMLDocument(data: answer.body))
        }
        func browse(_ id: String, _ flag: String) async throws -> (Int, XMLDocument) {
            try await call("/directory", "ContentDirectory", "Browse", "<ObjectID>\(id)</ObjectID><BrowseFlag>\(flag)</BrowseFlag>")
        }
        let (status, children) = try await browse("0", "BrowseDirectChildren")
        #expect(try status == 200 && texts(children, "TotalMatches") == ["0"])
        let result = try #require(try texts(children, "Result").first)
        #expect(try XMLDocument(xmlString: result).rootElement()?.localName == "DIDL-Lite")
        #expect(try texts(await browse("0", "BrowseMetadata").1, "NumberReturned") == ["1"])
        let missing = try await browse("7", "BrowseMetadata")
        #expect(try missing.0 == 500 && texts(missing.1, "errorCode") == ["701"])
        let unknown = try await call("/directory", "ContentDirectory", "DestroyObject", "")
        #expect(try unknown.0 == 500 && texts(unknown.1, "errorCode") == ["401"])
        let formats = try await call("/connections", "ConnectionManager", "GetProtocolInfo", "")
        #expect(try texts(formats.1, "Source")[0].contains("http-get:*:audio/flac:*"))
        #expect(try await client.request(URL(string: "/etc/passwd", relativeTo: base)!.absoluteURL).status == 404)
    }

    // MARK: - Browsing

    /// 450 folders, an album with one odd track, and a file.
    private struct FakeLibrary: ServedLibrary {
        let track: URL
        func version() async -> UInt32 { 77 }
        func entry(_ id: String) async -> ServedEntry? {
            id == "album" ? ServedEntry(id: "album", parent: "0", kind: .album, title: "A & B") : nil
        }
        func page(of id: String, from start: Int, count: Int) async -> ServedPage? {
            if id == "album" {
                var entry = ServedEntry(
                    id: "album/5", parent: "album", kind: .track(5, album: 3, file: track),
                    title: "<b>\u{1} \"Q\" & \u{1F3B5}" + String(repeating: "x", count: 5_000))
                (entry.artist, entry.album, entry.number, entry.duration) = ("Jan", "A & B", 4, 3_725.6)
                entry.cover = 3
                return ServedPage(entries: [entry], total: 1)
            }
            guard id == "0" else { return nil }
            let all = (0..<450).map { ServedEntry(id: "f\($0)", parent: "0", kind: .folder, title: "Folder \($0)") }
            return ServedPage(entries: Array(all.dropFirst(start).prefix(count)), total: all.count)
        }
        func file(track id: Int64, album: Int64) async -> URL? { id == 5 && album == 3 ? track : nil }
        func cover(album: Int64) async -> Data? { album == 3 ? Data([0xFF, 0xD8, 1]) : nil }
    }
    private static func withLibrary(_ test: (FakeLibrary, Data) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kvil-\(UUID()).flac")
        let data = Data((0..<5_000).map { UInt8($0 % 251) })
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try await test(FakeLibrary(track: file), data)
    }
    private struct Answer {
        var status: Int
        var document: XMLDocument
        func text(_ name: String) throws -> String? {
            try document.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue
        }
        func list() throws -> XMLDocument {
            let result = try #require(try text("Result"))
            return try XMLDocument(xmlString: result)
        }
    }
    private static func ask(_ base: URL, _ arguments: String, action: String = "Browse") async throws -> Answer {
        let answer = try await HTTPClient(timeout: 5).request(
            URL(string: "/directory", relativeTo: base)!.absoluteURL, method: "POST",
            fields: ["SOAPACTION": "\"\(ServerSearch.serviceTypes[0])#\(action)\""],
            body: Data("<a>\(arguments)</a>".utf8))
        return Answer(status: answer.status, document: try XMLDocument(data: answer.body))
    }
    private static func children(_ id: String, _ start: String, _ count: String) -> String {
        """
        <ObjectID>\(id)</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag>\
        <StartingIndex>\(start)</StartingIndex><RequestedCount>\(count)</RequestedCount>
        """
    }

    @Test("WIIM-001: a long list is sent in parts, and what makes no sense is refused")
    func paging() async throws {
        try await Self.withLibrary { library, _ in
            let s = Setup(isAllowed: true, library: library)
            s.server.setOn(true)
            #expect(await s.isFound())
            let base = try #require(s.location)
            // The first and last entry, and how many.
            for (start, count, first, returned) in [
                ("0", "0", "f0", 200), ("0", "4294967295", "f0", 200), ("200", "200", "f200", 200),
                ("400", "200", "f400", 50), ("7", "3", "f7", 3), ("450", "10", nil, 0),
                ("4294967295", "10", nil, 0),
            ] as [(String, String, String?, Int)] {
                let answer = try await Self.ask(base, Self.children("0", start, count))
                #expect(answer.status == 200)
                #expect(try answer.text("NumberReturned") == "\(returned)" && answer.text("TotalMatches") == "450")
                #expect(try answer.text("UpdateID") == "77")
                let list = try answer.list().rootElement()?.children ?? []
                #expect(list.count == returned)
                #expect((list.first as? XMLElement)?.attribute(forName: "id")?.stringValue == first)
            }
            for (start, count) in [("-1", "5"), ("0", "-5"), ("x", "5"), ("99999999999999999999", "5"), ("0", "1.5")] {
                let answer = try await Self.ask(base, Self.children("0", start, count))
                #expect(try answer.status == 500 && answer.text("errorCode") == "402")
            }
            #expect(try await Self.ask(base, Self.children("nothing", "0", "0")).text("errorCode") == "701")
            #expect(try await Self.ask(base, "", action: "GetSystemUpdateID").text("Id") == "77")
            let top = try await Self.ask(base, "<ObjectID>0</ObjectID><BrowseFlag>BrowseMetadata</BrowseFlag>").list()
            #expect((top.rootElement()?.children?.first as? XMLElement)?.attribute(forName: "childCount")?.stringValue == "450")
        }
    }

    @Test("WIIM-001, SRV-004: a track tells where its original file and album art are, whatever its name is")
    func fetching() async throws {
        try await Self.withLibrary { library, data in
            let s = Setup(isAllowed: true, library: library)
            s.server.setOn(true)
            #expect(await s.isFound())
            let base = try #require(s.location)
            let client = HTTPClient(timeout: 5)
            let list = try await Self.ask(base, Self.children("album", "0", "0")).list()
            func text(_ name: String) throws -> String? {
                try list.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue
            }
            let title = try #require(try text("title"))
            #expect(title.hasPrefix("<b> \"Q\" & \u{1F3B5}xxx") && title.unicodeScalars.count == 499)
            #expect(try text("artist") == "Jan" && text("album") == "A & B" && text("originalTrackNumber") == "4")
            let res = try #require(try list.nodes(forXPath: "//*[local-name()='res']").first as? XMLElement)
            #expect(res.attribute(forName: "duration")?.stringValue == "1:02:05")
            #expect(res.attribute(forName: "protocolInfo")?.stringValue?.hasPrefix("http-get:*:audio/flac:") == true)

            let file = try #require(res.stringValue.flatMap { URL(string: $0) })
            #expect(file.host() == base.host() && file.port == base.port && file.path() == "/track/3/5.flac")
            let whole = try await client.request(file)
            #expect(whole.status == 200 && whole.body == data)
            let part = try await client.request(file, fields: ["Range": "bytes=100-199"])
            #expect(part.status == 206 && part.body == data[100..<200])
            #expect(try Data(contentsOf: library.track) == data)
            let art = try #require(try text("albumArtURI").flatMap { URL(string: $0) })
            #expect(try await client.request(art).body == Data([0xFF, 0xD8, 1]))

            // Only by numbers that belong together, and only to read.
            for path in [
                "/track/4/5.flac", "/track/3/6.flac", "/track/5", "/track/3/x", "/track/3/", "/cover/9.jpg",
                "/cover/", "/", "/track/3/99999999999999999999", "/track/3/..%2F..%2Fetc%2Fpasswd",
                "/track/3" + library.track.path,
            ] {
                let url = try #require(URL(string: path, relativeTo: base)).absoluteURL
                #expect(try await client.request(url).status == 404, "\(path)")
            }
            #expect(try await client.request(file, method: "DELETE").status == 404)
            #expect(try await client.request(file, method: "PUT", body: Data([1])).status == 404)
            #expect(try Data(contentsOf: library.track) == data)
        }
    }

    @Test("SRV-003: a device that is not allowed gets no track, album art or sign of a change, and the user is asked")
    func fetchingUnasked() async throws {
        try await Self.withLibrary { library, data in
            for path in ["/track/3/5.flac", "/cover/3.jpg"] {
                let s = Setup(library: library)
                s.server.setOn(true)
                #expect(await s.isFound())
                let base = try #require(s.location)
                let url = URL(string: path, relativeTo: base)!.absoluteURL
                #expect(try await Self.ask(base, "", action: "GetSystemUpdateID").text("Id") == "1")
                #expect(s.server.state.question == nil)
                let refused = try await HTTPClient(timeout: 5).request(url)
                #expect(refused.status == 500 && refused.body.range(of: data.prefix(50)) == nil)
                #expect(s.server.state.question?.id == "phone")
                async let waiting = HTTPClient(timeout: 5).request(url)
                s.server.answer("phone", isAllowed: true)
                #expect(try await waiting.status == 200)
                s.server.forgetAnswers()
                #expect(try await HTTPClient(timeout: 5).request(url).status == 500)
                s.server.answer("phone", isAllowed: false)
                #expect(try await HTTPClient(timeout: 5).request(url).status == 500)
                #expect(s.server.state.question == nil)
            }
        }
    }
}

private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
