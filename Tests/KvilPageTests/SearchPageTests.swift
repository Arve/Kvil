import AppKit
import KvilLibrary
import SwiftUI
import Testing

@testable import KvilUI

@MainActor
@Suite("Pages for searching", .onePageAtATime)
struct SearchPageTests {
    @Test("SRCH-015, SRCH-002: results by kind, and choosing one opens it and is remembered")
    func results() async throws {
        let shop = try await Shop()
        let browser = shop.session.browser
        let screen = shop.open(.search)
        shop.session.search("one")
        for text in ["Top Result", "Tracks", "One 1", "One 2", "One 3"] { await screen.waitFor(text) }
        shop.session.search("eva")
        for text in ["Artists", "Eva, artist", "Gamma, Eva"] { await screen.waitFor(text) }
        try await screen.press("Gamma, Eva")
        #expect(browser.path.last == .album(try shop.album("Gamma").id))
        #expect(shop.session.searchHistory.searches.first == "eva")
    }

    @Test("SRCH-015: more than three tracks wait behind Show all, until the search changes")
    func showAll() async throws {
        let shop = try await Shop { rig in
            for number in 1...5 { try rig.level("Delta/\(number).aiff", 0.1, tags("Delta", number, title: "Moon \(number)")) }
        }
        let screen = shop.open(.search)
        shop.session.search("moon")
        await screen.waitFor("Moon")
        #expect(await soon { screen.buttons("Show all").count == 1 })
        func shown() -> Int { (1...5).count { screen.contains("Moon \($0)") } }
        #expect(shown() < 5)
        try await screen.press("Show all")
        #expect(await soon { shown() == 5 })
        #expect(screen.buttons("Show all").isEmpty)
    }

    @Test("SRCH-015: nothing found, and a search that cannot be understood, are both explained")
    func nothing() async throws {
        let shop = try await Shop()
        let screen = shop.open(.search)
        shop.session.search("zzzz")
        await screen.waitFor("zzzz")
        #expect(await soon { !screen.elements.contains { $0.role == "AXProgressIndicator" } })
        shop.session.search("year:abc")
        #expect(await soon { screen.contains("year") })
    }

    @Test("SRCH-007: earlier searches are tiles that search again, and can be cleared")
    func history() async throws {
        let shop = try await Shop()
        let session = shop.session
        let screen = shop.open(.search)
        session.search("alpha")
        session.search("gamma")
        session.browser.showSectionPage()
        await screen.waitFor("Recent Searches")
        #expect(await soon { screen.buttons("alpha").count == 1 && screen.buttons("gamma").count == 1 })
        try await screen.press("alpha")
        #expect(session.browser.searchText == "alpha")
        #expect(await soon { !screen.buttons("Alpha, Jan").isEmpty })
        try await screen.press("Clear")
        #expect(session.browser.searchText.isEmpty)
        await screen.waitFor("Recent Searches")
        try await screen.press("Clear")
        #expect(session.searchHistory.searches.isEmpty)
        await screen.waitUntilGone("Recent Searches")
    }

    @Test("SRCH-014, SRCH-021: a search is saved with a name, found in the sidebar, changed and deleted")
    func saving() async throws {
        let shop = try await Shop()
        let session = shop.session
        let screen = shop.open(.search)
        session.search("genre:jazz")
        await screen.waitFor("Alpha")
        // The window for it is tested by itself, because a sheet would be put on the screen.
        let editor = Screen(SearchEditorView(editor: .suggestion(for: "genre:jazz"), session: session), width: 440, height: 400)
        await editor.waitFor("Save Search")
        #expect(editor.shows("The order stays the same all day, and slowly changes from day to day."))
        try await editor.press("Vary the order")
        try await editor.press("Save")
        #expect(await soon { session.model.savedSearches.count == 1 })
        let saved = try #require(session.model.savedSearches.first)
        await screen.waitFor(saved.name)

        let again = Screen(SearchEditorView(editor: SearchEditor(saved), session: session), width: 440, height: 400)
        await again.waitFor("Edit Search")
        try await again.press("Cancel")

        let menu = MenuReader { SavedSearchCommands(search: saved, session: session) }
        #expect(menu.titles() == ["Edit…", "Delete…"])
        #expect(SavedSearchDialogs.warning(saved, among: [saved]) == "Your music is not affected. This cannot be undone.")
        session.model.deleteSavedSearch(saved)
        #expect(await soon { session.model.savedSearches.isEmpty })
    }

