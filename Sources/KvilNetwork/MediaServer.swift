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
    /// How many times each track is being fetched right now.
    private let fetches: OSAllocatedUnfairLock<[String: Int]>
    private static let log = Logger(subsystem: "io.github.arve.kvil", category: "wiim")
    private let server: HTTPServer
    private let listener: OSAllocatedUnfairLock<(path: String, onEvent: @Sendable () -> Void)?>

    public init() {
        let items = OSAllocatedUnfairLock<[String: Item]>(initialState: [:])
        self.items = items
        let fetches = OSAllocatedUnfairLock<[String: Int]>(initialState: [:])
        self.fetches = fetches
        let listener = OSAllocatedUnfairLock<(path: String, onEvent: @Sendable () -> Void)?>(
            uncheckedState: nil)
        self.listener = listener
        server = HTTPServer { request in
            if request.method == "NOTIFY" {
                guard let current = listener.withLockUnchecked({ $0 }), current.path == request.path
                else { return HTTPResponse(412) }
                current.onEvent()
                return HTTPResponse()
            }
            guard ["GET", "HEAD"].contains(request.method) else { return HTTPResponse(405) }
            let parts = request.path.split(separator: "/")
            guard parts.count == 2,
                let item = items.withLock({ $0[String(parts[0])] })
            else {
                let name = parts.last.map(String.init) ?? ""
                Self.log.notice("fetch of something not lent: \(name.suffix(12), privacy: .public)")
                return HTTPResponse(404)
            }
            switch item {
            case .track(let url):
                let token = String(parts[0])
                let name = "\(token.prefix(4)).\(url.pathExtension)"
                let range = request.fields["range"] ?? "whole"
                Self.log.notice("fetch \(name, privacy: .public) \(request.method, privacy: .public) \(range, privacy: .public)")
                fetches.withLock { $0[token, default: 0] += 1 }
                var response = HTTPResponse(
                    fields: [
                        "Content-Type": AudioType.of(url),
                        "transferMode.dlna.org": "Streaming",
                        "contentFeatures.dlna.org": AudioType.features,
                    ], body: .file(url))
                response.onEnd = { sent in
                    fetches.withLock { $0[token] = $0[token].flatMap { $0 > 1 ? $0 - 1 : nil } }
                    Self.log.notice("fetch \(name, privacy: .public) ended after \(sent) bytes")
                }
                return response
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
        listener.withLockUnchecked { $0 = nil }
        server.stop()
    }

    public func forgetAll() { items.withLock { $0 = [:] } }

    /// Returns the path to which the device can report changes. What they say is not used, only that
    /// something changed.
    public func listen(_ onEvent: @escaping @Sendable () -> Void) -> String {
        let path = "/events/\(UUID().uuidString.lowercased())"
        listener.withLockUnchecked { $0 = (path, onEvent) }
        return path
    }

    /// The device is still reading the track.
    public func isFetching(_ token: String) -> Bool { fetches.withLock { $0[token] != nil } }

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
