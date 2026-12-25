import Darwin
import Foundation
import Testing
import os

@testable import MusicaNetwork

struct SharingPolicyTests {
    @Test("SRV-002: closed by default, and open only on networks where it was turned on")
    func networks() {
        var policy = SharingPolicy(approved: ["tv": "TV"])
        #expect(!policy.isOpen && !policy.allows("tv"))
        policy.move(to: .networks(["home"]))
        #expect(!policy.isOpen && !policy.allows("tv"))
        policy.setOpen(true)
        #expect(policy.isOpen && policy.allows("tv"))
        for place in [NetworkPlace.networks(["cafe"]), .networks(["home", "cafe"]), .unidentified, .none] {
            policy.move(to: place)
            #expect(!policy.isOpen && !policy.allows("tv"))
        }
        // An unidentified network cannot be opened.
        policy.move(to: .unidentified)
        policy.setOpen(true)
        #expect(!policy.isOpen && policy.networks == ["home"])
        policy.move(to: .networks(["home"]))
        #expect(policy.isOpen)
        policy.setOpen(false)
        #expect(!policy.isOpen && policy.networks.isEmpty)
    }

    @Test("SRV-003: devices are listed, and nothing is approved by itself")
    func devices() {
        var policy = SharingPolicy(networks: ["home"])
        policy.see("a", name: nil, at: "192.168.1.2")
        #expect(policy.devices.isEmpty)  // not on that network
        policy.move(to: .networks(["home"]))
        policy.see("a", name: nil, at: "192.168.1.2")
        policy.see("b", name: "Living Room", at: "192.168.1.3")
        policy.approve("never seen", true)
        #expect(policy.devices.map(\.name) == ["Device at 192.168.1.2", "Living Room"])
        #expect(policy.devices.allSatisfy { !$0.isApproved } && !policy.allows("b"))
        policy.approve("b", true)
        #expect(policy.allows("b") && !policy.allows("a"))
        #expect(policy.devices.map(\.id) == ["b", "a"])
        // The name stays when only the address is known, and the device is known by its ID.
        policy.see("b", name: nil, at: "192.168.1.9")
        #expect(policy.devices[0].name == "Living Room" && policy.devices[0].address == "192.168.1.9")
        policy.approve("b", false)
        #expect(!policy.allows("b") && policy.devices.count == 2)
        for index in 0..<200 { policy.see("x\(index)", name: nil, at: "192.168.1.4") }
        #expect(policy.devices.count == SharingPolicy.limit)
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
        #expect(ServerSearch(Data("NOTIFY * HTTP/1.1\r\nNTS: ssdp:alive\r\n\r\n".utf8)) == nil)
        #expect(ServerSearch(Data([0xFF, 0, 1])) == nil && ServerSearch(Data()) == nil)
    }

