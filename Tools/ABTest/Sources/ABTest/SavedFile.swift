import Foundation

/// Results as JSON.
enum SavedFile {
    static func read<Value: Decodable>(_ type: Value.Type, _ file: URL) -> Value? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: file)).flatMap { try? decoder.decode(type, from: $0) }
    }

    /// An earlier result is never written over.
    static func keepOld(_ file: URL) {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let name = file.deletingPathExtension().lastPathComponent
        let folder = file.deletingLastPathComponent()
        var number = 1
        var old: URL
        repeat {
            old = folder.appending(path: "\(name)-old-\(number).\(file.pathExtension)")
            number += 1
        } while FileManager.default.fileExists(atPath: old.path)
        try? FileManager.default.moveItem(at: file, to: old)
    }

    /// Returns why it could not be saved, or nil.
    static func write(_ value: some Encodable, to file: URL) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(value).write(to: file, options: .atomic)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
