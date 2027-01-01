import AppKit
import KvilLibrary
import KvilPlayback
import SwiftUI
import Testing

@testable import KvilUI

@MainActor
@Suite("Pages for organising", .onePageAtATime)
struct OrganisingPageTests {
    @Test("UI-011, UI-016: folders open and close, and show what is in them")
    func folders() async throws {
        let shop = try await Shop()
        let browser = shop.session.browser
        let screen = shop.open(.folders)
        await screen.waitFor("6 tracks, 2 albums, 1 single")
        await screen.waitFor("music")
        try await screen.press("Show subfolders")
        for name in ["Alpha", "Beta", "Gamma"] { await screen.waitFor(name) }
        let list = screen.lists[1]
        screen.select([try #require(screen.row("Alpha", of: list))], in: list)
        #expect(await soon { browser.selectedFolders.count == 1 })
        await screen.waitFor("One 2")
        #expect(screen.shows("3 tracks"))
        let tracks = try #require(screen.lists.last)
        #expect(try screen.menu(try #require(screen.row("One 2", of: tracks)), in: tracks).titles().first == "Edit Info…")
        try screen.open(try #require(screen.row("One 2", of: tracks)), in: tracks)
        #expect(await soon { shop.rig.player.queue.currentTrack?.title == "One 2" })
    }

    @Test("UI-012, UI-015: the menu of folders groups them, and asks when more folders are included")
    func grouping() async throws {
        let shop = try await Shop()
        let browser = shop.session.browser
        let screen = shop.open(.folders)
        await screen.waitFor("music")
        try await screen.press("Show subfolders")
        await screen.waitFor("Beta")
        let list = screen.lists[1]
        let menu = try screen.menu(try #require(screen.row("Beta", of: list)), in: list)
        #expect(menu.titles().contains("Find Missing Album Art") && menu.titles().contains("Show in Finder"))
        let folders = Set(["Alpha", "Beta"].map { shop.rig.folder.appending(path: "music/\($0)").path })
        shop.session.group(folders, as: .sameAlbum)
        #expect(browser.groupingRequest == nil)
        #expect(await soon { shop.rig.model.albums.count == 2 })
        #expect(await soon { browser.tree.nodes[folders.first!]?.mark != nil })
        shop.session.group([shop.rig.folder.appending(path: "music").path], as: .compilation)
        #expect(browser.groupingRequest?.included.count == 3)
        browser.groupingRequest = nil
        shop.session.group(folders, as: nil)
        #expect(await soon { shop.rig.model.albums.count == 3 })
    }

    @Test("UI-011: several folders, and folders without music of their own")
    func below() async throws {
        let shop = try await Shop()
        let screen = shop.open(.folders)
        let music = shop.rig.folder.appending(path: "music").path
        await screen.waitFor("music")
        shop.session.browser.choose(folderRows: [music])
        #expect(await soon { !screen.buttons("Alpha, Jan").isEmpty && !screen.buttons("Gamma, Eva").isEmpty })
        shop.session.browser.choose(folderRows: [music + "/Alpha", music + "/Beta"])
        await screen.waitFor("2 folders")
        await screen.waitFor("Two 1")
        shop.session.browser.choose(folderRows: [Browser.overviewRow])
        await screen.waitFor("6 tracks, 2 albums, 1 single")
        #expect(!screen.buttons("Remove").isEmpty)
    }

    @Test("META-032: Edit Info has a tempo for one track, and the playing picture follows the choice")
    func tempo() async throws {
        let shop = try await Shop()
        let (session, model) = (shop.session, shop.rig.model)
        await session.editInfo(try shop.album("Gamma"))
        let editor = try #require(session.editor)
        let screen = Screen(InfoEditorView(editor: editor, session: session), width: 600, height: 1_400)
        await screen.waitFor("Tempo (BPM)")
        #expect(screen.buttons("Use Measured").first?.isEnabled == false)
        editor.tempo?.text = "9000"
        await screen.waitFor("Use a number from 20 to 400")
        #expect(screen.buttons("Save").first?.isEnabled == false)
        editor.tempo?.text = "82,5"
        try await screen.press("Save")
        #expect(session.editor == nil)
        #expect(await soon { model.tempoRevision == 1 })
        await session.editInfo(try shop.album("Gamma"))
        #expect(session.editor?.tempo?.stored.chosen == 82.5)
        await session.editInfo(try shop.album("Alpha"))
        #expect(session.editor != nil && session.editor?.tempo == nil)
        session.editor = nil
    }

    @Test("META-002: Edit Info corrects the library, and leaves the files as they are")
    func editing() async throws {
        let shop = try await Shop()
        let file = shop.rig.folder.appending(path: "music/Gamma/1.aiff")
        let data = try Data(contentsOf: file)
        await shop.session.editInfo(try shop.album("Gamma"))
        let editor = try #require(shop.session.editor)
        let screen = Screen(InfoEditorView(editor: editor, session: shop.session), width: 600, height: 1_400)
        await screen.waitFor("Corrections are kept in Kvil. Your files are not changed.")
        for label in ["Title", "Artist", "Album artist", "Release year"] { await screen.waitFor(label) }
        #expect(screen.buttons("Save").first?.isEnabled == false)
        editor.setText("19", .releaseYear)
        await screen.waitFor("Use a year with four digits")
        #expect(screen.buttons("Save").first?.isEnabled == false)
        editor.setText("1999", .releaseYear)
        editor.setText("Four", .title)
        await screen.waitFor("Tag: Three")
        try await screen.press("Save")
        #expect(shop.session.editor == nil)
        #expect(await soon { (try? shop.album("Gamma").year) == "1999" })
        #expect(try Data(contentsOf: file) == data)

        await shop.session.editInfo(try shop.album("Gamma"))
        let second = try #require(shop.session.editor)
        let again = Screen(InfoEditorView(editor: second, session: shop.session), width: 600, height: 1_400)
        await again.waitFor("Tag: Three")
        try await again.press("Use All Tags")
        await again.waitUntilGone("Tag: Three")
        try await again.press("Save")
        #expect(await soon { (try? shop.album("Gamma").year) == .some(nil) })
        await shop.session.editInfo(try shop.album("Alpha"))
        let several = Screen(
            InfoEditorView(editor: try #require(shop.session.editor), session: shop.session), width: 600, height: 1_400)
        await several.waitFor("3 tracks")
        try await several.press("Clear")
        #expect(several.buttons("Save").first?.isEnabled == true)
        try await several.press("Cancel")
        #expect(shop.session.editor == nil)
    }

    @Test("META-026: the list of languages finds, adds and cancels")
    func languages() async throws {
        let shop = try await Shop()
        let session = shop.session
        let target = LanguageTarget.album(try shop.album("Alpha"))
        session.languageTarget = target
        let screen = Screen(LanguagePicker(target: target, session: session), width: 360, height: 460)
        await screen.waitFor("Alpha")
        #expect(screen.buttons("Add").first?.isEnabled == false)
        let list = try #require(screen.lists.first)
        screen.select([0], in: list)
        try await screen.press("Add")
        #expect(session.languageTarget == nil)
        #expect(await soon { (try? shop.album("Alpha").allLanguages.isEmpty) == false })
        session.languageTarget = target
        try await screen.press("Cancel")
        #expect(session.languageTarget == nil)
    }
}
