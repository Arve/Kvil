import Foundation
import KvilNetwork
import os

/// A stand-in for a WiiM on this Mac, with the addresses and answers recorded from a WiiM Amp
/// Ultra by `Scripts/wiim-check.py`. It fetches tracks like a real one. No hardware (TEST-001).
final class FakeWiiM: WiiMDirectory, Sendable {
    static let id = "wiim:test"

    struct Track: Equatable, Sendable {
        var address: String
        var title: String
        var album: String?
        var cover: String?
        /// What was fetched
        var content: Data?
    }
    struct State: Sendable {
        var devices = [FoundWiiM(id: FakeWiiM.id, name: "Living Room")]
        var isBlocked = false
        var search = DeviceSearch.automatic
        var isRemembered = false
        var isGone = false
        var hasNetwork = true
        var hasMoved = false
        var status = "stop"
        var mode = 0
        var volume = 25
        var seconds = 0.0
        var track: Track?
        /// The playlist, and where it is.
        var name = ""
        var list: [Track] = []
        var index = 0
        /// Kinds of files that never play. The device either waits or goes on by itself.
        var unplayable: Set<String> = []
        var skipsUnplayable = false
        var refusesMore = false
        var refusesLists = false
        var repeats = false
        /// The track ends right after the next answer about the status.
        var endsAfterStatus = false
        var hidesAddress = false
        /// Requests to the playlist service that get no answer for now. All others are answered.
        var stuck: Set<String> = []
        /// How many have come.
        var stuckRequests = 0
        /// Where to report changes, and how often the device was asked for its status.
        var listeners: [String] = []
        var questions = 0
        /// Everything that changes something, in order.
        var commands: [String] = []

        mutating func play(_ new: Int) {
            index = repeats && new == list.count ? 0 : new
            seconds = 0
            guard list.indices.contains(index) else {
                status = "stop"
                return
            }
            track = list[index]
            mode = 10
            let kind = URL(string: list[index].address)?.pathExtension ?? ""
            guard unplayable.contains(kind) else {
                status = "play"
                return
            }
            if skipsUnplayable { play(index + 1) } else { status = "stop" }
        }
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    private let stream = AsyncStream.makeStream(of: Void.self)
    private let server: HTTPServer
    private let port: UInt16

    init() async throws {
        let state = state
        server = HTTPServer { await Self.answer($0, state) }
        port = try await server.start()
    }
    deinit { server.stop() }

    var now: State { state.withLock { $0 } }
    func change(_ change: @Sendable (inout State) -> Void) { state.withLock(change) }

    /// Tells Kvil that something changed.
    func notify() async {
        guard let address = now.listeners.first.flatMap(URL.init(string:)) else { return }
        var request = URLRequest(url: address)
        request.httpMethod = "NOTIFY"
        _ = try? await URLSession.shared.data(for: request)
    }

    /// The track ends, and the next one of the playlist follows.
    func finishTrack() { change { $0.play($0.index + 1) } }
    /// Somebody starts something else, such as Spotify.
    func takeOver(mode: Int, keepsAddress: Bool = false) {
        change {
            $0.mode = mode
            $0.status = "play"
            if !keepsAddress { $0.track = Track(address: "other:1", title: "Their Song") }
        }
    }

    // MARK: - WiiMDirectory

    var devices: [FoundWiiM] { now.devices }
    var isBlocked: Bool { now.isBlocked }
    var search: DeviceSearch { now.search }
    func scan() {
        change { $0.search = .requested }
        stream.continuation.yield()
    }
    func remember() { change { $0.isRemembered = true } }
    func changes() -> AsyncStream<Void> { stream.stream }
    func forget(_ id: String) { list([]) }
    func hasNetwork(from address: String?) -> Bool { now.hasNetwork }
    func addresses() async -> [String: String] {
        Dictionary(uniqueKeysWithValues: now.devices.map { ("127.0.0.1", $0.name) })
    }
    func hasMoved(from address: String) -> Bool { now.hasMoved }
    func list(_ devices: [FoundWiiM]) {
        change { $0.devices = devices }
        stream.continuation.yield()
    }
    func open(_ id: String) async throws -> WiiMDevice {
        let base = URL(string: "http://127.0.0.1:\(port)")!
        return try await WiiMDevice(
            descriptions: [base.appending(path: "description.xml")], apis: [base], timeout: 1)
    }

    // MARK: - Answers

    private static func answer(
        _ request: HTTPRequest, _ state: OSAllocatedUnfairLock<State>
    ) async -> HTTPResponse {
        func text(_ text: String) -> HTTPResponse { HTTPResponse(body: .data(Data(text.utf8))) }
        if state.withLock({ $0.isGone }) { return HTTPResponse(500, body: .data(Data())) }
        if request.path == "/description.xml" {
            return text("""
                <root xmlns="urn:schemas-upnp-org:device-1-0"><device><serviceList><service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <controlURL>/upnp/control/rendertransport1</controlURL>
                <eventSubURL>/upnp/event/rendertransport1</eventSubURL></service><service>
                <serviceType>urn:schemas-wiimu-com:service:PlayQueue:1</serviceType>
                <controlURL>/upnp/control/PlayQueue1</controlURL></service></serviceList>
                </device></root>
                """)
        }
        if let command = request.path.split(separator: "=").last, request.method == "GET" {
            return text(api(String(command), state))
        }
        if request.path.hasPrefix("/upnp/event/") {
            let address = (request.fields["callback"] ?? "").trimmingCharacters(in: ["<", ">"])
            state.withLock { if !address.isEmpty { $0.listeners.append(address) } }
            return HTTPResponse(fields: ["SID": "uuid:test"])
        }
        guard request.path.hasPrefix("/upnp/control/"),
            let action = request.fields["soapaction"]?.split(separator: "#").last?.dropLast(),
            let body = try? XMLDocument(data: request.body)
        else { return HTTPResponse(404) }
        func value(_ name: String) -> String {
            (try? body.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue) ?? ""
        }
        let isList = request.path.hasSuffix("PlayQueue1")
        guard let result = await (isList ? playlist : transport)(String(action), value, state) else {
            return HTTPResponse(500)
        }
        return text("""
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
            <u:\(action)Response xmlns:u="x">\(result)</u:\(action)Response></s:Body></s:Envelope>
            """)
    }

