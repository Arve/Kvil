import Foundation
import Testing

@testable import KvilLibrary
@testable import KvilUI

@MainActor
@Suite("Suggestions in Home", .onePageAtATime)
struct SuggestionPageTests {
    /// Twelve more albums, each by an artist of its own.
    private func shop() async throws -> Shop {
        try await Shop { rig in
            for number in 1...12 {
                for track in 1...2 {
                    try rig.level(
                        "More \(number)/\(track).aiff", 0.1,
                        tags("More \(number)", track, artist: "Band \(number)", albumArtist: "Band \(number)",
                            title: "Song \(number * 100 + track)"))
                }
            }
        }
    }
    private func library(_ model: LibraryModel) -> HomeSuggestions.Library {
        .init(count: model.albums.count, filter: model.filter)
    }
    private func seen(_ shop: Shop) throws -> LibraryStore {
        try LibraryStore(path: shop.rig.folder.appending(path: "db/Library.sqlite").path)
    }

    @Test("REC-006, REC-007: Home begins with suggestions, one by each artist, and no singles")
    func row() async throws {
        let shop = try await shop()
        let screen = shop.open(.home)
        await screen.waitFor("Suggestions")
        #expect(await soon { shop.session.suggestions.albums.count == 13 })
        let albums = shop.session.suggestions.albums
        #expect(Set(albums.map(\.artistID)).count == 13 && albums.allSatisfy { !$0.isSingle })
        let texts = screen.texts
        #expect(try #require(texts.firstIndex(of: "Suggestions")) < (try #require(texts.firstIndex(of: "Recently Added"))))
        #expect(!texts.contains { $0.hasPrefix("Suggested Less Often") })
        let first = try #require(albums.first)
        try await screen.press("\(PlaybackText.title(first)), \(PlaybackText.artist(first))")
        #expect(shop.session.browser.path == [.album(first.id)])
        // Back again, everything is as it was.
        shop.session.browser.path = []
        await screen.waitFor("Recently Added")
        #expect(shop.session.suggestions.albums.map(\.id) == albums.map(\.id))
    }

    @Test("REC-006: the row stays for an hour, also when albums are added or hidden, and is new after that")
    func renewal() async throws {
        let shop = try await shop()
        let model = shop.rig.model
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let home = HomeSuggestions(model: model, now: { now })
        #expect(!home.isReady && home.albums.isEmpty)
        await home.follow(isOpen: true, library(model))
        let row = home.albums.map(\.id)
        #expect(home.isReady && row.count == 13)
        // However long the user looks at it.
        now += 90_000
        await home.follow(isOpen: true, library(model))
        #expect(home.albums.map(\.id) == row)
        await home.follow(isOpen: false, library(model))
        now += 3_500
        await home.follow(isOpen: true, library(model))
        #expect(home.albums.map(\.id) == row)

        try shop.rig.level("Late/1.aiff", 0.1, tags("Late", 1, artist: "New", albumArtist: "New", title: "A"))
        try shop.rig.level("Late/2.aiff", 0.1, tags("Late", 2, artist: "New", albumArtist: "New", title: "B"))
        model.rescan()
        #expect(await soon { !shop.rig.albums("Late").isEmpty })
        await home.follow(isOpen: true, library(model))
        #expect(home.albums.map(\.id) == row + [try shop.album("Late").id])

        // Twelve albums in a random order are hardly ever the same twice, and never four times.
        var isNew = false
        for _ in 0..<4 {
            await home.follow(isOpen: false, library(model))
            now += 3_600
            await home.follow(isOpen: true, library(model))
            if Array(home.albums.map(\.id).prefix(13)) != row { isNew = true }
        }
        #expect(isNew)
    }

