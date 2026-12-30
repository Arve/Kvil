import Foundation

/// One line in the lists that other devices browse (WIIM-001).
public struct ServedEntry: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case folder
        case artist
        case genre
        case album
        /// The number of its album, which is a part of its address.
        case track(Int64, album: Int64, file: URL)
    }
    /// Of the entry itself and of the list it is in. The top is "0".
    public var id: String
    public var parent: String
    public var kind: Kind
    public var title: String
    public var artist: String?
    public var album: String?
    public var genre: String?
    public var number: Int?
    public var duration: Double?
    /// How many entries it holds, if known without looking.
    public var count: Int?
    /// The album whose art belongs to it.
    public var cover: Int64?

    public init(id: String, parent: String, kind: Kind, title: String) {
        (self.id, self.parent, self.kind, self.title) = (id, parent, kind, title)
    }
}

public struct ServedPage: Equatable, Sendable {
    public var entries: [ServedEntry]
    /// Of the whole list.
    public var total: Int
    public init(entries: [ServedEntry], total: Int) { (self.entries, self.total) = (entries, total) }
}

/// What the media server lets allowed devices see. There is nothing here to change it with (SRV-004).
public protocol ServedLibrary: Sendable {
    /// Another number whenever the lists may have changed.
    func version() async -> UInt32
    /// Nil if there is no such entry.
    func entry(_ id: String) async -> ServedEntry?
    /// A part of the list in an entry. Nil if there is no such list.
    func page(of id: String, from start: Int, count: Int) async -> ServedPage?
    /// The original file, if the track is in the album and not hidden.
    func file(track: Int64, album: Int64) async -> URL?
    /// JPEG or PNG.
    func cover(album: Int64) async -> Data?
}

/// What a device can fetch besides the lists. The addresses hold numbers and never a path, so nothing
/// outside the library can be asked for.
enum ServedItem: Equatable {
    case track(Int64, album: Int64)
    case cover(album: Int64)

    /// Nil also for anything but fetching.
    init?(_ request: HTTPRequest) {
        guard ["GET", "HEAD"].contains(request.method), request.path.utf8.count < 100 else { return nil }
        let parts = request.path.split(separator: "/", omittingEmptySubsequences: false)
        // The ending is for players that go by it.
        guard parts.first == "", let last = parts.last?.split(separator: ".").first,
            let id = Int64(last)
        else { return nil }
        switch (parts.count, parts[1]) {
        case (4, "track"):
            guard let album = Int64(parts[2]) else { return nil }
            self = .track(id, album: album)
        case (3, "cover"): self = .cover(album: id)
        default: return nil
        }
    }

    static func path(track: Int64, album: Int64, file: URL) -> String {
        "/track/\(album)/\(track).\(file.pathExtension.lowercased())"
    }
    static func path(cover album: Int64) -> String { "/cover/\(album).jpg" }

    func answer(from library: any ServedLibrary) async -> HTTPResponse {
        switch self {
        case .track(let id, let album):
            guard let file = await library.file(track: id, album: album) else { return HTTPResponse(404) }
            return .lending(file)
        case .cover(let album):
            guard let data = await library.cover(album: album) else { return HTTPResponse(404) }
            return .image(data)
        }
    }
}

extension HTTPResponse {
    /// The original file, for a player.
    static func lending(_ file: URL) -> HTTPResponse {
        HTTPResponse(
            fields: [
                "Content-Type": AudioType.of(file),
                "transferMode.dlna.org": "Streaming",
                "contentFeatures.dlna.org": AudioType.features,
            ], body: .file(file))
    }
    static func image(_ data: Data) -> HTTPResponse {
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        return HTTPResponse(
            fields: ["Content-Type": isPNG ? "image/png" : "image/jpeg"], body: .data(data))
    }
}

/// The lists as players read them.
enum ServedList {
    /// More are sent in parts, which players ask for one after the other.
    static let limit = 200
    /// A damaged tag can be of any length.
    static let textLimit = 500

    static func document(_ entries: [ServedEntry], base: String) -> String {
        """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">\
        \(entries.map { element($0, base) }.joined())</DIDL-Lite>
        """
    }

    private static func element(_ entry: ServedEntry, _ base: String) -> String {
        let place = "id=\"\(text(entry.id))\" parentID=\"\(text(entry.parent))\" restricted=\"1\""
        var inside = "<dc:title>\(text(entry.title))</dc:title>"
        if let artist = entry.artist {
            inside += "<dc:creator>\(text(artist))</dc:creator><upnp:artist>\(text(artist))</upnp:artist>"
        }
        if let album = entry.album { inside += "<upnp:album>\(text(album))</upnp:album>" }
        if let genre = entry.genre { inside += "<upnp:genre>\(text(genre))</upnp:genre>" }
        if let cover = entry.cover {
            inside += "<upnp:albumArtURI>\(base)\(ServedItem.path(cover: cover))</upnp:albumArtURI>"
        }
        let kind: String
        switch entry.kind {
        case .folder: kind = "object.container"
        case .artist: kind = "object.container.person.musicArtist"
        case .genre: kind = "object.container.genre.musicGenre"
        case .album: kind = "object.container.album.musicAlbum"
        case .track(let id, let album, let file):
            if let number = entry.number, number > 0 {
                inside += "<upnp:originalTrackNumber>\(number)</upnp:originalTrackNumber>"
            }
            let length = entry.duration.flatMap(clock).map { " duration=\"\($0)\"" } ?? ""
            return """
                <item \(place)>\(inside)<upnp:class>object.item.audioItem.musicTrack</upnp:class>\
                <res protocolInfo="http-get:*:\(AudioType.of(file)):\(AudioType.features)"\(length)>\
                \(base)\(text(ServedItem.path(track: id, album: album, file: file)))</res></item>
                """
        }
        let count = entry.count.map { " childCount=\"\($0)\"" } ?? ""
        return "<container \(place)\(count)>\(inside)<upnp:class>\(kind)</upnp:class></container>"
    }

    /// Nil for a length that makes no sense.
    static func clock(_ seconds: Double) -> String? {
        guard seconds > 0, seconds < 360_000 else { return nil }
        let whole = Int(seconds)
        return String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
    }

    /// Tags can hold characters that XML has no way to write. A list with one could not be read.
    static func text(_ raw: String) -> String {
        var result = ""
        for scalar in raw.unicodeScalars.prefix(textLimit) {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "\t", "\n", "\r": result += " "
            case "\u{0}"..."\u{1F}", "\u{FFFE}", "\u{FFFF}": break
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
