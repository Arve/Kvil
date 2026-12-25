import Foundation

/// What Musica tells a device about a track.
public struct TrackDescription: Sendable {
    public var title: String
    public var artist: String?
    public var album: String?
    public var seconds: Double?
    public var url: URL
    public var cover: URL?

    public init(
        title: String, artist: String?, album: String?, seconds: Double?, url: URL, cover: URL?
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.seconds = seconds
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

/// One WiiM on the network. UPnP plays the music. WiiM's own API gives status and volume (D-054).
public struct WiiMDevice: Sendable {
    public struct Status: Equatable, Sendable {
        public enum State: Equatable, Sendable { case playing, paused, loading, stopped }
        public var state: State
        /// Which kind of source plays, as a number of the WiiM API.
        public var mode: Int
        /// 0 to 100
        public var volume: Int
        public var seconds: Double
    }
    public struct Place: Equatable, Sendable {
        public var address: String
        public var seconds: Double
    }

    /// This Mac's address as the device sees it.
    public let localHost: String
    private let transport: URL
    private let api: URL
    private let client: HTTPClient

    private static let service = "urn:schemas-upnp-org:service:AVTransport:1"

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
        (transport, localHost) = try await Self.first(descriptions) { [client] url in
            let answer = try await client.request(url)
            guard answer.status == 200, let localHost = answer.localHost else {
                throw WiiMError.notUnderstood
            }
            let path = try Self.xml(answer.body)
                .nodes(forXPath: "//*[local-name()='service']")
                .first { Self.value("serviceType", in: $0) == Self.service }
                .flatMap { Self.value("controlURL", in: $0) }
            // A description must not send Musica to another machine.
            guard let path, let control = URL(string: path, relativeTo: url)?.absoluteURL,
                control.host() == url.host()
            else { throw WiiMError.notUnderstood }
            return (control, localHost)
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

    public func load(_ track: TrackDescription) async throws {
        try await tell(
            "SetAVTransportURI",
            [("CurrentURI", track.url.absoluteString), ("CurrentURIMetaData", Self.didl(track))])
    }
    /// Follows without a gap when the current track ends (AUD-003).
    public func loadNext(_ track: TrackDescription) async throws {
        try await tell(
            "SetNextAVTransportURI",
            [("NextURI", track.url.absoluteString), ("NextURIMetaData", Self.didl(track))])
    }
    public func play() async throws { try await tell("Play", [("Speed", "1")]) }
    public func pause() async throws { try await tell("Pause") }
    public func stop() async throws { try await tell("Stop") }
    /// In whole seconds, the finest step there is.
    public func seek(to seconds: Double) async throws {
        try await tell("Seek", [("Unit", "REL_TIME"), ("Target", Self.clock(seconds))])
    }

    public func place() async throws -> Place {
        let answer = try await tell("GetPositionInfo")
        return Place(
            address: Self.value("TrackURI", in: answer) ?? "",
            seconds: Self.seconds(Self.value("RelTime", in: answer) ?? "") ?? 0)
    }

    // MARK: - Status and volume (WiiM API)

    public func status() async throws -> Status {
        try Self.status(try await Self.ask("getPlayerStatusEx", api, client))
    }

    /// 0 to 100
    public func setVolume(_ volume: Int) async throws {
        _ = try await Self.ask("setPlayerCmd:vol:\(min(100, max(0, volume)))", api, client)
    }

    /// What is playing, whoever started it.
    public func nowPlaying() async throws -> (title: String?, artist: String?) {
        let answer = try await Self.ask("getMetaInfo", api, client)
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
            seconds: Double(number("curpos") ?? 0) / 1000)
    }

    @discardableResult
    private func tell(_ action: String, _ values: [(String, String)] = []) async throws -> XMLNode {
        let arguments = ([("InstanceID", "0")] + values)
            .map { "<\($0)>\(Self.escaped($1))</\($0)>" }.joined()
        let body = """
            <?xml version="1.0" encoding="utf-8"?>
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
            <u:\(action) xmlns:u="\(Self.service)">\(arguments)</u:\(action)></s:Body></s:Envelope>
            """
        let answer = try await client.request(
            transport, method: "POST",
            fields: [
                "Content-Type": "text/xml; charset=\"utf-8\"",
                "SOAPAction": "\"\(Self.service)#\(action)\"",
            ], body: Data(body.utf8))
        guard answer.status == 200 else { throw WiiMError.refused }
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

    static func didl(_ track: TrackDescription) -> String {
        var text = """
            <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" \
            xmlns:dc="http://purl.org/dc/elements/1.1/" \
            xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">\
            <item id="0" parentID="-1" restricted="1"><dc:title>\(escaped(track.title))</dc:title>
            """
        if let artist = track.artist {
            text += "<dc:creator>\(escaped(artist))</dc:creator>"
            text += "<upnp:artist>\(escaped(artist))</upnp:artist>"
        }
        if let album = track.album { text += "<upnp:album>\(escaped(album))</upnp:album>" }
        if let cover = track.cover {
            text += "<upnp:albumArtURI>\(escaped(cover.absoluteString))</upnp:albumArtURI>"
        }
        text += "<upnp:class>object.item.audioItem.musicTrack</upnp:class>"
        let duration = track.seconds.map { " duration=\"\(clock($0)).000\"" } ?? ""
        text += "<res protocolInfo=\"http-get:*:\(AudioType.of(track.url)):\(AudioType.features)\""
        text += "\(duration)>\(escaped(track.url.absoluteString))</res></item></DIDL-Lite>"
        return text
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
