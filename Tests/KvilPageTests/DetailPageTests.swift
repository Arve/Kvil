import AVFoundation
import AppKit
import KvilNetwork
import SwiftUI
import Testing

@testable import KvilLibrary
@testable import KvilPlayback
@testable import KvilUI

@MainActor
@Suite("Less common things on the pages", .onePageAtATime)
struct DetailPageTests {
    private func key(_ code: UInt16, _ character: Int, _ window: NSWindow) throws -> NSEvent {
        let text = String(UnicodeScalar(UInt32(character))!)
        return try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    @Test("UI-011: folders open with a double-click and the arrow keys")
    func folderKeys() async throws {
        let shop = try await Shop()
        let browser = shop.session.browser
        let screen = shop.open(.folders)
        await screen.waitFor("music")
        #expect(await soon { !screen.buttons("Show subfolders").isEmpty })
        let list = screen.lists[1]
        let row = try #require(screen.row("music", of: list))
        let path = try #require(browser.tree.roots.first)
        let isOpen = browser.expandedFolders.contains(path)
        try screen.open(row, in: list)
        #expect(await soon { browser.expandedFolders.contains(path) != isOpen })
        #expect(browser.selectedFolders == [path])

        #expect(screen.window.makeFirstResponder(list))
        screen.window.sendEvent(try key(124, NSRightArrowFunctionKey, screen.window))
        #expect(await soon { browser.expandedFolders.contains(path) })
        await screen.waitFor("Gamma")
        screen.window.sendEvent(try key(123, NSLeftArrowFunctionKey, screen.window))
        #expect(await soon { !browser.expandedFolders.contains(path) })
    }

    @Test("UI-018: folders and albums on a volume that is gone are marked, and their files cannot be shown")
    func offline() async throws {
        let shop = try await Shop()
        let (rig, session) = (shop.rig, shop.session)
        let root = rig.folder.appending(path: "music")
        let hidden = rig.folder.appending(path: "away")
        try FileManager.default.moveItem(at: root, to: hidden)
        rig.model.rescan()
        #expect(await soon { rig.model.snapshot.roots.first?.isOnline == false })
        let screen = shop.open(.folders)
        await screen.waitFor("Offline")
        #expect(await soon { !screen.buttons("Show subfolders").isEmpty })
        #expect(rig.model.snapshot.trackCount == 6, "Everything is kept")
        let list = screen.lists[1]
        let menu = try screen.menu(try #require(screen.row("music", of: list)), in: list)
        #expect(!menu.isEnabled("Show in Finder"))
        #expect(session.browser.tree.roots.count == 1)
        try FileManager.default.moveItem(at: hidden, to: root)
        rig.model.rescan()
        await screen.waitUntilGone("Offline")
    }

    @Test("SRCH-014: a saved search is a tile that opens it, and has its own menu")
    func savedTile() async throws {
        let shop = try await Shop()
        let session = shop.session
        _ = try await session.model.save(nil, name: "All jazz", text: "genre:jazz")
        #expect(await soon { session.model.savedSearches.count == 1 })
        let screen = shop.open(.search)
        session.browser.showSectionPage()
        await screen.waitFor("Saved Searches")
        #expect(await soon { !screen.buttons("All jazz").isEmpty })
        #expect(screen.contains("Saved Searches") && !screen.contains("Recent Searches"))
        // The sidebar has the search too.
        try await screen.press("All jazz", screen.buttons("All jazz").count - 1)
        await screen.waitFor("Alpha")
    }

    @Test("SRCH-019: when there are more results than are shown, the page says so")
    func cut() async throws {
        let shop = try await Shop()
        var results = SearchResults()
        results.kind = .album
        results.albums = [.album(try shop.album("Alpha")), .album(try shop.album("Beta"))]
        results.counts = [.album: 5_000]
        let screen = Screen(KindResults(kind: .album, results: results, session: shop.session))
        await screen.waitFor("Only the first 2 are shown.")
        #expect(screen.contains("Alpha") && screen.contains("Beta"))
        results.counts = [.album: 2]
        let all = Screen(KindResults(kind: .album, results: results, session: shop.session))
        await all.waitFor("Alpha")
        #expect(!all.contains("Only the first"))
    }

    @Test("SRCH-015: the pictures of a search are of two different albums, also when tracks lead to them")
    func covers() async throws {
        let shop = try await Shop()
        let albums = shop.rig.model.albums
        let (alpha, beta) = (try shop.album("Alpha"), try shop.album("Beta"))
        var results = SearchResults()
        #expect(results.covers(among: albums).isEmpty)
        results.tracks = await (shop.rig.model.tracks(alpha) + shop.rig.model.tracks(beta)).map { .track($0) }
        #expect(results.covers(among: albums) == [alpha, beta])
        results.albums = [.album(beta)]
        #expect(results.covers(among: albums) == [beta, alpha])
        #expect(results.covers(among: albums, limit: 1) == [beta])
    }

    @Test("META-026: what a language is chosen for has a name")
    func languageTargets() async throws {
        let shop = try await Shop()
        let alpha = try shop.album("Alpha")
        let tracks = await shop.rig.model.tracks(alpha)
        let artist = try #require(shop.rig.model.artists.first { $0.name == "Eva" })
        let targets: [(LanguageTarget, String)] = [
            (.album(alpha), "Alpha"), (.tracks([tracks[0]]), "One 1"), (.tracks(tracks), "3 tracks"),
            (.artist(artist), "Eva"), (.folders(["/a", "/b"]), "2 folders"),
        ]
        for (target, title) in targets { #expect(target.title == title) }
        #expect(Set(targets.map(\.0.id)).count == targets.count)
        #expect(LanguageTarget.folders(["/b", "/a"]).id == LanguageTarget.folders(["/a", "/b"]).id)
        let screen = Screen(LanguagePicker(target: .artist(artist), session: shop.session), width: 360, height: 460)
        await screen.waitFor("Eva")
    }

    @Test("VIN-010: the button that turns the record over")
    func turning() async throws {
        var turns = 0
        let screen = Screen(TurnButton { turns += 1 }, width: 100, height: 100)
        try await screen.press("Turn the Record Over")
        #expect(turns == 1)
    }

    @Test("WIIM-028: without work to finish, Kvil quits at once")
    func quitting() {
        #expect(AppDelegate.beforeQuitting == nil)
        #expect(AppDelegate().applicationShouldTerminate(NSApplication.shared) == .terminateNow)
    }

    @Test("NORM-018, NORM-019: files that could not be measured, and logs that differ, are listed by name")
    func measurements() async throws {
        let rig = try Rig()
        for i in 1...2 { try rig.level("A/\(i).aiff", i == 1 ? 0 : 0.1, frames: 88_200, tags("A", i)) }
        // A steady level has no loudness, so the second file gets a tone.
        try rig.tone("B/tone.wav", [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16], 0..<88_200)
        try Data("FILE IL (LUFS) LRA (LU) MAXTP (dBTP)\ntone.wav -40.0 1.0 -30.0\ngone.wav -10.0 1.0 +1.0\n".utf8)
            .write(to: rig.file("B/B.r128x.log"))
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let model = LibraryModel(
            databaseURL: rig.folder.appending(path: "db/Measured.sqlite"),
            defaults: try #require(UserDefaults(suiteName: suite)), measuresLoudness: true)
        await model.start()
        model.addFolders([rig.folder.appending(path: "music")])
        let screen = Screen(LibraryStatusView(model: model, removedFromQueue: []) {}, height: 2_400)
        for (title, file) in [
            ("Could not be measured", "A/1.aiff"), ("Differ from an earlier log", "Log: -40.0 LUFS"),
            ("Log entries and files without a match", "gone.wav"),
        ] {
            await screen.waitFor(title)
            let isShown = await soon {
                if screen.contains(file) { return true }
                // The triangle has the title of its row, or none.
                for element in screen.elements where element.role == "AXDisclosureTriangle" && element.value != "1" {
                    _ = element.object.accessibilityPerformPress?()
                }
                return false
            }
            #expect(isShown, "\(title): \(screen.texts)")
        }
        // Last, because the start of a scan clears the message.
        model.addFolders([rig.folder.appending(path: "missing")])
        await screen.waitFor("The folder missing cannot be opened.")
    }
}
