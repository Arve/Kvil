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
        /// - Parameter isAllowed: The user has allowed the device before.
        init(isAllowed: Bool = false, retries: [Duration] = [.seconds(60)]) {
            self.retries = retries
            defaults = UserDefaults(suiteName: suite)!
            if isAllowed { defaults.set(["phone": true], forKey: "sharingAnswers") }
            server = Self.make(defaults, network, searches, device, near, lookups, retries)
        }
        deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }
        func restart() {
            searches = FakeSearches()
            server = Self.make(defaults, network, searches, device, near, lookups, retries)
        }
        private static func make(
            _ defaults: UserDefaults, _ network: FakeNetwork, _ searches: FakeSearches,
            _ device: OSAllocatedUnfairLock<String?>,
            _ near: OSAllocatedUnfairLock<Set<String>>,
            _ lookups: OSAllocatedUnfairLock<Int>, _ retries: [Duration]
        ) -> LibraryServer {
            LibraryServer(
                defaults: defaults, networks: network, searches: searches,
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
}

private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
