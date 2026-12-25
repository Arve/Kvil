import Foundation
import os

/// Lends original files to a renderer (WIIM-008, WIIM-009). Only what is about to play can be
/// fetched, under addresses that cannot be guessed. Files are never changed or converted.
public final class MediaServer: Sendable {
    public typealias Cover = @Sendable () async -> Data?
    private enum Item: Sendable {
        case track(URL)
        case cover(Cover)
    }
    private let items: OSAllocatedUnfairLock<[String: Item]>
    private let server: HTTPServer

    public init() {
        let items = OSAllocatedUnfairLock<[String: Item]>(initialState: [:])
        self.items = items
        server = HTTPServer { request in
            let parts = request.path.split(separator: "/")
            guard parts.count == 2, request.method != "POST",
                let item = items.withLock({ $0[String(parts[0])] })
            else { return HTTPResponse(404) }
            switch item {
            case .track(let url):
                return HTTPResponse(
                    fields: [
                        "Content-Type": AudioType.of(url),
                        "transferMode.dlna.org": "Streaming",
                        "contentFeatures.dlna.org": AudioType.features,
                    ], body: .file(url))
            case .cover(let cover):
                guard let data = await cover() else { return HTTPResponse(404) }
                let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
                return HTTPResponse(
                    fields: ["Content-Type": isPNG ? "image/png" : "image/jpeg"], body: .data(data))
            }
        }
    }

    public func start() async throws -> UInt16 { try await server.start() }

    public func stop() {
        items.withLock { $0 = [:] }
        server.stop()
    }

    public func forgetAll() { items.withLock { $0 = [:] } }

    /// The path of the track. The name keeps its extension, which some players go by.
    public func lend(_ track: URL) -> String {
        "/\(add(.track(track)))/track.\(track.pathExtension.lowercased())"
    }

    public func lend(cover: @escaping Cover) -> String { "/\(add(.cover(cover)))/cover.jpg" }

    /// The part of a path or address that identifies what was lent.
    public static func token(_ address: String) -> String? {
        let parts = address.split(separator: "/")
        return parts.count >= 2 ? String(parts[parts.count - 2]) : nil
    }

    private func add(_ item: Item) -> String {
        let token = UUID().uuidString.lowercased()
        items.withLock { $0[token] = item }
        return token
    }
}

enum AudioType {
    /// Seeking by bytes works, and the file is not converted.
    static let features = "DLNA.ORG_OP=01;DLNA.ORG_CI=0"

    /// The names that a WiiM lists itself, where it lists the format.
    static func of(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "flac": "audio/flac"
        case "mp3": "audio/mpeg"
        case "m4a": "audio/m4a"
        case "aac": "audio/aac"
        case "wav", "wave": "audio/wav"
        case "aif", "aiff", "aifc": "audio/aiff"
        case "caf": "audio/x-caf"
        default: "application/octet-stream"
        }
    }
}
