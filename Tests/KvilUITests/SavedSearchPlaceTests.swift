import Foundation
import KvilLibrary
import KvilPlayback
import Testing

@testable import KvilUI

@MainActor
@Suite("Saved searches in the window")
struct SavedSearchPlaceTests {
    @MainActor
    private final class NoMedia: MediaCenter {
        func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) {}
        func show(_ info: MediaInfo?) {}
        func connectSeeking(_ handle: @escaping @MainActor (Double) -> Void) {}
        func showPosition(_ position: MediaPosition?) {}
    }

    /// With "Rock" and "Jazz" saved, and nothing in the library.
    private func withSession(_ body: (AppSession, Browser) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "SavedSearchPlaceTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = LibraryModel(databaseURL: folder.appending(path: "Library.sqlite"))
        await model.start()
        let session = AppSession(model: model, player: Player(), media: NoMedia(), sleep: SleepGuard())
        try await model.save(nil, name: "Rock", text: "genre:rock")
        try await model.save(nil, name: "Jazz", text: "genre:jazz")
        #expect(model.savedSearches.map(\.name) == ["Jazz", "Rock"])
        try await body(session, session.browser)
    }

    @Test("SRCH-014: the sidebar opens a saved search, and highlights it until another search is opened")
    func sidebar() async throws {
        try await withSession { session, browser in
            let rock = session.model.savedSearches[1]
            session.sidebarRow = .saved(rock.id)
            #expect(browser.path == [.results("genre:rock")] && session.sidebarRow == .saved(rock.id))
            #expect(session.searchHistory.searches.isEmpty)
            browser.open(.genre("Rock"))
            #expect(session.sidebarRow == .saved(rock.id))
            // A click on the same row goes back to the results, with the saved text.
            session.showChosenRow()
            browser.searchText = "genre:rock mil"
            #expect(session.sidebarRow == .saved(rock.id))
            session.showChosenRow()
            #expect(browser.path == [.results("genre:rock")] && browser.searchText == "genre:rock")
            session.search("genre:rock miles")
            #expect(session.sidebarRow == .section(.search))
            // The list may report what it already shows.
            session.sidebarRow = .section(.search)
            #expect(browser.searchText == "genre:rock miles")
            session.sidebarRow = .saved(rock.id)
            session.sidebarRow = .section(.search)
            #expect(browser.path.isEmpty && browser.searchText.isEmpty)
            session.sidebarRow = .saved(rock.id)
            session.sidebarRow = .section(.albums)
            #expect(browser.section == .albums && browser.path.isEmpty)
        }
    }

    @Test("SRCH-014: a search that is saved or changed stays open")
    func saving() async throws {
        try await withSession { session, browser in
            browser.section = .search
            browser.searchText = "genre:folk "
            var editor = SearchEditor(text: browser.searchText)
            #expect(editor.canSave)
            editor.name = "Folk"
            try await session.save(editor)
            let folk = try #require(session.openSavedSearch)
            #expect(folk.name == "Folk" && browser.path == [.results("genre:folk")])

            browser.open(.genre("Folk"))
            editor = SearchEditor(folk)
            editor.text = "genre:folk rating:5"
            try await session.save(editor)
            #expect(browser.path == [.results("genre:folk rating:5"), .genre("Folk")])
            #expect(session.sidebarRow == .saved(folk.id) && browser.searchText == "genre:folk rating:5")

            // Another one is changed, and the open page is left alone.
            editor = SearchEditor(session.model.savedSearches.first { $0.name == "Rock" }!)
            editor.text = "genre:metal"
            try await session.save(editor)
            #expect(session.openSavedSearch?.name == "Folk")
            editor.name = " "
            #expect(!editor.canSave)
        }
    }

    @Test("SRCH-021: saving a search without an order suggests a varied one, which the user can take away")
    func varied() async throws {
        try await withSession { session, browser in
            browser.showResults(for: "genre:folk")
            var editor = SearchEditor.suggestion(for: browser.searchText)
            #expect(editor.isVaried && editor.name == "genre:folk" && editor.text == "genre:folk sort:suggested")
            editor.isVaried = false
            #expect(editor.text == "genre:folk")
            editor.isVaried = true
            try await session.save(editor)
            #expect(session.openSavedSearch?.name == "genre:folk")
            #expect(browser.path == [.results("genre:folk sort:suggested")])
            #expect(!SearchEditor.suggestion(for: "blue").isVaried)
            // One that is saved already is left as it is.
            #expect(!SearchEditor(session.model.savedSearches.first { $0.name == "Rock" }!).isVaried)
        }
    }

    @Test("SRCH-014: before deleting, the searches that stop working have a line each")
    func warning() {
        let all = [("Late night", "bpm:0"), ("Calm rock", "saved:\"late night\""), ("Calm jazz", "-saved:\"late night\"")]
            .enumerated().map { SavedSearch(id: Int64($0), name: $1.0, text: $1.1) }
        #expect(SavedSearchDialogs.warning(all[0], among: all).contains(":\n\n• Calm rock\n• Calm jazz\n\n"))
        #expect(!SavedSearchDialogs.warning(all[1], among: all).contains("•"))
    }

    @Test("macOS closes the pages when another row is highlighted, and Kvil opens them again")
    func pages() async throws {
        try await withSession { session, browser in
            session.sidebarRow = .saved(session.model.savedSearches[0].id)
            await session.settleRow()
            // Back, a while after.
            session.openPages = []
            #expect(browser.path.isEmpty && browser.searchText.isEmpty)
            await session.settleRow()

            session.sidebarRow = .saved(session.model.savedSearches[0].id)
            session.openPages = []
            #expect(session.openPages.isEmpty && browser.path == [.results("genre:jazz")])
            for _ in 0..<100 where session.openPages.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(session.openPages == [.results("genre:jazz")])
        }
    }
}
