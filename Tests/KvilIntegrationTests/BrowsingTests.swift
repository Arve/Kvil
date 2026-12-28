import Foundation
import KvilLibrary
import Testing

@testable import KvilPlayback
@testable import KvilUI

@MainActor
private final class FakeMediaCenter: MediaCenter {
    var send: (@MainActor (MediaCommand) -> Void)?
    var shown: [MediaInfo?] = []
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) { send = handle }
    func show(_ info: MediaInfo?) { shown.append(info) }
    var seek: (@MainActor (Double) -> Void)?
    var position: MediaPosition?
    func connectSeeking(_ handle: @escaping @MainActor (Double) -> Void) { seek = handle }
    func showPosition(_ position: MediaPosition?) { self.position = position }
}

@MainActor
struct BrowsingTests {
    private func setup() async throws -> (Rig, AppSession, FakeMediaCenter) {
        let rig = try Rig()
        for i in 1...3 { try rig.level("One/\(i).aiff", 0.1, tags("One", i)) }
        for i in 1...2 { try rig.level("Two/\(i).aiff", 0.2, tags("Two", i, albumArtist: "Eva")) }
        let media = FakeMediaCenter()
        let session = AppSession(
            model: rig.model, player: rig.player, media: media, sleep: SleepGuard())
        await rig.scan(5)
        return (rig, session, media)
    }

    @Test("UI-003, UI-023: an album is recently played once a track has played to its end")
    func recentlyPlayed() async throws {
        let (rig, session, _) = try await setup()
        rig.output.hold(at: 10_000)  // Partway into the first track
        await session.play(try #require(rig.albums("One").first))
        #expect(await eventually { rig.output.left.count >= 10_000 })
        rig.player.next()
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.albums("One").first?.lastPlayed == nil)

        rig.output.hold(at: .max)
        await rig.waitForEnd()
        #expect(await eventually { rig.albums("One").first?.lastPlayed != nil })
        #expect(rig.albums("Two").first?.lastPlayed == nil)
    }

    @Test("PLAY-003: playing from the grid opens the album")
    func playOpens() async throws {
        let (rig, session, _) = try await setup()
        let album = try #require(rig.albums("Two").first)
        session.browser.isNowPlaying = true
        await session.play(album)
        #expect(session.browser.path == [.album(album.id)])
        #expect(!session.browser.isNowPlaying)
        #expect(rig.player.queue.current?.album.title == "Two")
    }

    @Test("SRCH-002, SRCH-004: choosing a track opens its album, plays nothing and is remembered")
    func search() async throws {
        let (rig, session, _) = try await setup()
        session.browser.searchText = "track 2"
        let results = try await rig.model.search("track 2")
        #expect(results.tracks.count == 2)
        let hit = results.tracks[1]
        guard case .track(let track) = hit else {
            Issue.record("Expected a track")
            return
        }
        session.choose(hit)
        #expect(session.browser.path == [.album(track.albumID!, track: track.id)])
        #expect(rig.player.state == .stopped && rig.player.queue.upcoming.isEmpty)
        for _ in 0..<100 where try await rig.model.search("track 2").top != hit {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await rig.model.search("track 2").top == hit)
    }

    @Test("SRCH-007 to SRCH-009: a suggestion opens in Search, above its results, and is remembered")
    func suggestion() async throws {
        let (rig, session, _) = try await setup()
        session.browser.section = .artists
        session.browser.searchText = "track 2"
        let hit = try #require(try await rig.model.search("track 2").tracks.first)
        guard case .track(let track) = hit else { return }
        session.chooseSuggestion(hit)
        // macOS sends an ordinary search right after the choice.
        session.search("track 2")
        #expect(session.browser.section == .search)
        #expect(session.browser.path == [.results("track 2"), .album(track.albumID!, track: track.id)])
        #expect(session.searchHistory.searches == ["track 2"])
        #expect(rig.player.state == .stopped)
        try await Task.sleep(for: .milliseconds(350))
        session.search("one")
        #expect(session.browser.path == [.results("one")] && session.browser.searchText == "one")
        #expect(session.searchHistory.searches == ["one", "track 2"])
        session.search("  ")
        #expect(session.browser.path == [.results("one")])
    }

    @Test("AUD-010, KEY-003, PLAY-001: media keys control the player, and Control Center follows")
    func mediaKeys() async throws {
        let (rig, session, media) = try await setup()
        rig.output.hold(at: 1_000)
        media.send?(.togglePlay)
        #expect(rig.player.state == .stopped)  // Nothing to play yet
        await session.play(try #require(rig.albums("One").first))
        #expect(
            await eventually {
                media.shown.last
                    == MediaInfo(title: "Track 1", artist: "Jan", album: "One", isPlaying: true)
            })
        media.send?(.play)
        #expect(rig.player.state == .playing)
        media.send?(.pause)
        #expect(await eventually { media.shown.last??.isPlaying == false })
        media.send?(.next)
        #expect(await eventually { media.shown.last??.title == "Track 2" })
        media.send?(.previous)
        #expect(rig.player.queue.trackIndex == 0)
        rig.output.hold(at: .max)
        await rig.waitForEnd()
        #expect(await eventually { media.shown.last == .some(nil) })
    }

