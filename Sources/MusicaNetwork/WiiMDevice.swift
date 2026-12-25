import Foundation
import os

/// What Musica tells a device about a track.
public struct TrackDescription: Sendable {
    public var title: String
    public var artist: String?
    public var album: String?
    public var url: URL
    public var cover: URL?

    public init(
        title: String, artist: String?, album: String?, url: URL, cover: URL?
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.url = url
        self.cover = cover
    }
}

public enum WiiMError: Error, Equatable {
    /// The device answered, but said no.
    case refused
    /// It answered something that makes no sense.
    case notUnderstood
}

/// One WiiM on the network. Its playlist service plays the music (D-058), UPnP controls it, and
/// WiiM's own API gives status and volume (D-054).
public struct WiiMDevice: Sendable {
    public struct Status: Equatable, Sendable {
        public enum State: Equatable, Sendable { case playing, paused, loading, stopped }
        public var state: State
        /// Which kind of source plays, as a number of the WiiM API.
        public var mode: Int
        /// 0 to 100
        public var volume: Int
        public var seconds: Double
        /// Of whatever is playing, if the device tells.
        public var title: String?
    }
    public struct Place: Equatable, Sendable {
        public var address: String
        public var seconds: Double
    }

    /// This Mac's address as the device sees it.
    public let localHost: String
    private let transport: URL
    private let playlists: URL
    private let api: URL
    private let client: HTTPClient
    /// For questions, where a late answer is of no use.
    private let quick: HTTPClient
    private let events: [URL]

    private static let service = "urn:schemas-upnp-org:service:AVTransport:1"
    private static let volumeService = "urn:schemas-upnp-org:service:RenderingControl:1"
    private static let playlistService = "urn:schemas-wiimu-com:service:PlayQueue:1"

    /// Where a device usually has its description, and its API.
    public static func usualAddresses(_ host: String) -> (descriptions: [URL], apis: [URL]) {
        (
            [49152, 59152].compactMap { URL(string: "http://\(host):\($0)/description.xml") },
            ["https", "http"].compactMap { URL(string: "\($0)://\(host)") }
        )
    }

    /// Reads where the device wants to be controlled. Changes nothing on it.
    public init(descriptions: [URL], apis: [URL], timeout: Double = 5) async throws {
        client = HTTPClient(timeout: timeout)
        quick = HTTPClient(timeout: min(2, timeout))
        (transport, playlists, events, localHost) = try await Self.first(descriptions) { [client] url in
            let answer = try await client.request(url)
            guard answer.status == 200, let localHost = answer.localHost else {
                throw WiiMError.notUnderstood
            }
            let services = try Self.xml(answer.body)
                .nodes(forXPath: "//*[local-name()='service']")
            func control(_ service: String, _ key: String = "controlURL") throws -> URL {
                let path = services.first { Self.value("serviceType", in: $0) == service }
                    .flatMap { Self.value(key, in: $0) }
                // A description must not send Musica to another machine.
                guard let path, let control = URL(string: path, relativeTo: url)?.absoluteURL,
                    control.host() == url.host()
                else { throw WiiMError.notUnderstood }
                return control
            }
            let events = [Self.service, Self.volumeService, Self.playlistService]
                .compactMap { try? control($0, "eventSubURL") }
            return (
                try control(Self.service), try control(Self.playlistService), events, localHost
            )
        }
        api = try await Self.first(apis) { [client] url in
            _ = try Self.status(try await Self.ask("getPlayerStatusEx", url, client))
            return url
        }
    }

    private static func first<T>(
        _ urls: [URL], _ work: (URL) async throws -> T
    ) async throws -> T {
        var failure: any Error = WiiMError.notUnderstood
        for url in urls {
            do { return try await work(url) } catch { failure = error }
        }
        throw failure
    }

    // MARK: - Playing (UPnP)

