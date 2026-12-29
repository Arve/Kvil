import Foundation

/// The log that a program for copying CDs leaves beside the music. Only read, and only for the disc
/// ID, which says exactly which CD it was (META-029).
enum RipLog {
    private static let largest = 2_000_000

    /// The disc IDs in all logs of a folder, in the order of the file names.
    static func discIDs(in folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        var found: [String] = []
        for name in names.sorted()
        where name.lowercased().hasSuffix(".log") && !name.hasPrefix(".")
            && !name.lowercased().hasSuffix(".r128x.log")
        {
            let file = URL(fileURLWithPath: folder + "/" + name)
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largest,
                let data = try? Data(contentsOf: file)
            else { continue }
            for id in discIDs(data) where !found.contains(id) { found.append(id) }
        }
        return found
    }

    static func discIDs(_ data: Data) -> [String] {
        let isWide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        // What is looked for is plain ASCII, so other letters do not matter.
        guard let text = String(data: data, encoding: isWide ? .utf16 : .isoLatin1) else { return [] }
        return text.matches(of: /(?i)MusicBrainz(?: Disc)? ID\s*:\s*([A-Za-z0-9._]{27}-)/).map { String($0.1) }
    }

    /// 28 characters, as MusicBrainz makes them.
    static func isDiscID(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9._]{27}-/) != nil }
}