    @Test("Space plays and pauses, and a plain arrow leaves the volume alone")
    func keys() async throws {
        let (rig, session, _) = try await setup()
        #expect(!session.handle(" ", isEditing: false))
        rig.output.hold(at: 1_000)
        await session.play(try #require(rig.albums("One").first))
        #expect(session.handle(" ", isEditing: false))
        #expect(rig.player.state == .paused)
        #expect(!session.handle(" ", isEditing: true))
        session.browser.isNowPlaying = true
        #expect(!session.handle("\u{F701}", isEditing: false))
        #expect(rig.player.volume == 1)
        rig.player.next()
    }

    @Test("LIB-010, LIB-011: hidden music disappears from albums, search and playback")
    func filters() async throws {
        let (rig, _, _) = try await setup()
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/Audio/cover.mp3")
        for i in 1...2 {
            try FileManager.default.copyItem(at: fixture, to: rig.file("Lossy/0\(i) Song.mp3"))
        }
        rig.model.rescan()
        #expect(await eventually { rig.model.albums.count == 3 })
        rig.model.filter.hidesLossy = true
        #expect(await eventually { rig.model.albums.count == 2 })
        #expect(try await rig.model.search("song").isEmpty)
        rig.model.filter.hidesLossy = false
        #expect(await eventually { rig.model.albums.count == 3 })
    }

    @Test("UI-004, UI-001: albums are grouped by artist and genre, unknown last")
    func groups() async throws {
        let (rig, _, _) = try await setup()
        #expect(AlbumGroup.artists(rig.model.albums).map(\.name) == ["Eva", "Jan"])
        #expect(AlbumGroup.genres(rig.model.albums).map(\.name) == ["No genre"])
        let album = try #require(rig.albums("One").first)
        rig.model.setFavorite(album, true)
        #expect(await eventually { rig.albums("One").first?.isFavorite == true })
    }

    @Test("UI-044: two quick clicks on the same star leave the album unrated")
    func rating() async throws {
        let (rig, _, _) = try await setup()
        let album = try #require(rig.albums("One").first)
        rig.model.toggleRating(album, 3)
        #expect(await eventually { rig.albums("One").first?.rating == 3 })
        let rated = try #require(rig.albums("One").first)
        rig.model.toggleRating(rated, 3)
        #expect(await eventually { rig.albums("One").first?.rating == nil })
        rig.model.toggleRating(album, 4)
        rig.model.toggleRating(album, 4)
        rig.model.setFavorite(album, true)
        #expect(
            await eventually {
                let album = rig.albums("One").first
                return album?.isFavorite == true && album?.rating == nil
            })
    }

