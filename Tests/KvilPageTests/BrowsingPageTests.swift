import AppKit
import KvilLibrary
import SwiftUI
import Testing

@testable import KvilUI

@MainActor
@Suite("Pages for browsing", .onePageAtATime)
struct BrowsingPageTests {
    @Test("UI-019: Favorites shows artists before albums, and says so when it is empty")
    func favorites() async throws {
        let shop = try await Shop()
        let screen = shop.open(.favorites)
        await screen.waitFor("Add an album or an artist to Favorites to see it here")
        shop.rig.model.setFavorite(try shop.album("Alpha"), true)
        #expect(await soon { !screen.buttons("Alpha, Jan").isEmpty })
        #expect(screen.buttons("Eva, artist").isEmpty)
        let eva = try #require(shop.rig.model.artists.first { $0.name == "Eva" })
        shop.rig.model.setFavorite(eva, true)
        #expect(await soon { !screen.buttons("Eva, artist").isEmpty })
        let texts = screen.texts
        #expect(try #require(texts.firstIndex(of: "Eva, artist")) < (try #require(texts.firstIndex(of: "Alpha, Jan"))))
        try await screen.press("Eva, artist")
        #expect(shop.session.browser.path == [.artistID(eva.id)])
        await screen.waitFor("Gamma")
    }

    @Test("UI-019: the page of an artist has a heart that adds and removes the artist")
    func artistHeart() async throws {
        let shop = try await Shop()
        let screen = shop.open(.artists)
        await screen.waitFor("Gamma")
        try await screen.press("Add to Favorites")
        #expect(await soon { shop.rig.model.artists.contains { $0.isFavorite } })
        try await screen.press("Remove from Favorites")
        #expect(await soon { !shop.rig.model.artists.contains { $0.isFavorite } })
    }