    @Test("SRV-003: a hardware address is read from macOS's table of neighbours")
    func neighbours() throws {
        func entry(_ host: String, _ hardware: [UInt8]) -> [UInt8] {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            inet_pton(AF_INET, host, &address.sin_addr)
            let name = Array("en0".utf8)
            let link: [UInt8] =
                [20, UInt8(AF_LINK), 4, 0, 6, UInt8(name.count), UInt8(hardware.count), 0] + name
                + hardware + Array(repeating: 0, count: 9 - hardware.count)
            var header = rt_msghdr()
            header.rtm_msglen = UInt16(
                MemoryLayout<rt_msghdr>.size + MemoryLayout<sockaddr_in>.size + link.count)
            return withUnsafeBytes(of: header, Array.init) + withUnsafeBytes(of: address, Array.init) + link
        }
        // The first has not answered yet.
        let table = entry("192.168.1.2", []) + entry("192.168.1.3", [2, 0, 0, 0, 0, 9])
        func find(_ host: String, _ table: [UInt8]) -> [UInt8]? {
            var address = in_addr()
            inet_pton(AF_INET, host, &address)
            return Neighbours.find(address.s_addr, in: table[...])
        }
        #expect(find("192.168.1.3", table) == [2, 0, 0, 0, 0, 9])
        #expect(find("192.168.1.2", table) == nil && find("192.168.1.4", table) == nil)
        for length in 0..<table.count { _ = find("192.168.1.3", Array(table[..<length])) }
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
        let searches = FakeSearches()
        let suite = "musica-test-\(UUID())"
        let defaults: UserDefaults
        private(set) var server: LibraryServer
        init() {
            defaults = UserDefaults(suiteName: suite)!
            server = LibraryServer(
                defaults: defaults, networks: network, searches: searches, identify: { "id of \($0)" })
        }
        deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }
        func restart() {
            server = LibraryServer(
                defaults: defaults, networks: network, searches: searches, identify: { "id of \($0)" })
        }
        /// Where the last answer says the server is.
        var location: URL? {
            searches.answers.last?.components(separatedBy: "\r\n")
                .first { $0.hasPrefix("LOCATION: ") }.flatMap { URL(string: String($0.dropFirst(10))) }
        }
        func opensAndApproves() async -> Bool {
            server.setOn(true)
            guard await eventually({ self.searches.isListening }) else { return false }
            searches.search()
            guard await eventually({ self.server.state.devices.count == 1 }) else { return false }
            server.approve("id of 127.0.0.1", true)
            searches.search()
            return await eventually { self.location != nil }
        }
    }
    private static func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("SRV-002, SRV-003: nothing runs until turned on, and only approved devices get an answer")
    func approval() async throws {
        let s = Setup()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!s.searches.isListening && s.server.state.place == .network && !s.server.state.isOn)
        s.server.setOn(true)
        #expect(await Self.eventually { s.searches.isListening })
        s.searches.search("urn:dial-multiscreen-org:service:dial:1")
        s.searches.search()
        #expect(await Self.eventually { s.server.state.devices.count == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.searches.answers.isEmpty)
        #expect(s.server.state.devices.map(\.name) == ["Device at 127.0.0.1"])

        s.server.approve("id of 127.0.0.1", true)
        s.searches.search("ssdp:all")
        #expect(await Self.eventually { s.searches.answers.count == 5 })
        let url = try #require(s.location)
        let client = HTTPClient(timeout: 2)
        #expect(try await client.request(url).status == 200)

        // Not even a refusal, which would tell that something is there.
        s.server.approve("id of 127.0.0.1", false)
        await #expect(throws: (any Error).self) { try await client.request(url) }
        s.searches.search()
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.searches.answers.count == 5)
    }

    @Test("SRV-002: another network closes the server at once, and coming home opens it again")
    func networks() async throws {
        let s = Setup()
        #expect(await s.opensAndApproves())
        let url = try #require(s.location)
        s.network.move(to: .networks(["cafe"]))
        #expect(!s.server.state.isOn && s.server.state.devices.isEmpty)
        await #expect(throws: (any Error).self) { try await HTTPClient(timeout: 2).request(url) }
        #expect(await Self.eventually { !s.searches.isListening })
        s.network.move(to: .unidentified)
        s.server.setOn(true)
        #expect(!s.server.state.isOn)
        s.network.move(to: .networks(["home"]))
        #expect(await Self.eventually { s.searches.isListening })
        #expect(s.server.state.devices.map(\.isApproved) == [true])
    }

    @Test("SRV-002, SRV-003: the choices and the identity of the server survive a restart")
    func restart() async throws {
        let s = Setup()
        #expect(await s.opensAndApproves())
        let id = s.server.id
        s.restart()
        #expect(s.server.id == id && s.server.state.isOn)
        #expect(s.server.state.devices.map(\.isApproved) == [true])
    }

    @Test("SRV-003: a known WiiM is suggested by name, but not approved")
    func suggestions() async throws {
        let s = Setup()
        await s.server.suggest(["127.0.0.1": "Living Room"])
        #expect(s.server.state.devices.isEmpty)
        s.server.setOn(true)
        #expect(await Self.eventually { s.server.state.devices.count == 1 })
        #expect(s.server.state.devices.map(\.name) == ["Living Room"])
        #expect(s.server.state.devices.map(\.isApproved) == [false])
    }

    @Test("SRV-002: a server that cannot start says so, and can be tried again")
    func failure() async throws {
        let s = Setup()
        s.searches.state.withLockUnchecked { $0.fails = true }
        s.server.setOn(true)
        #expect(await Self.eventually { s.server.state.hasFailed })
        s.searches.state.withLockUnchecked { $0.fails = false }
        s.server.setOn(false)
        s.server.setOn(true)
        #expect(await Self.eventually { s.searches.isListening && !s.server.state.hasFailed })
    }

    @Test("WIIM-001: the description is complete, and the empty library can be browsed")
    func description() async throws {
        let s = Setup()
        #expect(await s.opensAndApproves())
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
