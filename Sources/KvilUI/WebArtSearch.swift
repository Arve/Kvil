import AppKit
import KvilLibrary
import SwiftUI

/// Sites where the user can look for album art themselves (META-031).
enum ArtSite: String, CaseIterable, Sendable {
    case musicBrainz = "MusicBrainz"
    case discogs = "Discogs"

    var host: String {
        switch self {
        case .musicBrainz: "musicbrainz.org"
        case .discogs: "www.discogs.com"
        }
    }

    /// Nil when there is too little to search for.
    func address(for album: LibraryAlbum) -> URL? {
        guard let text = Self.text(album) else { return nil }
        var parts = URLComponents()
        (parts.scheme, parts.host) = ("https", host)
        switch self {
        case .musicBrainz:
            parts.path = "/search"
            parts.queryItems = [
                URLQueryItem(name: "query", value: text), URLQueryItem(name: "type", value: "release"),
                URLQueryItem(name: "method", value: "indexed"),
            ]
        case .discogs:
            parts.path = "/search/"
            parts.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "type", value: "release")]
        }
        // A plus sign would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// The artist and title. Notes at the end of the title, such as "(Remaster)", are left out: they are
    /// often the user's own, and the user sees what is found. Collections have no artist to search for.
    static func text(_ album: LibraryAlbum) -> String? {
        guard let title = album.title, album.artist != nil || album.isCompilation else { return nil }
        var short = title.trimmingCharacters(in: .whitespaces)
        while let note = short.range(of: #"\s*(\([^()]*\)|\[[^\[\]]*\])$"#, options: .regularExpression),
            note.lowerBound > short.startIndex
        {
            short.removeSubrange(note)
        }
        return [album.isCompilation ? nil : album.artist, short].compactMap(\.self).joined(separator: " ")
    }
}

/// Opens the browser with a search. Kvil does not contact the site. Asks the first time for each site
/// (SEC-003).
@MainActor
final class WebArtSearch {
    weak var window: NSWindow?
    /// Replaced in tests.
    lazy var ask: @MainActor (ArtSite) async -> Bool = { [weak self] site in
        guard let window = self?.window else { return false }
        return await Self.question(site).beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    private let open: @MainActor (URL) -> Void
    private let defaults: UserDefaults?
    private var trusted: Set<String>
    private var isAsking = false
    private static let key = "trustedArtSites"

    init(defaults: UserDefaults?, open: @escaping @MainActor (URL) -> Void) {
        self.defaults = defaults
        self.open = open
        trusted = Set(defaults?.stringArray(forKey: Self.key) ?? [])
    }

    func search(_ site: ArtSite, for album: LibraryAlbum) async {
        guard let address = site.address(for: album), !isAsking else { return }
        if !trusted.contains(site.host) {
            isAsking = true
            let isTrusted = await ask(site)
            isAsking = false
            guard isTrusted else { return }
            trusted.insert(site.host)
            defaults?.set(trusted.sorted(), forKey: Self.key)
        }
        open(address)
    }

    static func question(_ site: ArtSite) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Open \(site.host) in your browser?")
        alert.informativeText = String(
            localized: "The address holds the artist and title of the album, so \(site.rawValue) sees what you search for. Kvil asks only the first time for each site.")
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        // Quitting counts as no. Otherwise macOS refuses to quit, without saying why.
        alert.window.preventsApplicationTerminationWhenModal = false
        return alert
    }
}

struct WebArtMenu: View {
    let album: LibraryAlbum
    let search: WebArtSearch

    var body: some View {
        Menu("Search the Web for Album Art") {
            ForEach(ArtSite.allCases, id: \.self) { site in
                Button(site.rawValue) { Task { await search.search(site, for: album) } }
            }
        }
        .disabled(ArtSite.text(album) == nil)
    }
}
