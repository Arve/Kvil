import Foundation

/// A disc marker in a folder name or album title, as defined in section 5.2.1.
struct DiscMarker: Equatable {
    /// The text before the marker, without trailing separators. Original case.
    let title: String
    let disc: Int

    private static let pattern = try! NSRegularExpression(
        pattern: #"^(.*?)(?<![\p{L}\p{N}])[(\[]?\s*(?:disc|disk|cd)[\s._\-:#]{0,3}(\d{1,3})(?![\p{L}\p{N}])\s*[)\]]?\s*(?:$|[-:(\[].*$)"#,
        options: [.caseInsensitive])
    private static let separators = CharacterSet(charactersIn: " \t-_.,:;([")

    init?(_ text: String) {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = Self.pattern.firstMatch(in: text, range: range),
            let before = Range(match.range(at: 1), in: text),
            let digits = Range(match.range(at: 2), in: text),
            let disc = Int(text[digits])
        else { return nil }
        var title = text[before]
        while let last = title.unicodeScalars.last, Self.separators.contains(last) {
            title.unicodeScalars.removeLast()
        }
        self.title = title.trimmingCharacters(in: .whitespaces)
        self.disc = disc
    }
}

/// A number at the end of a folder name, such as "Rites #2" (section 5.2.1). It can be a disc of a
/// set, but also a volume of a series, so it counts only with other evidence. Never used for titles.
struct FolderNumber: Equatable {
    let title: String
    let number: Int

    private static let pattern = try! NSRegularExpression(
        pattern: #"^(.*?)(?<![\p{L}\p{N}])#(\d{1,3})$"#)

    init?(_ name: String) {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = Self.pattern.firstMatch(in: name, range: range),
            let before = Range(match.range(at: 1), in: name),
            let digits = Range(match.range(at: 2), in: name), let number = Int(name[digits])
        else { return nil }
        title = name[before].trimmingCharacters(in: .whitespaces)
        self.number = number
    }
}

/// Folds case and extra spaces, for comparing names.
func comparisonKey(_ text: String) -> String {
    text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// Like `comparisonKey`, and also ignores a disc marker. A title that is only a marker is kept.
func titleComparisonKey(_ title: String) -> String {
    if let marker = DiscMarker(title), !marker.title.isEmpty { return comparisonKey(marker.title) }
    return comparisonKey(title)
}