    @Test("SRCH-014: a search that cannot be saved says why")
    func problem() async throws {
        let shop = try await Shop()
        var wrong = SearchEditor(text: "saved:missing")
        wrong.name = "Wrong"
        let screen = Screen(SearchEditorView(editor: wrong, session: shop.session), width: 440, height: 400)
        let before = screen.texts.count
        try await screen.press("Save")
        #expect(await soon { screen.texts.count > before || !shop.session.model.savedSearches.isEmpty })
        #expect(shop.session.model.savedSearches.isEmpty)
    }

    @Test("SRCH-019: one kind of result as pictures and as a list, with its values", arguments: [false, true])
    func kinds(isList: Bool) async throws {
        let shop = try await Shop()
        let session = shop.session
        session.listsSearchResults = isList
        let screen = shop.open(.search)
        for (text, title, found) in [
            ("kind:album sort:length", "Albums", "Gamma"), ("kind:artist", "Artists", "Eva"),
            ("kind:track one", "Tracks", "One 2"), ("kind:genre", "Genres", "Jazz"),
        ] {
            session.search(text)
            await screen.waitFor(title)
            await screen.waitFor(found)
        }
    }

    @Test("SRCH-019: every genre is drawn, also when two differ only in punctuation", arguments: [false, true])
    func similarGenres(isList: Bool) async throws {
        let shop = try await Shop()
        shop.session.listsSearchResults = isList
        var results = SearchResults()
        let names = ["Hip Hop/Rap", "Hip-Hop/Rap", "Rock/Pop", "Rock / Pop"]
        results.genres = names.map { .genre($0) }
        let screen = Screen(KindResults(kind: .genre, results: results, session: shop.session), width: 900, height: 700)
        for name in names { await screen.waitFor(name) }
    }

    @Test("SRCH-022: the results on the page are copied, as many as the user has chosen")
    func copying() async throws {
        let shop = try await Shop()
        let name = "kvil-test-copy-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        var copied: [String] = []
        func open() -> AppSession {
            AppSession(
                model: shop.rig.model, player: shop.rig.player, media: SilentMedia(), sleep: SleepGuard(),
                defaults: defaults, copy: { copied.append($0) })
        }
        let session = open()
        #expect(session.copiedResults == ResultsTable.usualCount && !session.canCopyResults)
        session.copyResults()
        #expect(copied.isEmpty)
        session.browser.section = .search
        let screen = Screen(RootView(session: session))
        session.copiedResults = 2
        for (search, count) in [("kind:album sort:length", 3), ("kind:track sort:title", 3), ("one", 3)] {
            session.search(search)
            #expect(await soon { session.canCopyResults })
            await screen.waitFor("Copy top")
            let before = copied.count
            try await screen.press("Copy")
            #expect(await soon { copied.count == before + 1 })
            // A heading and two results.
            #expect(copied.last?.split(separator: "\n").count == count, "\(search)")
        }
        #expect(copied[0].hasPrefix("Album\tArtist\tlength\n"))
        #expect(copied[1].hasPrefix("Title\tArtist\tAlbum\tLength\nOne 1\t"))
        // Nothing that is not on the page is copied.
        session.search("zzzz")
        #expect(await soon { session.shownResults?.text == "zzzz" })
        #expect(!session.canCopyResults)
        session.search("one")
        #expect(await soon { session.canCopyResults })
        // Not the results of the search before, while the user types.
        session.browser.searchText = "two"
        #expect(!session.canCopyResults)
        session.search("one")
        #expect(await soon { session.canCopyResults })
        session.browser.open(.album(try shop.album("Alpha").id))
        #expect(!session.canCopyResults)
        session.browser.path = []
        session.browser.section = .home
        session.copyResults()
        #expect(copied.count == 3 && !session.canCopyResults)
        // The number is remembered, and never makes no sense.
        #expect(open().copiedResults == 2)
        session.copiedResults = 0
        #expect(session.copiedResults == 1)
        session.copiedResults = 99_999
        #expect(open().copiedResults == 1_000)
        defaults.set(-5, forKey: "copiedResults")
        #expect(open().copiedResults == ResultsTable.usualCount)
    }

