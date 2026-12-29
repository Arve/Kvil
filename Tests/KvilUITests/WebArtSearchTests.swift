import AppKit
import SwiftUI
import Testing

@testable import KvilLibrary
@testable import KvilUI

/// The browser is never opened here.
@MainActor
@Suite("Searching the web for album art")
struct WebArtSearchTests {
    private func album(_ title: String?, _ artist: String?, isCompilation: Bool = false) -> LibraryAlbum {
        LibraryAlbum(
            id: 1, title: title, artist: artist, isCompilation: isCompilation, isInferred: false, isSingle: false,
            hasNumberClash: false, trackCount: 1, genres: [], date: nil, isFavorite: false)
    }

    @Test("META-031: the address of each site, with every sign in the names as it is")
    func addresses() throws {
        let album = album("One & Two + 3?", "Åse")
        #expect(ArtSite.musicBrainz.address(for: album)?.absoluteString
            == "https://musicbrainz.org/search?query=%C3%85se%20One%20%26%20Two%20%2B%203?&type=release&method=indexed")
        #expect(ArtSite.discogs.address(for: album)?.absoluteString
            == "https://www.discogs.com/search/?q=%C3%85se%20One%20%26%20Two%20%2B%203?&type=release")
    }

    @Test("META-031: notes at the end of a title are left out, but never the whole title", arguments: [
        ("Rites (SACD)", "Eva Rites"), ("Rites [Mono] (24/96) ", "Eva Rites"), ("(Early) Rites", "Eva (Early) Rites"),
        ("(Rites)", "Eva (Rites)"), ("Rites (Live) at Home", "Eva Rites (Live) at Home"), ("Rites", "Eva Rites"),
    ])
    func notes(title: String, text: String) {
        #expect(ArtSite.text(album(title, "Eva")) == text)
    }

    @Test("META-031: a collection is searched for by its title, and nothing without names")
    func missingNames() {
        #expect(ArtSite.text(album("Hits", "Various Artists", isCompilation: true)) == "Hits")
        #expect(ArtSite.text(album("Hits", nil, isCompilation: true)) == "Hits")
        #expect(ArtSite.text(album("Hits", nil)) == nil)
        #expect(ArtSite.text(album(nil, "Eva")) == nil)
        #expect(ArtSite.discogs.address(for: album(nil, "Eva")) == nil)
    }

    @Test("META-031, SEC-003: asks once for each site, remembers only a yes, and also after a restart")
    func trust() async throws {
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var (opened, asked, answer) = ([String?](), [ArtSite](), false)
        func launch() -> WebArtSearch {
            let search = WebArtSearch(defaults: defaults) { opened.append($0.host()) }
            search.ask = {
                asked.append($0)
                return answer
            }
            return search
        }
        let album = album("Rites", "Eva"), first = launch()
        await first.search(.discogs, for: album)
        #expect(opened.isEmpty && asked == [.discogs])
        answer = true
        await first.search(.discogs, for: album)
        await first.search(.discogs, for: album)
        #expect(opened == ["www.discogs.com", "www.discogs.com"] && asked == [.discogs, .discogs])
        let second = launch()
        await second.search(.discogs, for: album)
        #expect(asked.count == 2)
        await second.search(.musicBrainz, for: album)
        #expect(asked.last == .musicBrainz && opened.last == "musicbrainz.org" && opened.count == 4)
        await second.search(.musicBrainz, for: self.album(nil, nil))
        #expect(opened.count == 4)
    }

    @Test("SEC-003: the question names the site, and quitting counts as no")
    func question() async {
        let alert = WebArtSearch.question(.discogs)
        #expect(alert.messageText.contains("www.discogs.com") && alert.informativeText.contains("Discogs"))
        #expect(alert.buttons.map(\.title) == ["Open", "Cancel"] && alert.buttons[1].keyEquivalent == "\u{1b}")
        #expect(!alert.window.preventsApplicationTerminationWhenModal)
        // Without a window there is nobody to ask.
        var isOpened = false
        await WebArtSearch(defaults: nil) { _ in isOpened = true }.search(.discogs, for: album("Rites", "Eva"))
        #expect(!isOpened)
    }

    @Test("META-031: the menu has both sites")
    func menu() {
        let search = WebArtSearch(defaults: nil) { _ in }
        func items(_ album: LibraryAlbum) -> NSMenuItem? {
            let menu = NSHostingMenu(rootView: WebArtMenu(album: album, search: search))
            menu.update()
            return menu.items.first
        }
        let item = items(album("Rites", "Eva"))
        #expect(item?.title == "Search the Web for Album Art" && item?.submenu != nil)
        item?.submenu?.update()
        #expect(item?.submenu?.items.map(\.title) == ["MusicBrainz", "Discogs"])
    }
}
