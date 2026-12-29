import AppKit
import KvilLibrary
import SwiftUI
import Testing

@testable import KvilUI

/// Three albums by two artists, and a session with the real pages.
@MainActor
struct Shop {
    let rig: Rig
    let session: AppSession

    init(_ write: (Rig) throws -> Void = { _ in }) async throws {
        rig = try Rig()
        var count = 6
        for number in 1...3 {
            try rig.level("Alpha/\(number).aiff", 0.1, tags("Alpha", number, title: "One \(number)").merging(["TCON": "Jazz"]) { $1 })
        }
        for number in 1...2 { try rig.level("Beta/\(number).aiff", 0.2, tags("Beta", number, title: "Two \(number)")) }
        try rig.level("Gamma/1.aiff", 0.3, tags("Gamma", 1, artist: "Eva", albumArtist: "Eva", title: "Three"))
        try write(rig)
        count = try FileManager.default.subpathsOfDirectory(atPath: rig.folder.appending(path: "music").path)
            .count { $0.hasSuffix(".aiff") }
        await rig.scan(count)
        session = AppSession(model: rig.model, player: rig.player, media: SilentMedia(), sleep: SleepGuard())
    }

    func album(_ title: String) throws -> LibraryAlbum { try #require(rig.albums(title).first) }
    func open(_ section: BrowserSection) -> Screen {
        session.browser.section = section
        return Screen(RootView(session: session))
    }
}

@MainActor
@Suite("Pages", .onePageAtATime)
struct PageTests {
    @Test("UI-005, UI-048: Home opens a page for each heading, and an album")
    func home() async throws {
        let shop = try await Shop()
        let (model, browser) = (shop.rig.model, shop.session.browser)
        model.setFavorite(try shop.album("Beta"), true)
        let screen = shop.open(.home)
        await screen.waitFor("Favorites")
        #expect(await soon { !screen.buttons("Beta, Jan").isEmpty })
        #expect(screen.buttons("Recently Played").isEmpty)
        try await screen.press("Gamma, Eva")
        #expect(browser.path == [.album(try shop.album("Gamma").id)])
        await screen.waitFor("Three")
        browser.path = []
        try await screen.press("Recently Added")
        #expect(browser.path == [.recentlyAdded])
        browser.path = []
        try await screen.press("Favorites")
        #expect(browser.section == .favorites)
    }

    @Test("UI-001: the album page shows the tracks, and its buttons act on the album")
    func album() async throws {
        let shop = try await Shop()
        let screen = shop.open(.albums)
        try await screen.press("Alpha, Jan")
        for text in ["One 1", "One 2", "One 3", "Jazz", "3 tracks, 1 minute"] { await screen.waitFor(text) }
        try await screen.press("Add to Favorites")
        #expect(await soon { (try? shop.album("Alpha").isFavorite) == true })
        try await screen.press("Remove from Favorites")
        #expect(await soon { (try? shop.album("Alpha").isFavorite) == false })
        try await screen.press("4 stars")
        #expect(await soon { (try? shop.album("Alpha").rating) == 4 })
        #expect(await soon { screen.elements.contains { $0.help == "Remove Rating" } })
        try await screen.press("Jan")
        #expect(shop.session.browser.path.last == Route.artist(of: try shop.album("Alpha")))
        await screen.waitFor("Beta")
    }

    @Test("PLAY-004: double-clicking a track plays the album from there")
    func doubleClick() async throws {
        let shop = try await Shop()
        let screen = shop.open(.albums)
        shop.session.browser.open(.album(try shop.album("Alpha").id))
        await screen.waitFor("One 2")
        let list = try #require(screen.lists.last)
        try screen.open(try #require(screen.row("One 2", of: list)), in: list)
        #expect(await soon { shop.rig.player.queue.currentTrack?.title == "One 2" })
    }
}
