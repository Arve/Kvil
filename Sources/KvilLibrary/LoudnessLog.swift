import Foundation

/// A `.r128x.log` file written by another program (section 9.4). Only ever read.
struct LoudnessLog: Equatable, Sendable {
    static let suffix = ".r128x.log"

    struct Entry: Equatable, Sendable {
        var name: String
        var loudness: Double
        var range: Double
        var truePeak: Double
    }
    var entries: [Entry] = []
    /// Rows without usable numbers, such as those of silent tracks.
    var withoutValues: Set<String> = []

    /// Nil if this is not such a log.
    init?(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        guard lines.first?.hasPrefix("FILE") == true else { return nil }
        for line in lines.dropFirst() {
            // From the right, because names may contain spaces and commas.
            var rest = line[...]
            var numbers: [Substring] = []
            for _ in 0..<3 {
                rest = rest.withoutTrailingSpace
                let number = rest.ending { !$0.isWhitespace }
                numbers.insert(number, at: 0)
                rest = rest.dropLast(number.count)
            }
            let name = String(rest.withoutTrailingSpace)
            guard !name.isEmpty else { continue }
            let values = numbers.compactMap { Double($0) }.filter(\.isFinite)
            if values.count == 3 {
                entries.append(
                    Entry(name: name, loudness: values[0], range: values[1], truePeak: values[2]))
            } else {
                withoutValues.insert(name)
            }
        }
    }
}

extension Substring {
    /// The characters at the end that match.
    fileprivate func ending(while matches: (Character) -> Bool) -> Substring {
        var start = endIndex
        while start != startIndex, matches(self[index(before: start)]) { start = index(before: start) }
        return self[start...]
    }
    fileprivate var withoutTrailingSpace: Substring {
        dropLast(ending { $0.isWhitespace }.count)
    }
}

/// What did not match when a log was imported.
struct LogMismatch: Codable, Equatable, Sendable {
    var rows: [String] = []
    var files: [String] = []
    var isUnreadable = false

    var lines: [String] {
        (isUnreadable ? ["This log could not be understood."] : [])
            + rows.map { "Row without a file: \($0)" } + files.map { "File without a row: \($0)" }
    }
}