    /// Gives the device a whole playlist, as WiiM's own app does, and starts it.
    /// `index` counts from 0. The device counts from 1.
    public func start(_ playlist: String, _ tracks: [TrackDescription], at index: Int) async throws {
        try await tell(
            playlists, Self.playlistService, "CreateQueue",
            [("QueueContext", Self.context(playlist, tracks))])
        try await jump(to: index, in: playlist)
    }
    /// Plays another track of a playlist that the device already has.
    public func jump(to index: Int, in playlist: String) async throws {
        try await tell(
            playlists, Self.playlistService, "PlayQueueWithIndex",
            [("QueueName", playlist), ("Index", "\(index + 1)")])
    }
    public func append(_ tracks: [TrackDescription], to playlist: String) async throws {
        try await tell(
            playlists, Self.playlistService, "AppendTracksInQueue",
            [("QueueContext", Self.context(playlist, tracks))])
    }
    public func play() async throws { try await tell("Play", [("Speed", "1")]) }
    public func pause() async throws { try await tell("Pause") }
    public func stop() async throws { try await tell("Stop") }
    /// In whole seconds, the finest step there is.
    public func seek(to seconds: Double) async throws {
        try await tell("Seek", [("Unit", "REL_TIME"), ("Target", Self.clock(seconds))])
    }

    public func place() async throws -> Place {
        let answer = try await tell(
            transport, Self.service, "GetPositionInfo", [("InstanceID", "0")], quick)
        return Place(
            address: Self.value("TrackURI", in: answer) ?? "",
            seconds: Self.seconds(Self.value("RelTime", in: answer) ?? "") ?? 0)
    }

    // MARK: - Events (UPnP)

    public struct Subscription: Sendable {
        var url: URL
        var id: String
    }
    /// How long the device keeps reporting without hearing from Musica again.
    public static let subscriptionTime = Duration.seconds(1800)

    /// Asks the device to call an address when something changes. Returns what it agreed to.
    public func subscribe(_ address: URL) async -> [Subscription] {
        var agreed: [Subscription] = []
        for url in events {
            let answer = try? await client.request(
                url, method: "SUBSCRIBE",
                fields: [
                    "CALLBACK": "<\(address.absoluteString)>", "NT": "upnp:event",
                    "TIMEOUT": "Second-\(Self.subscriptionTime.components.seconds)",
                ])
            if let answer, answer.status == 200, let id = answer.fields["sid"] {
                agreed.append(Subscription(url: url, id: id))
            }
        }
        return agreed
    }
    public func unsubscribe(_ subscriptions: [Subscription]) async {
        for subscription in subscriptions {
            _ = try? await quick.request(
                subscription.url, method: "UNSUBSCRIBE", fields: ["SID": subscription.id])
        }
    }

    // MARK: - Status and volume (WiiM API)

    public func status() async throws -> Status {
        try Self.status(try await Self.ask("getPlayerStatusEx", api, quick))
    }

    /// 0 to 100
    public func setVolume(_ volume: Int) async throws {
        _ = try await Self.ask("setPlayerCmd:vol:\(min(100, max(0, volume)))", api, client)
    }

    /// What is playing, whoever started it.
    public func nowPlaying() async throws -> (title: String?, artist: String?) {
        let answer = try await Self.ask("getMetaInfo", api, quick)
        guard let object = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
            let values = object["metaData"] as? [String: Any]
        else { return (nil, nil) }
        func text(_ key: String) -> String? {
            guard let value = values[key] as? String, !value.isEmpty,
                value.lowercased() != "unknow", value.lowercased() != "unknown"  // Sent as is.
            else { return nil }
            return value
        }
        return (text("title"), text("artist"))
    }

    // MARK: - Private

    private static func ask(_ command: String, _ api: URL, _ client: HTTPClient) async throws -> Data {
        guard
            let url = URL(string: "/httpapi.asp?command=\(command)", relativeTo: api)?.absoluteURL
        else { throw WiiMError.notUnderstood }
        let answer = try await client.request(url)
        guard answer.status == 200 else { throw WiiMError.refused }
        return answer.body
    }

