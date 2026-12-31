import AVFoundation
import AppKit
import KvilLibrary
import KvilPlayback
import SwiftUI
import Testing

@testable import KvilUI
@testable import KvilVinyl

@MainActor
@Suite("Pages for playing", .onePageAtATime)
struct PlayingPageTests {
    /// Plays the first album, and lets it stop where it is, so that the page keeps still.
    private func playing(_ titles: String...) async throws -> Shop {
        let shop = try await Shop()
        shop.rig.output.hold(at: 4_000)
        for (index, title) in titles.enumerated() {
            let album = try await shop.rig.playable(title)
            if index == 0 { shop.rig.player.play(album) } else { shop.rig.player.addToQueue(album) }
        }
        #expect(await soon { shop.rig.player.state == .playing })
        return shop
    }

    @Test("UI-038: Now Playing shows the album and the queue, and its buttons lead on")
    func queue() async throws {
        let shop = try await playing("Alpha", "Beta")
        let browser = shop.session.browser
        browser.section = .albums
        browser.showPlaying()
        let screen = Screen(RootView(session: shop.session))
        for text in ["One 1", "One 3", "Two 1", "Two 2", "Current track"] { await screen.waitFor(text) }
        let list = try #require(screen.lists.last)
        // Queued albums wait for their turn.
        try screen.open(try #require(screen.row("Two 2", of: list)), in: list)
        #expect(shop.rig.player.queue.currentTrack?.title == "One 1")
        try screen.open(try #require(screen.row("One 3", of: list)), in: list)
        #expect(await soon { shop.rig.player.queue.currentTrack?.title == "One 3" })
        #expect(shop.rig.player.queue.upcoming.map(\.album.title) == ["Beta"])
        try await screen.press("Beta")
        #expect(browser.path.last == .album(try shop.album("Beta").id))
    }

    @Test("UI-008, UI-027: the full window player shows the track and what comes next, and closes")
    func fullWindow() async throws {
        let shop = try await playing("Alpha", "Beta")
        let session = shop.session
        session.picture = .art
        let screen = shop.open(.albums)
        await screen.waitFor("Beta, Jan")
        session.browser.isNowPlaying = true
        for text in ["One 1", "Jan", "Alpha", "Next: Beta"] { await screen.waitFor(text) }
        #expect(await soon { screen.window.titlebarAppearsTransparent })
        try await screen.press("Next")
        #expect(await soon { shop.rig.player.queue.currentTrack?.title == "One 2" })
        await screen.waitFor("One 2")
        try await screen.press("Previous")
        #expect(await soon { shop.rig.player.queue.currentTrack?.title == "One 1" })
        try await screen.press("Pause")
        #expect(await soon { shop.rig.player.state == .paused })
        try await screen.press("Show Vinyl")
        #expect(session.picture == .vinyl)
        try await screen.press("Show Synthwave")
        #expect(session.picture == .synthwave)
        try await screen.press("Show Aurora")
        #expect(session.picture == .aurora)
        try await screen.press("Show Album Art")
        #expect(session.picture == .art)
        try await screen.press("Close Full Window Player")
        #expect(!session.browser.isNowPlaying)
        #expect(await soon { !screen.window.titlebarAppearsTransparent })
    }

    /// Two albums of a known year, and one with files in different formats.
    private func dated() async throws -> Shop {
        let shop = try await Shop { rig in
            for (album, year) in [("Old", "1959"), ("Newer", "1971")] {
                // Singles cannot be queued (QUE-001).
                for number in 1...2 {
                    try rig.level("\(album)/\(number).aiff", 0.1, tags(album, number, title: "\(album) \(number)").merging(["TCON": "Jazz", "TDRC": year]) { $1 })
                }
            }
        }
        shop.rig.output.hold(at: 4_000)
        try shop.rig.tone("Mixed/1.wav", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2], 0..<44_100)
        try shop.rig.tone("Mixed/2.m4a", [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2], 0..<44_100)
        shop.rig.model.rescan()
        #expect(await soon { shop.rig.model.snapshot.trackCount == 12 && shop.rig.model.snapshot.scan == nil })
        return shop
    }
    private func mixed(_ shop: Shop) async throws -> PlayableAlbum {
        #expect(await soon { shop.rig.model.albums.count == 6 })
        let known = ["Alpha", "Beta", "Gamma", "Old", "Newer"]
        let album = try #require(shop.rig.model.albums.first { !known.contains($0.title ?? "") })
        return PlaybackText.playable(album, await shop.rig.model.tracks(album), picked: nil)
    }

    @Test("UI-038, META-017: Now Playing tells genre, year and format, as the page of the album does")
    func facts() async throws {
        let shop = try await dated()
        shop.rig.player.play(try await shop.rig.playable("Old"))
        shop.rig.player.addToQueue(try await shop.rig.playable("Newer"))
        shop.session.browser.showPlaying()
        let screen = Screen(PlayingView(session: shop.session))
        await screen.waitFor("Jazz · 1959 · PCM")
        await screen.waitFor("Jazz · 1971 · PCM")

        // Formats that differ are on each track.
        shop.rig.player.play(try await mixed(shop))
        await screen.waitFor("PCM")
        await screen.waitFor("AAC")
    }

    @Test("UI-038: the playing album has the same buttons in Now Playing as on its own page, and queued ones have none")
    func sameHeader() async throws {
        let shop = try await playing("Alpha", "Beta")
        let names = ["Add to Queue", "Add to Favorites", "Album Art", "4 stars", "Previous", "Pause", "Next"]
        func count(_ screen: Screen, _ name: String) -> Int {
            screen.elements.count {
                // Menus have their name only as a tooltip.
                $0.role == "AXButton" && $0.label == name || $0.role == "AXMenuButton" && $0.help == name
            }
        }
        let own = Screen(AlbumView(album: try shop.album("Alpha"), session: shop.session))
        let page = Screen(PlayingView(session: shop.session))
        await page.waitFor("Two 1")
        for name in names {
            #expect(await soon { count(own, name) == 1 && count(page, name) == 1 }, "\(name): \(count(own, name)), \(count(page, name))")
        }
        // Each track has one too: three here, and two of the queued album.
        #expect(await soon { count(own, "More") == 1 + 3 && count(page, "More") == 1 + 3 + 2 })
        try await page.press("Add to Favorites")
        #expect(await soon { (try? shop.album("Alpha").isFavorite) == true })
        try await page.press("4 stars")
        #expect(await soon { (try? shop.album("Alpha").rating) == 4 })
        try await page.press("Add to Queue")
        #expect(await soon { shop.rig.player.queue.upcoming.map(\.album.title) == ["Beta", "Alpha"] })
        try await page.press("Alpha")
        #expect(shop.session.browser.path.last == .album(try shop.album("Alpha").id))
    }

    @Test("UI-001: the round buttons of an album have the same size")
    func sameSize() async throws {
        let shop = try await Shop()
        let screen = Screen(AlbumView(album: try shop.album("Alpha"), session: shop.session))
        await screen.waitFor("One 1")
        let names = ["Add to Queue", "Add to Favorites", "Album Art", "More"]
        // The header comes before the tracks, which have a smaller "More" each.
        let sizes = names.compactMap { name in
            screen.elements.first { $0.label == name || $0.help == name }
                .flatMap { ($0.object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue.size }
        }
        #expect(sizes.count == 4 && sizes.allSatisfy { $0 == sizes[0] && $0.width == $0.height && $0.width > 20 }, "\(sizes)")
    }

    @Test("UI-008, META-017: the full window player tells the year, and the format of the track that plays")
    func fullWindowFacts() async throws {
        let shop = try await dated()
        shop.rig.player.play(try await shop.rig.playable("Old"))
        let screen = Screen(NowPlayingView(session: shop.session))
        await screen.waitFor("1959 · PCM")
        shop.rig.player.play(try await mixed(shop))
        await screen.waitUntilGone("1959 · PCM")
        await screen.waitFor("PCM")
        shop.rig.player.next()
        await screen.waitFor("AAC")
    }

    @Test("UI-008: without music the full window player says so")
    func nothing() async throws {
        let shop = try await Shop()
        let screen = Screen(NowPlayingView(session: shop.session))
        await screen.waitFor("Nothing is playing")
        #expect(screen.buttons("Show Synthwave").isEmpty && !screen.shows("Choose Picture"))
    }

    @Test("UI-028: the bar opens Now Playing and the full window player")
    func bar() async throws {
        let shop = try await playing("Alpha", "Beta")
        let screen = Screen(PlaybackBar(session: shop.session), height: 200)
        for text in ["One 1", "Jan — Alpha"] { await screen.waitFor(text) }
        #expect(screen.elements.contains { $0.help == "Albums waiting: 1" })
        try await screen.press("Show Now Playing")
        #expect(shop.session.browser.path == [.playing])
        try await screen.press("Full Window Player")
        #expect(shop.session.browser.isNowPlaying)
    }

    @Test("UI-027: the page of the playing album has the large controls")
    func albumControls() async throws {
        let shop = try await playing("Alpha")
        let screen = shop.open(.albums)
        shop.session.browser.open(.album(try shop.album("Alpha").id))
        // In the bar and on the page.
        #expect(await soon { screen.buttons("Pause").count == 2 })
        await screen.waitFor("Current track")
        shop.session.browser.path = [.album(try shop.album("Beta").id)]
        #expect(await soon { screen.buttons("Pause").count == 1 })
        try await screen.press("Add to Queue")
        #expect(await soon { shop.rig.player.queue.upcoming.map(\.album.title) == ["Beta"] })
    }

    /// The rows of controls on the page: the middles of Previous, Pause, Next and the volume, by height.
    private func rows(_ screen: Screen) -> [[CGFloat]] {
        let names = ["Previous", "Pause", "Next", "Volume"]
        let found = screen.elements.filter { names.contains($0.label) && ["AXButton", "AXSlider"].contains($0.role) }
            .map { screen.frame($0) }.sorted { $0.midY < $1.midY }
        return found.reduce(into: [[NSRect]]()) { rows, frame in
            if let last = rows.last?.last, abs(last.midY - frame.midY) < 12 { rows[rows.count - 1].append(frame) } else { rows.append([frame]) }
        }.map { $0.map(\.midX).sorted() }
    }

    @Test("UI-027: the large controls and the volume stay on one row in the smallest window")
    func oneRow() async throws {
        let shop = try await playing("Alpha")
        shop.session.browser.isNowPlaying = true
        let full = Screen(RootView(session: shop.session), width: 760, height: 480)
        await full.waitFor("Close Full Window Player")
        #expect(await soon { self.rows(full).map(\.count) == [4] }, "\(rows(full))")
        shop.session.browser.isNowPlaying = false
        for route in [Route.album(try shop.album("Alpha").id), .playing] {
            shop.session.browser.section = .albums
            let screen = Screen(RootView(session: shop.session), width: 760, height: 900)
            shop.session.browser.open(route)
            // In the bar and on the page.
            #expect(await soon { self.rows(screen).map(\.count) == [4, 4] }, "\(rows(screen))")
            let split = try #require(screen.views(NSSplitView.self).first)
            for width in [160.0, 280] {
                split.setPosition(width, ofDividerAt: 0)
                #expect(await soon {
                    let sliders = screen.elements.filter { $0.label == "Volume" && $0.role == "AXSlider" }.map { screen.frame($0) }
                    return self.rows(screen).map(\.count) == [4, 4] && sliders.allSatisfy { $0.width > 40 && $0.maxX < 760 }
                }, "\(width): \(rows(screen))")
            }
        }
    }