    @Test("META-026: languages are set for an album, an artist and folders, and the menu lists those in use")
    func languages() async throws {
        let (rig, _, _) = try await setup()
        let one = try #require(rig.albums("One").first)
        let artist = try #require(rig.model.artists.first { $0.id == one.artistID })
        rig.model.setLanguage(.add("nn"), of: .artist(artist))
        #expect(await eventually { rig.albums("One").first?.languages.codes == ["nn"] })
        #expect(rig.model.albums.allSatisfy { $0.artistID == artist.id || $0.languages.codes.isEmpty })
        #expect(rig.model.usedLanguages == ["nn"])

        let tagged = try #require(rig.albums("One").first)
        #expect(LanguageMenu.current(.artist(artist), [tagged])?.map(\.codes) == [["nn"]])
        rig.model.setLanguage(.add("en"), of: .album(tagged))
        #expect(await eventually { rig.albums("One").first?.languages.isOwn == true })
        let own = try #require(rig.albums("One").first)
        #expect(LanguageMenu.current(.artist(artist), [own])?.isEmpty == true)
        #expect(LanguageMenu.current(.album(own), [own])?.map(\.codes) == [["en"]])

        var folders: Set<String> = []
        for album in rig.model.albums {
            folders.formUnion(await rig.model.allTracks(album.id).map { ($0.path as NSString).deletingLastPathComponent })
        }
        rig.model.setLanguage(.add(AlbumLanguages.instrumental), of: .folders(folders))
        #expect(
            await eventually {
                rig.model.albums.allSatisfy { $0.languages.codes == ($0.id == own.id ? ["en"] : ["zxx"]) }
            })
        #expect(rig.model.usedLanguages == ["en"])
    }

    @Test("META-027: a track gets a language of its own, which its album counts and the menu lists")
    func trackLanguage() async throws {
        let (rig, _, _) = try await setup()
        let album = try #require(rig.albums("One").first)
        rig.model.setLanguage(.add("nb"), of: .album(album))
        let track = try #require(await rig.model.allTracks(album.id).first)
        rig.model.setLanguage(.add("en"), of: .tracks([track]))
        #expect(await eventually { rig.albums("One").first?.allLanguages == ["nb", "en"] })
        #expect(rig.albums("One").first?.languages.codes == ["nb"])
        #expect(rig.model.usedLanguages == ["en", "nb"])
        let changed = try #require(await rig.model.allTracks(album.id).first { $0.id == track.id })
        #expect(LanguageMenu.current(.tracks([changed]), [])?.map(\.codes) == [["en"]])
        rig.model.setLanguage(.clear, of: .tracks([changed]))
        #expect(await eventually { rig.albums("One").first?.allLanguages == ["nb"] })
    }

    @Test("META-026: every language can be found by name, but not codes without a meaning")
    func languageList() {
        #expect(LanguageText.search("norwegian").contains("nn"))
        #expect(LanguageText.search("  sami").contains("se"))
        #expect(LanguageText.search("qqqq").isEmpty)
        #expect(!LanguageText.all.contains("zxx") && !LanguageText.all.contains("und"))
        #expect(LanguageText.all.count > 150)
    }

    @Test("UI-045: favorites have a heart, not a star")
    func heart() { #expect(BrowserSection.favorites.symbol == "heart") }

    @Test("PLAY-001, PLAY-007: Control Center can seek; with seeking off it only shows the position")
    func controlCenterSeeking() async throws {
        let (rig, session, media) = try await setup()
        rig.output.hold(at: 1_000)
        await session.play(try #require(rig.albums("One").first))
        #expect(await eventually { media.position?.duration == 0.5 })
        rig.player.togglePlay()
        media.seek?(0.3)
        #expect(await eventually { media.position?.seconds == 0.3 })
        #expect(rig.player.state == .paused)
        rig.player.setAllowsSeeking(false)
        #expect(await eventually { media.position?.isSeekable == false })
        #expect(media.position?.duration == 0.5)
        media.seek?(0.1)
        #expect(rig.player.position >= 0.3)
        rig.player.next()
    }

    @Test("AUD-012: the display stays on in full-screen Now Playing, unless the user objects")
    func displaySleep() async throws {
        let rig = try Rig()
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sleep = SleepGuard()
        func session() -> AppSession {
            AppSession(
                model: rig.model, player: rig.player, media: FakeMediaCenter(), sleep: sleep,
                defaults: defaults)
        }
        let first = session()
        #expect(first.keepsDisplayAwake)
        first.setFullScreen(true)
        first.browser.isNowPlaying = true
        #expect(await eventually { sleep.isActive })
        first.keepsDisplayAwake = false
        #expect(await eventually { !sleep.isActive })
        #expect(!session().keepsDisplayAwake)
    }

    @Test("UI-033: Kvil opens where it was left, at first on Home, without pages that are gone")
    func reopening() async throws {
        let (rig, _, _) = try await setup()
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func session() -> AppSession {
            AppSession(
                model: rig.model, player: rig.player, media: FakeMediaCenter(),
                sleep: SleepGuard(), defaults: defaults)
        }
        let album = try #require(rig.albums("One").first)
        let first = session()
        #expect(first.browser.section == .home)
        first.browser.section = .artists
        first.browser.selectedGroup[.artists] = "Eva"
        first.browser.open(.artist("Jan"))
        first.browser.open(.album(album.id))
        first.browser.isNowPlaying = true
        first.appearance = .dark
        let place = first.browser.place
        func saved() -> Browser.Place? {
            defaults.data(forKey: "browserPlace").flatMap {
                try? JSONDecoder().decode(Browser.Place.self, from: $0)
            }
        }
        #expect(await eventually { saved() == place })
        let second = session()
        #expect(second.browser.place == place)
        #expect(!second.browser.isNowPlaying)
        #expect(second.appearance == .dark)

        second.browser.closeMissing(rig.model.albums.filter { $0.id != album.id })
        #expect(second.browser.path.isEmpty)  // Jan had only that album
    }

    @Test("UI-032: the newest albums come first, and a later track does not make an album new")
    func recentlyAdded() async throws {
        let (rig, _, _) = try await setup()
        try rig.level("Three/1.aiff", 0.1, tags("Three", 1))
        try rig.level("Three/2.aiff", 0.1, tags("Three", 2))
        rig.model.rescan()
        #expect(await eventually { rig.model.albums.count == 3 })
        try rig.level("One/4.aiff", 0.1, tags("One", 4))
        rig.model.rescan()
        #expect(await eventually { rig.albums("One").first?.trackCount == 4 })
        #expect(rig.model.albums.recentlyAdded.first?.title == "Three")
    }
}
