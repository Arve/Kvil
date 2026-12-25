import CryptoKit
import Foundation

@testable import MusicaLibrary

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Fixtures/Audio")

/// A temporary folder with synthetic music and a library database, deleted afterwards.
final class TestFolder: Sendable {
    let url: URL
    var path: String { url.path }
    var databaseURL: URL { url.appending(path: "db/Library.sqlite") }

    init() throws {
        let raw = FileManager.default.temporaryDirectory.appending(path: "musica-\(UUID())")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        url = URL(fileURLWithPath: Volume.canonicalPath(raw.path)!)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func library(monitors: Bool = false, batchSize: Int = 100) throws -> Library {
        try Library(
            databaseURL: databaseURL, monitorsFolders: monitors, batchSize: batchSize,
            monitorLatency: 0.1)
    }

    func file(_ relative: String) -> URL { url.appending(path: relative) }

    func write(_ relative: String, audio seed: Int, tags: [String: String] = [:]) throws {
        try writeData(relative, aiff(seed: seed, tags: tags))
    }

    func writeData(_ relative: String, _ data: Data) throws {
        let target = file(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
    }

    /// Writes numbered tracks of one tagged album.
    func album(
        _ folder: String, seed: Int, count: Int = 3, title: String? = "Rites",
        artist: String? = "Jan"
    ) throws {
        for i in 1...count {
            var tags = ["TRCK": "\(i)", "TIT2": "Track \(i)"]
            tags["TALB"] = title
            tags["TPE1"] = artist
            tags["TPE2"] = artist
            try write("\(folder)/0\(i).aiff", audio: seed + i, tags: tags)
        }
    }

    func move(_ from: String, _ to: String) throws {
        try FileManager.default.createDirectory(
            at: file(to).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file(from), to: file(to))
    }

    /// Names, content hashes and modification dates of everything below a folder.
    func contents(_ relative: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: file(relative).path) {
            let url = file(relative).appending(path: name)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let date = attributes[.modificationDate] as? Date
            let hash = (try? Data(contentsOf: url)).map { "\(SHA256.hash(data: $0))" } ?? "folder"
            result[name] = "\(hash) \(date?.timeIntervalSince1970 ?? 0)"
        }
        return result
    }
}

/// A short AIFF file whose audio depends only on `seed`, with ID3 text tags.
func aiff(seed: Int, tags: [String: String], sampleRate: Int = 44_100) -> Data {
    func be32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    func be16(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(value).bigEndian) { Data($0) } }
    func chunk(_ id: String, _ body: Data) -> Data {
        Data(id.utf8) + be32(body.count) + body + (body.count % 2 == 1 ? Data([0]) : Data())
    }
    let frames = 2000
    // As an 80-bit float
    let zeros = UInt64(sampleRate).leadingZeroBitCount
    let rate =
        be16(16_383 + 63 - zeros) + be32(Int((UInt64(sampleRate) << zeros) >> 32)) + be32(0)
    var samples = Data()
    var state = UInt32(truncatingIfNeeded: seed &* 2_654_435_761) | 1
    for _ in 0..<frames {
        state = state &* 1_664_525 &+ 1_013_904_223
        samples += be16(Int(state >> 16))
    }
    var body = chunk("COMM", be16(1) + be32(frames) + be16(16) + rate)
    body += chunk("SSND", be32(0) + be32(0) + samples)
    if !tags.isEmpty {
        var id3 = Data()
        for (key, value) in tags.sorted(by: { $0.key < $1.key }) {
            let text = Data([3]) + Data(value.utf8)
            id3 += Data(key.utf8) + synchsafe(text.count) + be16(0) + text
        }
        body += chunk("ID3 ", Data("ID3".utf8) + Data([4, 0, 0]) + synchsafe(id3.count) + id3)
    }
    return Data("FORM".utf8) + be32(body.count + 4) + Data("AIFF".utf8) + body
}

private func synchsafe(_ value: Int) -> Data {
    Data([21, 14, 7, 0].map { UInt8(value >> $0 & 0x7F) })
}
