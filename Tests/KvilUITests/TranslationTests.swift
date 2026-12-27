import Foundation
import Testing

@testable import KvilUI

@Suite("Translation")
struct TranslationTests {
    private static let resources = URL(filePath: #filePath)
        .deletingLastPathComponent().appending(path: "../../Resources").standardizedFileURL

    /// The translations as macOS reads them from the application.
    private func bundle(_ language: String) throws -> Bundle {
        try #require(Bundle(url: Self.resources.appending(path: "\(language).lproj")))
    }

    @Test(
        "UI-040: messages kept in English are translated when shown",
        arguments: [
            ("nb", "Platenumre og spornumre kolliderer.", "Lyden er skadet. Bare 12.5 av 200.0 sekunder kan leses."),
            ("nn", "Platenummer og spornummer kolliderer.", "Lyden er skadd. Berre 12.5 av 200.0 sekund kan lesast."),
        ])
    func storedText(language: String, clash: String, damaged: String) throws {
        let bundle = try bundle(language)
        #expect(StoredText.translated("Disc and track numbers clash.", in: bundle) == clash)
        #expect(
            StoredText.translated(
                "The audio is damaged. Only 12.5 of 200.0 seconds can be read.", in: bundle) == damaged)
    }

    @Test("UI-040: lines from logs, and values that look like formats, stay as they are")
    func unknownText() throws {
        let bundle = try bundle("nb")
        #expect(StoredText.translated("01 Song.flac 100%@ %d", in: bundle) == "01 Song.flac 100%@ %d")
        #expect(
            StoredText.translated("This log could not be understood.\n%@ a", in: bundle)
                == "Denne loggen kunne ikke tolkes.\n%@ a")
        #expect(StoredText.translated("The folder 100%@ cannot be opened.", in: bundle) == "Mappen 100%@ kan ikke åpnes.")
        #expect(StoredText.translated("", in: bundle).isEmpty)
    }

    @Test("UI-040: one and many have their own forms", arguments: ["nb", "nn"])
    func plurals(language: String) throws {
        let format = try bundle(language).localizedString(forKey: "%lld folders", value: nil, table: nil)
        #expect(String.localizedStringWithFormat(format, 1) == "1 mappe")
        #expect(String.localizedStringWithFormat(format, 2) == "2 mapper")
    }

    @Test("UI-041: a language can be chosen, and macOS followed again")
    func choice() throws {
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let language = AppLanguage(defaults: defaults, domain: suite, available: ["en", "nb", "nn"])
        #expect(language.chosen == nil)  // Not the system's own list
        language.choose("nn")
        #expect(language.chosen == "nn")
        defaults.set(["nb-NO"], forKey: "AppleLanguages")  // As System Settings writes it
        #expect(language.chosen == "nb")
        language.choose(nil)
        #expect(language.chosen == nil)
        #expect(["en", "nb", "nn"].map(AppLanguage.name) == ["English", "Norsk bokmål", "Norsk nynorsk"])
    }
}