    @Test("UI-049: every control with only a symbol has a tooltip, and the path of a row does not replace it")
    func tooltips() async throws {
        let shop = try await playing("Alpha", "Beta")
        func check(_ screen: Screen, _ expected: [String], sourceLocation: SourceLocation = #_sourceLocation) async {
            var found: Set<String> = []
            #expect(await soon {
                found = Set(screen.elements.compactMap { screen.tooltip($0) })
                return found.isSuperset(of: expected)
            }, "\(Set(expected).subtracting(found)) not in \(found)", sourceLocation: sourceLocation)
        }
        let output = "Output: " + (shop.rig.player.outputs.first { $0.id == shop.rig.player.outputID }?.name ?? "No Output")
        let controls = ["Previous Track", "Pause", "Next Track", "Position", output]
        await check(Screen(PlaybackBar(session: shop.session), height: 200),
            controls + ["Show Now Playing", "Albums waiting: 1", "Show the full window player"])
        await check(Screen(NowPlayingView(session: shop.session)),
            controls + ["Back to browsing", shop.session.picture.next.help, "Choose the picture"])
        await check(Screen(TurnButton {}, width: 200, height: 200), ["Turn the Record Over"])
        shop.rig.player.togglePlay()
        await check(Screen(TransportButtons(player: shop.rig.player), width: 300, height: 100), ["Play"])

        let page = shop.open(.albums)
        shop.session.browser.open(.album(try shop.album("Alpha").id))
        await page.waitFor("One 3")
        let track = shop.rig.folder.appending(path: "music/Alpha/3.aiff").path
        await check(page, ["Add to Queue", "Add to Favorites", "Album Art", "More", "1 star"])
        let rows = page.elements.filter { $0.role == "AXMenuButton" && $0.help != "Album Art" }.map { page.tooltip($0) }
        #expect(rows.filter { $0 == "More" }.count == 4 && !rows.contains(track), "\(rows)")
        let title = try #require(page.elements.first { ($0.value == "One 3" || $0.label == "One 3") && page.frame($0).width > 0 })
        #expect(page.tooltip(title) == track)
        await check(shop.open(.folders), ["Show subfolders"])
    }

    @Test("VIN-013: the record is drawn for the playing side")
    func record() async throws {
        let shop = try await playing("Alpha")
        let entry = try #require(shop.rig.player.queue.current)
        let track = try #require(shop.rig.player.queue.currentTrack)
        let screen = Screen(RecordView(album: entry.album, track: track.id, session: shop.session), width: 400, height: 400)
        #expect(await soon { screen.views(NSView.self).contains { "\(type(of: $0))".contains("VinylDisplay") } })
    }

    @Test("VIN-017: the record is drawn at the level of the whole album, and not measured music as it is")
    func recordLevel() async throws {
        let rig = try Rig()
        let format: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16]
        try rig.tone("A/tone.wav", format, 0..<88_200)
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let model = LibraryModel(
            databaseURL: rig.folder.appending(path: "db/Measured.sqlite"),
            defaults: try #require(UserDefaults(suiteName: suite)), measuresLoudness: true)
        await model.start()
        model.addFolders([rig.folder.appending(path: "music")])
        var level: (loudness: Double, peak: Double)?
        for _ in 0..<200 where level == nil {
            if let album = model.albums.first { level = await model.albumLevel(album.id) }
            if level == nil { try await Task.sleep(for: .milliseconds(50)) }
        }
        let found = try #require(level)
        let entry = try #require(model.albums.first)
        let track = try #require(await model.tracks(entry).first)
        func album(_ id: Int64) -> PlayableAlbum {
            PlayableAlbum(id: id, title: "A", tracks: [
                PlayableTrack(id: track.id, url: URL(filePath: "/x"), title: "", duration: 2)
            ])
        }
        let points = try #require(await model.grooves([track.id])[track.id])
        let raw = VinylGrooves([VinylTrack(duration: 2, levels: points)], speed: 45)
        let expected = VinylGrooves(
            [VinylTrack(duration: 2, levels: points)], speed: 45,
            level: VinylLevel(loudness: found.loudness, peak: found.peak))
        #expect(raw != expected)
        #expect(await RecordView.surface(album(entry.id), playing: track.id, in: model).grooves == expected)
        #expect(await RecordView.surface(album(entry.id + 1_000), playing: track.id, in: model).grooves == raw)

        // The synthwave landscape has the same level. Only the walls change.
        let land = await SceneryView.land(album(entry.id), in: model)
        let plain = await SceneryView.land(album(entry.id + 1_000), in: model)
        #expect(!land.rows.isEmpty && land.rows.count == plain.rows.count)
        #expect(land.rows.map(\.heading) == plain.rows.map(\.heading) && land.rows.map(\.shape) == plain.rows.map(\.shape))
        let (sky, plainSky) = (await SceneryView.sky(album(entry.id), in: model), await SceneryView.sky(album(entry.id + 1_000), in: model))
        #expect(!sky.moments.isEmpty && zip(sky.moments, plainSky.moments).allSatisfy { $0.level < $1.level })
        #expect(zip(land.rows, plain.rows).allSatisfy { $0.walls.x < $1.walls.x && $0.walls.y < $1.walls.y })
    }

    private func press(_ keys: [String], _ shop: Shop, _ screen: Screen, _ flags: NSEvent.ModifierFlags = [], isARepeat: Bool = false) throws -> [Bool] {
        try keys.map { key in
            shop.session.handle(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: screen.window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: isARepeat, keyCode: 0)))
        }
    }

    @Test("KEY-008: keys without a function are silent in the full window player only, and Esc closes it")
    func silentKeys() async throws {
        let shop = try await playing("Alpha")
        let browser = shop.session.browser
        let screen = shop.open(.albums)
        await screen.waitFor("Alpha, Jan")
        #expect(try press(["x"], shop, screen) == [false], "Other pages are as before")
        browser.isNowPlaying = true
        await screen.waitFor("One 1")
        #expect(try press(["x", "\r", "\u{F700}"], shop, screen) == [true, true, true])
        #expect(try press(["\t"], shop, screen) == [false])
        #expect(try press(["f"], shop, screen, .command) == [false])
        #expect(try press(["f"], shop, screen, .function) == [false])
        #expect(try press([" "], shop, screen) == [true] && shop.rig.player.state == .paused)
        #expect(try press(["\u{1B}"], shop, screen) == [true] && !browser.isNowPlaying)
    }

    @Test("VIN-016: the hidden keys show the chosen picture alone, and Esc goes back one step at a time", arguments: PlayerPicture.allCases)
    func hidden(_ picture: PlayerPicture) async throws {
        let shop = try await playing("Alpha")
        let (session, browser) = (shop.session, shop.session.browser)
        session.picture = picture
        let screen = shop.open(.albums)
        await screen.waitFor("Alpha, Jan")
        func views(_ name: String) -> [NSView] { screen.views(NSView.self).filter { "\(type(of: $0))".contains(name) } }
        let keys = HiddenKeys.order
        _ = try press(keys, shop, screen)
        #expect(!browser.isFilling, "Only in the full window player")
        browser.isNowPlaying = true
        await screen.waitFor("One 1")
        _ = try press(Array(keys.prefix(5)), shop, screen)
        _ = try press(["\u{F702}"], shop, screen, isARepeat: true)
        _ = try press(Array(keys.dropFirst(5)), shop, screen)
        #expect(browser.isFilling && session.picture == picture, "A key that is held down counts once")
        await screen.waitUntilGone("One 1")
        #expect(screen.buttons("Close Full Window Player").isEmpty && screen.buttons("Pause").isEmpty)
        #expect(shop.rig.player.volume == 1 && shop.rig.player.queue.trackIndex == 0)

        let size = try #require(screen.window.contentView).bounds.size
        switch picture {
        case .synthwave, .aurora:
            #expect(await soon { views("FlightDisplay").first?.frame.size == size }, "To every edge")
        case .vinyl:
            #expect(await soon {
                views("VinylDisplay").first.map { $0.frame.width > size.width - 120 && $0.frame.width < size.width - 40 } == true
            }, "Nearly as large as the window")
        case .art: #expect(views("FlightDisplay").isEmpty && views("VinylDisplay").isEmpty)
        }

        #expect(try press([" "], shop, screen) == [true] && shop.rig.player.state == .paused)
        #expect(try press(["\u{1B}"], shop, screen) == [true] && !browser.isFilling && browser.isNowPlaying)
        await screen.waitFor("One 1")
        _ = try press(Array(keys.prefix(9)), shop, screen)
        #expect(try press(["\u{1B}"], shop, screen) == [true] && !browser.isNowPlaying)
        browser.isNowPlaying = true
        _ = try press(["a"], shop, screen)
        #expect(!browser.isFilling, "Closing starts all over")
        _ = try press(keys, shop, screen)
        #expect(browser.isFilling)
        browser.isNowPlaying = false
        browser.isNowPlaying = true
        #expect(!browser.isFilling)
    }

    @Test("VIN-016: the picture alone turns full screen on, and only turns off what it turned on itself")
    func hiddenFullScreen() async throws {
        let shop = try await playing("Alpha")
        let (session, browser) = (shop.session, shop.session.browser)
        let screen = shop.open(.albums)
        await screen.waitFor("Alpha, Jan")
        var switches = 0
        session.switchFullScreen = { _ in switches += 1 }
        browser.isNowPlaying = true
        browser.isFilling = true
        #expect(switches == 1)
        session.setFullScreen(true)
        browser.isFilling = false
        #expect(switches == 2)
        session.setFullScreen(false)
        // Back before macOS is there.
        browser.isFilling = true
        browser.isFilling = false
        #expect(switches == 3)
        session.setFullScreen(true)
        #expect(switches == 4)
        session.setFullScreen(false)
        // Out of full screen in another way, and by closing the player.
        browser.isFilling = true
        session.setFullScreen(true)
        session.setFullScreen(false)
        #expect(!browser.isFilling && switches == 5)
        browser.isFilling = true
        session.setFullScreen(true)
        browser.isNowPlaying = false
        #expect(switches == 7)
        session.setFullScreen(false)
        // The user's own full screen stays.
        session.setFullScreen(true)
        browser.isNowPlaying = true
        browser.isFilling = true
        browser.isFilling = false
        #expect(switches == 7)
    }

    @Test("VIN-013: each picture is drawn, and the menu chooses any of them")
    func pictures() async throws {
        let shop = try await playing("Alpha")
        let session = shop.session
        session.browser.isNowPlaying = true
        let screen = Screen(NowPlayingView(session: session))
        func shows(_ name: String) -> Bool { screen.views(NSView.self).contains { "\(type(of: $0))".contains(name) } }
        #expect(await soon { shows("VinylDisplay") && !shows("FlightDisplay") })
        func menu() -> MenuReader { MenuReader { PictureChoices(session: session) } }
        #expect(menu().titles() == ["Album Art", "Vinyl", "Synthwave", "Aurora"])
        #expect(menu().isOn("Vinyl") && !menu().isOn("Synthwave"))
        try menu().choose("Synthwave")
        #expect(session.picture == .synthwave && menu().isOn("Synthwave") && !menu().isOn("Vinyl"))
        #expect(await soon { shows("FlightDisplay") && !shows("VinylDisplay") })
        try menu().choose("Aurora")
        #expect(session.picture == .aurora)
        #expect(await soon { shows("FlightDisplay") && !shows("VinylDisplay") })
        try menu().choose("Album Art")
        #expect(session.picture == .art)
        #expect(await soon { !shows("FlightDisplay") && !shows("VinylDisplay") })
    }

    @Test("VIN-013: the picture is remembered, also from before there were three")
    func rememberedPicture() throws {
        let rig = try Rig()
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        func open() -> AppSession {
            AppSession(model: rig.model, player: rig.player, media: SilentMedia(), sleep: SleepGuard(), defaults: defaults)
        }
        #expect(open().picture == .vinyl)
        defaults.set(true, forKey: "hidesRecord")
        #expect(open().picture == .art)
        for picture in PlayerPicture.allCases {
            open().picture = picture
            #expect(open().picture == picture)
        }
        defaults.set("nonsense", forKey: "playerPicture")
        #expect(open().picture == .art)
    }

    @Test("VIN-016: without music there is nothing to find")
    func hiddenWithoutMusic() async throws {
        let shop = try await Shop()
        let screen = shop.open(.albums)
        await screen.waitFor("Alpha, Jan")
        shop.session.browser.isNowPlaying = true
        await screen.waitFor("Nothing is playing")
        _ = try press(HiddenKeys.order, shop, screen)
        #expect(!shop.session.browser.isFilling)
    }
}
