import Foundation
import Testing
import os

@testable import MusicaNetwork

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

    @Test("WIIM-001: searches for a media server are understood, others are not Musica's")
    func matches() throws {
        func count(_ target: String) throws -> Int {
            try #require(ServerSearch(Self.search(target))).matches(server: "id").count
        }
        #expect(try count("ssdp:all") == 5)
        #expect(try count(ServerSearch.deviceType) == 1 && count("uuid:id") == 1)
        #expect(try count("urn:schemas-upnp-org:service:ContentDirectory:1") == 1)
        #expect(try count("urn:dial-multiscreen-org:service:dial:1") == 0 && count("uuid:other") == 0)
        #expect(ServerSearch(Self.search("ssdp:all", man: "x")) == nil)
        #expect(ServerSearch(Self.search("ssdp:all"))?.client == nil)
        #expect(ServerSearch(Self.search("ssdp:all\r\nUSER-AGENT: iOS/27 X/1"))?.client == "iOS/27 X/1")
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
        }
        let state = OSAllocatedUnfairLock(uncheckedState: State())
        func start(_ heard: @escaping @Sendable (Data, String, UInt16) -> Void) throws {
            try state.withLockUnchecked {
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
            state.withLockUnchecked { $0.heard }?(ServerSearchTests.search(target), "127.0.0.1", 5000)
        }
    }
    private final class Setup {
        let network = FakeNetwork()
        /// One for each server, because an old one stops its own when it goes away.
        private(set) var searches = FakeSearches()
        /// The WiiM devices that Musica has found.
        let players = OSAllocatedUnfairLock<Set<String>>(initialState: ["127.0.0.1"])
        let suite = "musica-test-\(UUID())"
        let defaults: UserDefaults
        private(set) var server: LibraryServer
        init() {
            defaults = UserDefaults(suiteName: suite)!
            server = Self.make(defaults, network, searches, players)
        }
        deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }
        func restart() {
            searches = FakeSearches()
            server = Self.make(defaults, network, searches, players)
        }
        private static func make(
            _ defaults: UserDefaults, _ network: FakeNetwork, _ searches: FakeSearches,
            _ players: OSAllocatedUnfairLock<Set<String>>
        ) -> LibraryServer {
            LibraryServer(
                defaults: defaults, networks: network, searches: searches, patience: .zero,
                players: { players.withLock { $0 } })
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
    @Test("SRV-002, SRV-003: nothing runs until turned on, and then a known WiiM just finds it")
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

    @Test("SRV-003: a device that is not a known WiiM gets no answer at all")
    func strangers() async throws {
        let s = Setup()
        s.server.setOn(true)
        #expect(await s.isFound())
        let url = try #require(s.location)
        // A WiiM that misses one question is not cut off.
        s.players.withLock { $0 = [] }
        s.searches.search()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await s.isFound())
        // The same address, but the WiiM has moved to another one.
        s.players.withLock { $0 = ["127.0.0.2"] }
        s.searches.search()
        try await Task.sleep(for: .milliseconds(100))
        let count = s.searches.answers.count
        for _ in 0..<5 { s.searches.search() }
        #expect(s.searches.answers.count == count)
        // Not even a refusal, which would tell that something is there.
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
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

    @Test("WIIM-001: the description is complete, and the empty library can be browsed")
    func description() async throws {
        let s = Setup()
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
