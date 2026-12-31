import Foundation

/// The language of the interface (UI-040, UI-041). macOS picks the translation when the
/// application opens, from the list `AppleLanguages`. The per-application setting in System Settings
/// uses the same list, so both always agree.
struct AppLanguage {
    private static let key = "AppleLanguages"
    let defaults: UserDefaults
    /// The name of the settings that belong to the application alone. The system's own list must not
    /// be mistaken for a choice.
    let domain: String
    /// Codes such as "nb".
    let available: [String]

    static var main: AppLanguage? {
        guard let domain = Bundle.main.bundleIdentifier else { return nil }
        return AppLanguage(
            defaults: .standard, domain: domain,
            available: Bundle.main.localizations.filter { $0 != "Base" })
    }

    /// Nil follows macOS.
    var chosen: String? {
        let list = defaults.persistentDomain(forName: domain)?[Self.key] as? [String]
        guard let first = list?.first else { return nil }
        // System Settings writes a region too, such as "nb-NO".
        return Bundle.preferredLocalizations(from: available, forPreferences: [first]).first
    }

    func choose(_ language: String?) {
        if let language {
            defaults.set([language], forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }

    /// Each language in its own words, so that it can be found by those who read it.
    static func name(_ language: String) -> String {
        let locale = Locale(identifier: language)
        let name = locale.localizedString(forIdentifier: language) ?? language
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}

/// Messages from the library are kept in English, some of them in the database, and translated when
/// they are shown. That way they follow the language when it changes.
enum StoredText {
    static let messages = [
        // Suggested albums
        "The tracks have different artists and no album artist.",
        "Some tracks of this album have no album artist.",
        "Tracks without an album tag are in the same folder as this album.",
        "The disc numbers complement each other, but the folders are apart.",
        "Several folders have the same disc number.",
        "Disc and track numbers clash.",
        "The folder names are numbered like discs, but nothing else confirms it.",
        "The track numbers go on from folder to folder, with a gap.",
        "The folder names differ only by disc number, but some tags are missing.",
        // Searching
        "Kvil does not understand a value in this search.",
        "There is no saved search with this name.",
        "A saved search cannot include itself.",
        "There is already a saved search with this name.",
        // Reading and measuring files
        "The file cannot be opened as audio.",
        "The file cannot be opened as audio (%@).",
        "The file contains no readable audio.",
        "Its sample rate, %@ kHz, is not supported. The highest is 384 kHz.",
        "The audio data cannot be read.",
        "The audio data cannot be read (%@).",
        "The audio cannot be decoded.",
        "The audio is damaged.",
        "The audio is damaged. Only %@ of %@ seconds can be read.",
        "This sample rate or number of channels cannot be measured.",
        "The loudness cannot be measured.",
        "Silent or very short, so it has no loudness.",
        // Files beside the music
        "This log could not be understood.",
        "This file could not be understood, so it is left as it is.",
        "This file was made by a newer version, so it is left as it is.",
        "This file could not be written. %@",
        // The library as a whole
        "The folder %@ cannot be opened.",
        "The library was created by a newer version of Kvil.",
        "Cannot open the library database: %@",
        "Library database error: %@",
        "This is not a valid regular expression.",
        "“%@” cannot be used here.",
    ]

    /// Text that is not known, such as a line from a log, is returned as it is.
    static func translated(_ text: String, in bundle: Bundle = .main) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line(String($0), bundle) }.joined(separator: "\n")
    }

    private static func line(_ text: String, _ bundle: Bundle) -> String {
        for message in messages {
            guard let values = values(in: text, of: message) else { continue }
            let format = bundle.localizedString(forKey: message, value: nil, table: nil)
            return values.isEmpty ? format : String(format: format, arguments: values)
        }
        return text
    }

    /// What stands in the places marked "%@", or nil if the text is another message.
    private static func values(in text: String, of message: String) -> [String]? {
        let parts = message.components(separatedBy: "%@")
        guard parts.count > 1 else { return text == message ? [] : nil }
        guard text.hasPrefix(parts[0]) else { return nil }
        var rest = text.dropFirst(parts[0].count)
        var values: [String] = []
        for (index, part) in parts.enumerated().dropFirst() {
            if index == parts.count - 1 {
                guard rest.hasSuffix(part) else { return nil }
                values.append(String(rest.dropLast(part.count)))
            } else {
                guard let found = rest.range(of: part) else { return nil }
                values.append(String(rest[..<found.lowerBound]))
                rest = rest[found.upperBound...]
            }
        }
        return values
    }
}