    @Test("REC-011, REC-014: an album leaves the row at once, the others stay, and it can be brought back")
    func less() async throws {
        let shop = try await shop()
        let (model, home) = (shop.rig.model, shop.session.suggestions)
        let screen = shop.open(.home)
        #expect(await soon { home.albums.count == 13 })
        let row = home.albums
        home.setLessOften(row[3], true)
        #expect(home.albums == row.filter { $0.id != row[3].id })
        #expect(await soon { model.suggestedLess == [row[3].id] })
        #expect(await soon { !screen.buttons("Suggested Less Often (1)").isEmpty || screen.contains("Suggested Less Often (1)") })
        home.setLessOften(row[3], false)
        #expect(home.albums.map(\.id) == row.map(\.id))
        #expect(await soon { model.suggestedLess.isEmpty })
        #expect(await soon { !screen.contains("Suggested Less Often (1)") })

        model.setNeverRecommended(artist: try #require(row[5].artistID), true)
        #expect(await soon { !home.albums.contains { $0.id == row[5].id } })
        #expect(home.albums.count == 12)
    }

    @Test("REC-012: only albums that were on the screen for a while have been seen")
    func seen() async throws {
        let shop = try await shop()
        let model = shop.rig.model
        let home = HomeSuggestions(model: model, glance: .milliseconds(150))
        await home.follow(isOpen: true, library(model))
        let ids = home.albums.map(\.id)
        for id in ids[..<3] { home.setVisible(id, true) }
        home.setVisible(ids[1], false)
        let store = try seen(shop)
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await Set(store.suggestionsSeen().keys) == [ids[0], ids[2]])
        // Home is left at once.
        home.setVisible(ids[4], true)
        await home.follow(isOpen: false, library(model))
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await Set(store.suggestionsSeen().keys) == [ids[0], ids[2]])
        // Back again, it is still there.
        await home.follow(isOpen: true, library(model))
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await Set(store.suggestionsSeen().keys) == [ids[0], ids[2], ids[4]])
    }

    @Test("REC-012: the page itself tells which albums can be seen, not all in the row")
    func visible() async throws {
        let shop = try await shop()
        let screen = Screen(HomeView(session: shop.session), width: 700, height: 900)
        #expect(await soon { shop.session.suggestions.albums.count == 13 })
        await screen.waitFor("Recently Added")
        let store = try seen(shop)
        var found: Set<Int64> = []
        for _ in 0..<40 where found.isEmpty {
            try await Task.sleep(for: .milliseconds(250))
            found = Set(try await store.suggestionsSeen().keys)
        }
        // Three or four of these fit.
        #expect(found.isSubset(of: shop.session.suggestions.albums.prefix(4).map(\.id)) && found.count >= 3)
    }

    @Test("REC-015: what is played from the suggestions is recorded as such, and nothing else is")
    func started() async throws {
        let shop = try await shop()
        let (session, player) = (shop.session, shop.rig.player)
        _ = shop.open(.home)
        #expect(await soon { session.suggestions.albums.count == 13 })
        let albums = session.suggestions.albums
        let store = try seen(shop)
        func starts() async throws -> [String] {
            // Saved one after another, in the background.
            try await Task.sleep(for: .milliseconds(300))
            return try await store.listens().map(\.start)
        }
        await session.play(albums[0], isSuggested: true)
        #expect(try await starts() == ["home"])
        // From the page of an album that was opened from the row.
        session.browser.path = []
        try await Task.sleep(for: .milliseconds(200))
        session.suggestions.open(albums[1])
        session.browser.open(.album(albums[1].id))
        await session.play(albums[1], opensAlbum: false)
        #expect(try await starts() == ["home", "home"])
        // The same album, found in another way.
        session.browser.section = .albums
        await session.play(albums[2])
        await session.play(albums[1])
        #expect(try await starts() == ["home", "home", "chosen", "chosen"])
        // Queued from the row, and otherwise.
        await session.addToQueue(albums[3], isSuggested: true)
        await session.addToQueue(albums[4])
        player.next()
        player.next()
        #expect(player.queue.current?.album.id == albums[3].id)
        player.next()
        player.next()
        #expect(player.queue.current?.album.id == albums[4].id)
        #expect(try await starts() == ["home", "home", "chosen", "chosen", "home", "queue"])
    }
}
