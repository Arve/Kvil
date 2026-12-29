import AppKit
import KvilLibrary
import KvilPlayback
import SwiftUI
import Testing

@testable import KvilUI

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
        session.showsRecord = false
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
        try await screen.press("Show Record")
        #expect(session.showsRecord)
        try await screen.press("Show Album Art")
        #expect(!session.showsRecord)
        try await screen.press("Close Full Window Player")
        #expect(!session.browser.isNowPlaying)
        #expect(await soon { !screen.window.titlebarAppearsTransparent })
    }

    @Test("UI-008: without music the full window player says so")
    func nothing() async throws {
        let shop = try await Shop()
        let screen = Screen(NowPlayingView(session: shop.session))
        await screen.waitFor("Nothing is playing")
        #expect(screen.buttons("Show Record").isEmpty)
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

    @Test("VIN-013: the record is drawn for the playing side")
    func record() async throws {
        let shop = try await playing("Alpha")
        let entry = try #require(shop.rig.player.queue.current)
        let track = try #require(shop.rig.player.queue.currentTrack)
        let screen = Screen(RecordView(album: entry.album, track: track.id, session: shop.session), width: 400, height: 400)
        #expect(await soon { screen.views(NSView.self).contains { "\(type(of: $0))".contains("VinylDisplay") } })
    }
}