    static func status(_ data: Data) throws -> Status {
        guard let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WiiMError.notUnderstood
        }
        func number(_ key: String) -> Int? {
            (values[key] as? String).flatMap { Int($0) } ?? values[key] as? Int
        }
        guard let volume = number("vol") else { throw WiiMError.notUnderstood }
        let state: Status.State =
            switch values["status"] as? String {
            case "play": .playing
            case "pause": .paused
            case "load", "loading", "buffering": .loading
            default: .stopped
            }
        return Status(
            state: state, mode: number("mode") ?? 0, volume: volume,
            seconds: Double(number("curpos") ?? 0) / 1000,
            title: (values["Title"] as? String).flatMap(Self.unhexed))
    }

    private static let log = Logger(subsystem: "local.musica.app", category: "wiim")

    @discardableResult
    private func tell(_ action: String, _ values: [(String, String)] = []) async throws -> XMLNode {
        try await tell(transport, Self.service, action, [("InstanceID", "0")] + values)
    }

    @discardableResult
    private func tell(
        _ control: URL, _ service: String, _ action: String, _ values: [(String, String)],
        _ client: HTTPClient? = nil
    ) async throws -> XMLNode {
        let arguments = values
            .map { "<\($0)>\(Self.escaped($1))</\($0)>" }.joined()
        let body = """
            <?xml version="1.0" encoding="utf-8"?>
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
            <u:\(action) xmlns:u="\(service)">\(arguments)</u:\(action)></s:Body></s:Envelope>
            """
        let answer = try await (client ?? self.client).request(
            control, method: "POST",
            fields: [
                "Content-Type": "text/xml; charset=\"utf-8\"",
                "SOAPAction": "\"\(service)#\(action)\"",
            ], body: Data(body.utf8))
        guard answer.status == 200 else {
            // The reason is the only help with services that are not documented.
            let fault = try? Self.xml(answer.body)
            func value(_ name: String) -> String {
                (try? fault?.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue) ?? "none"
            }
            let reason = "\(answer.status), code \(value("errorCode")), \(value("errorDescription"))"
            Self.log.notice("\(action, privacy: .public) refused: \(reason, privacy: .public)")
            throw WiiMError.refused
        }
        guard
            let result = try Self.xml(answer.body)
                .nodes(forXPath: "//*[local-name()='\(action)Response']").first
        else { throw WiiMError.notUnderstood }
        return result
    }

    private static func xml(_ data: Data) throws -> XMLDocument {
        do {
            return try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        } catch { throw WiiMError.notUnderstood }
    }

    private static func value(_ name: String, in node: XMLNode) -> String? {
        node.children?.first { $0.localName == name }?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func escaped(_ text: String) -> String {
        // Control characters are not allowed in XML at all, and some tags contain them.
        String(text.unicodeScalars.filter { $0.value >= 32 || $0 == "\t" || $0 == "\n" })
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func context(_ playlist: String, _ tracks: [TrackDescription]) -> String {
        var text = "<?xml version=\"1.0\"?><PlayList><ListName>\(escaped(playlist))</ListName>"
        text += "<ListInfo><Radio>0</Radio><SourceName>Local</SourceName>"
        text += "<TrackNumber>\(tracks.count)</TrackNumber></ListInfo><Tracks>"
        for (index, track) in tracks.enumerated() {
            text += "<Track\(index + 1)><URL>\(escaped(track.url.absoluteString))</URL>"
            text += "<Metadata>\(escaped(didl(track, index + 1)))</Metadata>"
            text += "<Source>Local</Source></Track\(index + 1)>"
        }
        return text + "</Tracks></PlayList>"
    }

    static func didl(_ track: TrackDescription, _ id: Int = 1) -> String {
        let cover = track.cover?.absoluteString ?? ""
        let address = escaped(track.url.absoluteString)
        return """
            <?xml version="1.0" encoding="UTF-8"?>\
            <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" \
            xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" \
            xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">\
            <item id="\(id)" parentID="0" restricted="1"><dc:title>\(escaped(track.title))</dc:title>\
            <upnp:artist>\(escaped(track.artist ?? ""))</upnp:artist>\
            <upnp:album>\(escaped(track.album ?? ""))</upnp:album>\
            <upnp:albumArtURI>\(escaped(cover))</upnp:albumArtURI>\
            <upnp:class>object.item.audioItem.musicTrack</upnp:class>\
            <res protocolInfo="http-get:*:\(AudioType.of(track.url)):*">\(address)</res></item></DIDL-Lite>
            """
    }

    /// The API sends titles as hexadecimal UTF-8, sometimes with XML escapes in them.
    static func unhexed(_ text: String) -> String? {
        var bytes = Data()
        var rest = text[...]
        while !rest.isEmpty {
            guard rest.count >= 2, let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        guard !bytes.isEmpty, let title = String(data: bytes, encoding: .utf8) else { return nil }
        return [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
            ("&amp;", "&"),
        ].reduce(title) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    static func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds.isFinite ? seconds : 0))
        return String(format: "%02d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
    }

    static func seconds(_ clock: String) -> Double? {
        let parts = clock.split(separator: ":").map { Double($0) }
        guard parts.count == 3, let hours = parts[0], let minutes = parts[1], let rest = parts[2]
        else { return nil }
        return hours * 3600 + minutes * 60 + rest
    }
}