    @Test("UI-001: choosing an artist in the list shows only that artist's albums")
    func artists() async throws {
        let shop = try await Shop()
        let screen = shop.open(.artists)
        #expect(await soon { !screen.buttons("Alpha, Jan").isEmpty || !screen.buttons("Gamma, Eva").isEmpty })
        let list = try #require(screen.lists.last)
        for (artist, shown, hidden) in [("Eva", "Gamma, Eva", "Alpha, Jan"), ("Jan", "Alpha, Jan", "Gamma, Eva")] {
            screen.select([try #require(screen.row(artist, of: list))], in: list)
            #expect(await soon { !screen.buttons(shown).isEmpty && screen.buttons(hidden).isEmpty })
        }
        #expect(shop.session.browser.groupNames == ["Eva", "Jan"])
        let menu = try screen.menu(try #require(screen.row("Eva", of: list)), in: list)
        #expect(menu.titles().contains("Never Recommend This Artist"))
    }

    @Test("UI-001: a genre shows its albums, in the list and on a page of its own")
    func genres() async throws {
        let shop = try await Shop()
        let screen = shop.open(.genres)
        await screen.waitFor("Jazz")
        #expect(await soon { !screen.buttons("Alpha, Jan").isEmpty })
        #expect(screen.buttons("Beta, Jan").isEmpty)
        shop.session.browser.open(.genre("Jazz"))
        #expect(await soon { screen.window.title == "Jazz" })
        #expect(screen.buttons("Beta, Jan").isEmpty)
    }

    @Test("UI-023: Recently Played says what makes an album appear, and pages say what is gone")
    func messages() async throws {
        let shop = try await Shop()
        let screen = shop.open(.recentlyPlayed)
        await screen.waitFor("Albums appear here once a track has played to its end")
        let browser = shop.session.browser
        for (route, text) in [
            (Route.album(99_999), "This album is hidden or no longer in the library"),
            (.artistID(99_999), "This artist is hidden or no longer in the library"),
            (.artist("Nobody"), "This artist is hidden or no longer in the library"),
        ] {
            browser.path = [route]
            await screen.waitFor(text)
        }
        browser.path = [.artist("eva")]
        #expect(await soon { !screen.buttons("Gamma, Eva").isEmpty })
        browser.path = [.playing]
        await screen.waitFor("Nothing is playing")
        browser.path = []
        browser.section = nil
        await screen.waitFor("Choose a section")
    }

    @Test("UI-005, LIB-010: Home and Albums say so when the filters leave nothing")
    func nothing() async throws {
        let shop = try await Shop()
        shop.rig.model.filter.hidesLossy = true
        shop.rig.model.filter.hidesSingles = true
        let none = Screen(HomeView(session: AppSession(
            model: LibraryModel(databaseURL: shop.rig.folder.appending(path: "none.sqlite")), player: shop.rig.player,
            media: SilentMedia(), sleep: SleepGuard())))
        await none.waitFor("No albums to show")
    }

    @Test("LIB-001: without folders, Kvil asks for them and says that files are never changed")
    func welcome() async throws {
        let rig = try Rig()
        let session = AppSession(model: rig.model, player: rig.player, media: SilentMedia(), sleep: SleepGuard())
        let screen = Screen(RootView(session: session))
        await screen.waitFor("Choose the folders that hold your music. Your files are never changed.")
        #expect(!screen.buttons("Add Music Folders…").isEmpty)
    }

    @Test("A library that cannot be opened is reported, and the file is left alone")
    func broken() async throws {
        let rig = try Rig()
        let file = rig.folder.appending(path: "broken.sqlite")
        let data = Data(repeating: 7, count: 5_000)
        try data.write(to: file)
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let model = LibraryModel(databaseURL: file, defaults: UserDefaults(suiteName: suite)!)
        let screen = Screen(RootView(session: AppSession(
            model: model, player: rig.player, media: SilentMedia(), sleep: SleepGuard())))
        await screen.waitFor("The library cannot be opened")
        #expect(try Data(contentsOf: file) == data)
    }

    // MARK: - Menus

    @Test("META-024: album art can be searched for from a single, unless it has no album tag")
    func singleMenu() async throws {
        let shop = try await Shop { try $0.level("Loose/1.aiff", 0.4, ["TIT2": "Loose", "TPE1": "Jan"]) }
        let find = "Find Missing Album Art"
        func item(_ album: LibraryAlbum) throws -> (isEnabled: Bool, reason: String?) {
            let menu = MenuReader { AlbumCommands(album: album, session: shop.session) }
            let isEnabled = menu.isEnabled(find)
            return (isEnabled, try #require(menu.menu.items.first { $0.title == find }).subtitle)
        }
        let tagged = try item(shop.album("Gamma"))
        #expect(tagged.isEnabled && (tagged.reason ?? "").isEmpty)
        let loose = try item(try #require(shop.rig.model.albums.first { $0.title == nil }))
        #expect(!loose.isEnabled && loose.reason == "Needs an artist and an album tag")
    }

    @Test("UI-019, UI-044, REC-014: the menu of an album")
    func albumMenu() async throws {
        let shop = try await Shop()
        let (model, session) = (shop.rig.model, shop.session)
        func menu(_ title: String = "Alpha") throws -> MenuReader {
            let album = try shop.album(title)
            return MenuReader { AlbumCommands(album: album, session: session) }
        }
        #expect(try menu().titles().contains("Find Missing Album Art"))
        try menu().choose("Add to Favorites")
        #expect(await soon { (try? shop.album("Alpha").isFavorite) == true })
        try menu().choose("Rating", "3 stars")
        #expect(await soon { (try? shop.album("Alpha").rating) == 3 })
        #expect(try menu().isOn("Rating", "3 stars"))
        #expect(try !menu().isOn("Rating", "4 stars"))
        try menu().choose("Never Recommend This Artist")
        #expect(await soon { model.unwantedArtists.count == 1 })
        #expect(try menu().isOn("Never Recommend This Artist"))
        try menu().choose("Edit Info…")
        #expect(await soon { session.editor?.tracks.count == 3 })
        session.editor = nil
        try menu().choose("Play")
        #expect(await soon { shop.rig.player.queue.current?.album.title == "Alpha" })
        try menu("Beta").choose("Add to Queue")
        #expect(await soon { shop.rig.player.queue.upcoming.map(\.album.title) == ["Beta"] })
        try menu("Beta").choose("Fix Grouping in Folder Browser")
        #expect(await soon { session.browser.section == .folders })
        #expect(session.browser.selectedFolders.map { ($0 as NSString).lastPathComponent } == ["Beta"])
    }

    @Test("PLAY-003, META-026: the menu of tracks has no play commands, and tags their language")
    func trackMenu() async throws {
        let shop = try await Shop()
        let album = try shop.album("Alpha")
        let tracks = await shop.rig.model.tracks(album)
        func menu(_ tracks: [LibraryTrack], folder: Bool = true) -> MenuReader {
            MenuReader { TrackCommands(tracks: tracks, session: shop.session, showsFolderCommand: folder) }
        }
        #expect(menu([]).titles() == [])
        #expect(menu(tracks).titles() == ["Edit Info…", "Language", "Reveal Track Folder in Browser", "Show in Finder"])
        #expect(!menu(tracks, folder: false).titles().contains("Reveal Track Folder in Browser"))
        #expect(menu(tracks).isOn("Language", "Same as Album"))
        try menu([tracks[0]]).choose("Language", "Instrumental")
        #expect(await soon { !shop.rig.model.albums.allSatisfy { $0.allLanguages.isEmpty } })
        let now = await shop.rig.model.tracks(album)
        #expect(menu([now[0]]).isOn("Language", "Instrumental"))
        #expect(!menu([now[1]]).isOn("Language", "Instrumental"))
        try menu([now[0]]).choose("Language", "Same as Album")
        #expect(await soon { shop.rig.model.albums.allSatisfy { $0.allLanguages.isEmpty } })
        try menu([tracks[1]]).choose("Language", "Other Language…")
        #expect(shop.session.languageTarget == .tracks([tracks[1]]))
        shop.session.languageTarget = nil
        try menu([tracks[1]]).choose("Edit Info…")
        #expect(await soon { shop.session.editor?.title == "One 2" })
        try menu([tracks[1]]).choose("Reveal Track Folder in Browser")
        #expect(shop.session.browser.section == .folders)
    }

    @Test("META-026: a language for an artist or folders tags albums, and Clear takes it away")
    func artistMenu() async throws {
        let shop = try await Shop()
        let model = shop.rig.model
        func artist() throws -> LibraryArtist { try #require(model.artists.first { $0.name == "Jan" }) }
        func menu() throws -> MenuReader {
            let artist = try artist()
            return MenuReader { ArtistCommands(artist: artist, session: shop.session) }
        }
        #expect(try !menu().isEnabled("Tag All Albums with Language", "Clear"))
        try menu().choose("Tag All Albums with Language", "Instrumental")
        #expect(await soon { model.albums.count { $0.allLanguages.contains(AlbumLanguages.instrumental) } == 2 })
        #expect(try menu().isOn("Tag All Albums with Language", "Instrumental"))
        try menu().choose("Tag All Albums with Language", "Clear")
        #expect(await soon { model.albums.allSatisfy { $0.allLanguages.isEmpty } })
        try menu().choose("Add to Favorites")
        #expect(await soon { (try? artist().isFavorite) == true })
        #expect(try menu().titles().first == "Remove from Favorites")
        let folder = shop.rig.folder.appending(path: "music/Gamma").path
        let folders = MenuReader { LanguageMenu(target: .folders([folder]), session: shop.session) }
        #expect(folders.titles("Tag All Albums with Language").contains("Clear"))
        try folders.choose("Tag All Albums with Language", "Instrumental")
        #expect(await soon { (try? shop.album("Gamma").allLanguages) == [AlbumLanguages.instrumental] })
    }
}
