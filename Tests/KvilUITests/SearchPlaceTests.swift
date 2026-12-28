import Foundation
import KvilLibrary
import Testing

@testable import KvilUI

@MainActor
@Suite("Search as a place")
struct SearchPlaceTests {
    @Test("SRCH-008: Back leads from an album to the results, and then to an empty top")
    func levels() {
        let browser = Browser()
        browser.section = .search
        browser.searchText = "blue"
        browser.showAlbum(3)
        #expect(browser.path == [.results("blue"), .album(3)])
        browser.path.removeLast()
        #expect(browser.path == [.results("blue")] && browser.searchText == "blue")
        browser.path.removeLast()
        #expect(browser.searchText.isEmpty && browser.section == .search)
    }

    @Test("SRCH-008: What is opened after the search was changed goes back to the new results")
    func changedSearch() {
        let browser = Browser()
        browser.showResults(for: "blue")
        browser.searchText = "green"
        browser.showAlbum(3)
        browser.showAlbum(4)
        #expect(browser.path == [.results("green"), .album(3), .album(4)])
        browser.searchText = "gre"
        browser.path.removeLast()
        #expect(browser.searchText == "green")
    }

    @Test("SRCH-010: Another section clears the search, also when an album from it is open")
    func leaving() {
        for section in [BrowserSection.home, .albums, .folders] {
            let browser = Browser()
            browser.showResults(for: "blue")
            browser.showAlbum(3)
            browser.section = section
            #expect(browser.path.isEmpty && browser.searchText.isEmpty)
        }
        let browser = Browser()
        browser.showResults(for: "blue")
        browser.showFolders(["/a"])
        #expect(browser.section == .folders && browser.path.isEmpty && browser.searchText.isEmpty)
    }

    @Test("SRCH-005, SRCH-008: A click on Search leads to a fresh page")
    func fresh() {
        let browser = Browser()
        browser.showResults(for: "blue")
        browser.showAlbum(3)
        let focus = browser.searchFocus
        browser.showSectionPage()
        #expect(browser.section == .search && browser.path.isEmpty && browser.searchText.isEmpty)
        #expect(browser.searchFocus == focus + 1)
    }

    @Test("Emptying the field leaves the results, but not an album")
    func emptying() {
        let browser = Browser()
        browser.showResults(for: "blue")
        browser.showAlbum(3)
        browser.searchText = ""
        #expect(browser.path == [.results("blue"), .album(3)])
        browser.path.removeLast()
        #expect(browser.searchText == "blue")
        browser.searchText = ""
        #expect(browser.path.isEmpty && browser.section == .search)
    }

    @Test("Leaving the field at the top keeps the results, although macOS then empties the field")
    func leavingField() async throws {
        let browser = Browser()
        browser.isSearching = true
        browser.showResults(for: "blue")
        browser.leaveSearchField()
        browser.searchText = ""
        #expect(browser.path == [.results("blue")] && browser.searchText == "blue" && !browser.isSearching)
        browser.isSearching = true
        browser.leaveSearchField()
        browser.section = .home
        #expect(browser.searchText.isEmpty)
        browser.showResults(for: "blue")
        browser.searchText = ""
        #expect(browser.path.isEmpty)
    }

    @Test("SRCH-009: Typing at the top of the window does not leave the page")
    func typing() {
        let browser = Browser()
        browser.section = .artists
        browser.showAlbum(3)
        browser.searchText = "blue"
        #expect(browser.section == .artists && browser.path == [.album(3)])
    }

    @Test("UI-033: Search is restored with its results and the text in the field")
    func restoring() throws {
        let browser = Browser()
        browser.showResults(for: "blue")
        browser.showAlbum(3)
        let data = try JSONEncoder().encode(browser.place)
        let next = Browser()
        next.place = try JSONDecoder().decode(Browser.Place.self, from: data)
        #expect(next.section == .search && next.path == browser.path && next.searchText == "blue")
        next.closeMissing([])
        #expect(next.path == [.results("blue")])
    }

    @Test("SRCH-007: The history is brief, newest first, without repeats, and kept")
    func history() throws {
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = SearchHistory(defaults: defaults)
        for text in ["blue", "green", "  ", " Blue "] { history.add(text) }
        #expect(history.searches == ["Blue", "green"])
        #expect(SearchHistory(defaults: defaults).searches == ["Blue", "green"])
        history.remove("Blue")
        #expect(history.searches == ["green"])
        for number in 0..<20 { history.add("\(number)") }
        #expect(history.searches.count == SearchHistory.limit && history.searches.first == "19")
        history.clear()
        #expect(SearchHistory(defaults: defaults).searches.isEmpty)
    }

    @Test("SRCH-009: Suggestions hold the best of each kind, and fill up from the others")
    func suggestions() {
        func artists(_ n: Int) -> [SearchHit] { (0..<n).map { .artist(Int64($0), name: "\($0)") } }
        func names(_ n: Int) -> [SearchHit] { (100..<100 + n).map { .artist(Int64($0), name: "\($0)") } }
        var results = SearchResults()
        #expect(results.suggestions().isEmpty)
        results.artists = artists(5)
        results.albums = names(1)
        results.top = results.albums[0]
        // The best comes first, and only once.
        #expect(results.suggestions() == [results.albums[0]] + artists(5))
        results.albums = names(9)
        results.top = results.artists[0]
        #expect(results.suggestions() == artists(4) + names(2))
    }
}
