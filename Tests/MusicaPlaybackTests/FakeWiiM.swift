import Foundation
import MusicaNetwork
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
        var isGone = false
        var status = "stop"
        var mode = 0
        var volume = 25
        var seconds = 0.0
        var track: Track?
        var next: Track?
        /// Kinds of files that are accepted but never play, and that are refused at once.
        var unplayable: Set<String> = []
        var refused: Set<String> = []
        /// Everything that changes something, in order.
        var commands: [String] = []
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

    /// The track ends, and the next one follows if the device has it.
    func finishTrack() {
        change {
            $0.track = $0.next
            $0.next = nil
            $0.seconds = 0
            if $0.track == nil { $0.status = "stop" }
        }
    }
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
    func changes() -> AsyncStream<Void> { stream.stream }
    func forget(_ id: String) { list([]) }
    func list(_ devices: [FoundWiiM]) {
        change { $0.devices = devices }
        stream.continuation.yield()
    }
    func open(_ id: String) async throws -> WiiMDevice {
        let base = URL(string: "http://127.0.0.1:\(port)")!
        return try await WiiMDevice(
            descriptions: [base.appending(path: "description.xml")], apis: [base], timeout: 0.5)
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
                <controlURL>/upnp/control/rendertransport1</controlURL></service></serviceList>
                </device></root>
                """)
        }
        if let command = request.path.split(separator: "=").last, request.method == "GET" {
            return text(api(String(command), state))
        }
        guard request.path == "/upnp/control/rendertransport1",
            let action = request.fields["soapaction"]?.split(separator: "#").last?.dropLast(),
            let body = try? XMLDocument(data: request.body)
        else { return HTTPResponse(404) }
        func value(_ name: String) -> String {
            (try? body.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue) ?? ""
        }
        guard let result = await transport(String(action), value, state) else {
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
            if command == "getMetaInfo" {
                return "{\"metaData\":{\"title\":\"\($0.track?.title ?? "unknow")\",\"artist\":\"Them\"}}"
            }
            return """
                {"type":"0","mode":"\($0.mode)","loop":"4","status":"\($0.status)",\
                "curpos":"\(Int($0.seconds * 1000))","totlen":"0","vol":"\($0.volume)","mute":"0"}
                """
        }
    }

    /// Nil refuses.
    private static func transport(
        _ action: String, _ value: (String) -> String, _ state: OSAllocatedUnfairLock<State>
    ) async -> String? {
        switch action {
        case "SetAVTransportURI", "SetNextAVTransportURI":
            let isNext = action == "SetNextAVTransportURI"
            let prefix = isNext ? "Next" : "Current"
            guard
                let track = await fetch(value(prefix + "URI"), value(prefix + "URIMetaData")),
                let url = URL(string: track.address)
            else { return nil }
            return state.withLock {
                guard !$0.refused.contains(url.pathExtension) else { return nil }
                $0.commands.append((isNext ? "next " : "load ") + track.title)
                if isNext {
                    $0.next = track
                } else {
                    ($0.track, $0.next, $0.status, $0.seconds, $0.mode) = (track, nil, "stop", 0, 2)
                }
                return ""
            }
        case "GetPositionInfo":
            return state.withLock {
                "<TrackURI>\($0.track?.address ?? "")</TrackURI>"
                    + "<RelTime>00:00:\(String(format: "%02d", Int($0.seconds) % 60))</RelTime>"
            }
        case "Play", "Pause", "Stop", "Seek":
            let target = value("Target")
            return state.withLock {
                $0.commands.append(action == "Seek" ? "seek \(target)" : action.lowercased())
                switch action {
                case "Play":
                    let kind = $0.track.flatMap { URL(string: $0.address)?.pathExtension } ?? ""
                    $0.status = $0.unplayable.contains(kind) ? "stop" : "play"
                case "Pause": $0.status = "pause"
                case "Stop": ($0.status, $0.track, $0.next) = ("stop", nil, nil)
                default: $0.seconds = Double(target.suffix(2)) ?? 0
                }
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