    @Test("SRCH-022: all results can be copied, also those that are not shown")
    func copyingAll() async throws {
        let shop = try await Shop { rig in
            for number in 1...55 { try rig.level("Delta/\(number).aiff", 0.05, tags("Delta", number, title: "Moon \(number)")) }
        }
        var copied: [String] = []
        let session = AppSession(
            model: shop.rig.model, player: shop.rig.player, media: SilentMedia(), sleep: SleepGuard(),
            copy: { copied.append($0) })
        session.copiedResults = 2
        await session.copyAllResults()
        #expect(copied.isEmpty)
        session.browser.section = .search
        let screen = Screen(RootView(session: session))
        session.search("moon sort:title")
        #expect(await soon { session.canCopyResults })
        #expect(session.shownResults?.results.tracks.count == 50)
        await screen.waitFor("Copy top")
        try await screen.press("Copy All")
        #expect(await soon { copied.count == 1 })
        let lines = try #require(copied.first).components(separatedBy: "\n")
        #expect(lines.filter { $0.hasPrefix("Moon ") }.count == 55)
        #expect(lines.prefix(3).map { $0.components(separatedBy: "\t")[0] } == ["Title", "Moon 1", "Moon 2"])
        // The number is for the other button, and is not changed.
        #expect(session.copiedResults == 2 && !session.isCopyingAll)
        session.search("kind:artist")
        #expect(await soon { session.shownResults?.text == "kind:artist" })
        await session.copyAllResults()
        #expect(copied.last == "Artist\tAlbums\nEva\t1\nJan\t3\n")
    }

    @Test("SRCH-002: what each kind of result opens, and its menu")
    func choosing() async throws {
        let shop = try await Shop()
        let session = shop.session
        let album = try shop.album("Alpha")
        let track = try #require(await shop.rig.model.tracks(album).first)
        let eva = try #require(shop.rig.model.artists.first { $0.name == "Eva" })
        for (hit, route, first) in [
            (SearchHit.album(album), Route.album(album.id), "Play"),
            (.track(track), .album(album.id, track: track.id), "Edit Info…"),
            (.artist(eva.id, name: "Eva"), .artistID(eva.id), "Add to Favorites"),
            (.artist(nil, name: "Nobody"), .artist("Nobody"), nil),
            (.genre("Jazz"), .genre("Jazz"), nil),
        ] as [(SearchHit, Route, String?)] {
            session.browser.path = []
            session.choose(hit)
            #expect(session.browser.path.last == route)
            #expect(MenuReader { HitCommands(hit: hit, session: session) }.titles().first == first)
        }
    }

    @Test("SRCH-009: a picture for everything that can be found, also what has no album")
    func pictures() async throws {
        let shop = try await Shop()
        for hit in [SearchHit.artist(nil, name: "Nobody"), .genre("None"), .genre("Jazz"), .album(try shop.album("Alpha"))] {
            let screen = Screen(HitCover(hit: hit, session: shop.session).frame(width: 50, height: 50), width: 100, height: 100)
            screen.window.layoutIfNeeded()
            #expect(screen.window.contentView?.fittingSize.width ?? 0 >= 50)
        }
    }
}