    private static func api(_ command: String, _ state: OSAllocatedUnfairLock<State>) -> String {
        state.withLock {
            if command.hasPrefix("setPlayerCmd:vol:"), let volume = Int(command.dropFirst(17)) {
                $0.volume = volume
                $0.commands.append("volume \(volume)")
                return "OK"
            }
            if command == "getPlayerStatusEx" { $0.questions += 1 }
            defer {
                if command == "getPlayerStatusEx", $0.endsAfterStatus {
                    $0.endsAfterStatus = false
                    $0.play($0.index + 1)
                }
            }
            if command == "getMetaInfo" {
                return "{\"metaData\":{\"title\":\"\($0.track?.title ?? "unknow")\",\"artist\":\"Them\"}}"
            }
            return """
                {"type":"0","mode":"\($0.mode)","loop":"4","status":"\($0.status)",\
                "Title":"\(Data(($0.track?.title ?? "").utf8).map { String(format: "%02X", $0) }.joined())",\
                "curpos":"\(Int($0.seconds * 1000))","totlen":"0","vol":"\($0.volume)","mute":"0"}
                """
        }
    }

    /// Nil refuses.
    private static func transport(
        _ action: String, _ value: (String) -> String, _ state: OSAllocatedUnfairLock<State>
    ) async -> String? {
        switch action {
        case "GetPositionInfo":
            return state.withLock {
                "<TrackURI>\($0.hidesAddress ? "" : $0.track?.address ?? "")</TrackURI>"
                    + "<RelTime>00:00:\(String(format: "%02d", Int($0.seconds) % 60))</RelTime>"
            }
        case "Play", "Pause", "Stop", "Seek":
            let target = value("Target")
            return state.withLock {
                $0.commands.append(action == "Seek" ? "seek \(target)" : action.lowercased())
                switch action {
                case "Play": $0.status = "play"
                case "Pause": $0.status = "pause"
                case "Stop": ($0.status, $0.track) = ("stop", nil)
                default: $0.seconds = Double(target.suffix(2)) ?? 0
                }
                return ""
            }
        default: return nil
        }
    }

    /// WiiM's own playlist service.
    private static func playlist(
        _ action: String, _ value: (String) -> String, _ state: OSAllocatedUnfairLock<State>
    ) async -> String? {
        state.withLock { if $0.stuck.contains(action) { $0.stuckRequests += 1 } }
        while state.withLock({ $0.stuck.contains(action) }) {
            // The device goes on with it, also when Kvil no longer waits.
            await Task.detached { try? await Task.sleep(for: .milliseconds(20)) }.value
        }
        switch action {
        case "CreateQueue", "AppendTracksInQueue":
            if action == "CreateQueue", state.withLock({ $0.refusesLists }) { return nil }
            guard let xml = try? XMLDocument(xmlString: value("QueueContext")),
                let nodes = try? xml.nodes(forXPath: "/PlayList/Tracks/*"),
                let name = try? xml.nodes(forXPath: "/PlayList/ListName").first?.stringValue
            else { return nil }
            var tracks: [Track] = []
            for node in nodes {
                func text(_ name: String) -> String {
                    (try? node.nodes(forXPath: name).first?.stringValue) ?? ""
                }
                guard let track = await fetch(text("URL"), text("Metadata")) else { return nil }
                tracks.append(track)
            }
            return state.withLock { [tracks] in
                let titles = tracks.map(\.title).joined(separator: ",")
                if action == "CreateQueue" {
                    $0.commands.append("list \(titles)")
                    ($0.name, $0.list) = (name, tracks)
                } else {
                    guard !$0.refusesMore, name == $0.name else { return nil }
                    $0.commands.append("add \(titles)")
                    $0.list += tracks
                }
                return ""
            }
        case "PlayQueueWithIndex":
            let (name, index) = (value("QueueName"), Int(value("Index")) ?? 0)
            return state.withLock {
                guard name == $0.name, index >= 1, index <= $0.list.count else { return nil }
                $0.commands.append("play \(index)")
                $0.play(index - 1)
                return ""
            }
        default: return nil
        }
    }

    private static func fetch(_ address: String, _ metadata: String) async -> Track? {
        guard let url = URL(string: address), let xml = try? XMLDocument(xmlString: metadata) else {
            return nil
        }
        func value(_ name: String) -> String? {
            try? xml.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue
        }
        let content = try? await URLSession.shared.data(from: url).0
        return Track(
            address: address, title: value("title") ?? "", album: value("album"),
            cover: value("albumArtURI"), content: content)
    }
}
