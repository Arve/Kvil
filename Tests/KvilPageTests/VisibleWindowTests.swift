import AppKit
import KvilNetwork
import SwiftUI
import Testing


@testable import KvilLibrary
@testable import KvilUI

/// Sheets and suggestions exist only with a window on the screen. These tests put one there, so they run only when asked for: `KVIL_SCREEN_TESTS=1`, with the screen unlocked.
@MainActor
@Suite(
    "Windows on the screen", .onePageAtATime,
    .enabled(if: ProcessInfo.processInfo.environment["KVIL_SCREEN_TESTS"] == "1"))
struct VisibleWindowTests {
    private func show(_ screen: Screen) throws {
        NSApp.setActivationPolicy(.accessory)
        let area = try #require(NSScreen.main).visibleFrame
        screen.window.setFrameOrigin(NSPoint(x: area.minX + 40, y: area.minY + 40))
        screen.window.level = .floating
        screen.window.orderFrontRegardless()
    }
    private func hide(_ screen: Screen) {
        if let sheet = screen.window.attachedSheet { screen.window.endSheet(sheet) }
        screen.window.orderOut(nil)
    }
    /// The buttons of the sheet, whether AppKit or SwiftUI made it.
    private func press(_ title: String, in window: NSWindow) async throws {
        var sheet: NSWindow?
        #expect(await soon {
            sheet = window.attachedSheet
            return sheet.map { self.buttons($0).contains { $0.title == title } } == true
        }, "No \(title) in \(window.attachedSheet.map { buttons($0).map(\.title) } ?? ["no sheet"])")
        let button = try #require(sheet?.firstButton(title))
        button.performClick(nil)
    }
    private func buttons(_ window: NSWindow) -> [NSButton] { window.allButtons }

    @Test("SRV-003: each device is asked about in turn, and a question can be withdrawn")
    func sharing() async throws {
        let screen = Screen(Color.clear, width: 500, height: 300)
        try show(screen)
        defer { hide(screen) }
        let prompt = SharingPrompt()
        var answers: [String] = []
        func ask(_ id: String?) { prompt.show(id.map { DeviceQuestion(id: $0, name: "Device \($0)") }) { answers.append("\($0) \($1)") } }
        ask("a")
        #expect(screen.window.attachedSheet == nil, "It waits for a window")
        prompt.window = screen.window
        ask("a")
        try await press("Allow", in: screen.window)
        #expect(await soon { answers == ["a true"] })
        ask("b")
        try await press("Don’t Allow", in: screen.window)
        #expect(await soon { answers == ["a true", "b false"] })
        ask("c")
        #expect(await soon { screen.window.attachedSheet != nil })
        ask(nil)
        #expect(await soon { screen.window.attachedSheet == nil })
        #expect(answers.count == 2, "Taking a question away is no answer")
    }

    @Test("META-024: Kvil asks before it searches for album art the first time")
    func albumArt() async throws {
        let shop = try await Shop()
        let screen = Screen(Color.clear, width: 500, height: 300)
        try show(screen)
        defer { hide(screen) }
        let finder = AlbumArtFinder(model: shop.rig.model, search: { _ in .nothing }, defaults: nil)
        #expect(await finder.ask() == false, "Without a window nobody can be asked")
        finder.window = screen.window
        for isYes in [false, true] {
            async let answer = finder.ask()
            #expect(await soon { screen.window.attachedSheet != nil })
            let sheet = try #require(screen.window.attachedSheet)
            let titles = AlbumArtFinder.question().buttons.map(\.title)
            let button = try #require(sheet.firstButton(isYes ? titles[0] : titles[1]))
            button.performClick(nil)
            #expect(await answer == isYes)
            #expect(await soon { screen.window.attachedSheet == nil })
        }
    }

    @Test("SRCH-014, META-002, META-026: the sheets open for what was chosen, and close again")
    func sheets() async throws {
        let shop = try await Shop()
        let session = shop.session
        try await session.model.save(nil, name: "All jazz", text: "genre:jazz")
        #expect(await soon { session.model.savedSearches.count == 1 })
        let saved = try #require(session.model.savedSearches.first)
        let screen = shop.open(.home)
        try show(screen)
        defer { hide(screen) }
        func isOpen(_ wanted: Bool) async -> Bool { await soon { (screen.window.attachedSheet != nil) == wanted } }

        session.searchEditor = SearchEditor(saved)
        #expect(await isOpen(true))
        session.searchEditor = nil
        #expect(await isOpen(false))
        session.languageTarget = .album(try shop.album("Alpha"))
        #expect(await isOpen(true))
        session.languageTarget = nil
        #expect(await isOpen(false))

        session.searchToDelete = saved
        try await press("Cancel", in: screen.window)
        #expect(await isOpen(false))
        #expect(await soon { session.searchToDelete == nil } && session.model.savedSearches.count == 1)
        session.searchToDelete = saved
        try await press("Delete", in: screen.window)
        #expect(await soon { session.model.savedSearches.isEmpty })
        #expect(await isOpen(false))
    }

    @Test("SRCH-009: the search field shows the best matches while typing")
    func suggestions() async throws {
        let shop = try await Shop()
        let session = shop.session
        let screen = shop.open(.home)
        try show(screen)
        defer {
            session.browser.isSearching = false
            hide(screen)
        }
        let before = Set(NSApp.windows.map(\.windowNumber))
        func list() -> NSWindow? { NSApp.windows.first { $0.isVisible && !before.contains($0.windowNumber) } }
        session.browser.isSearching = true
        try await Task.sleep(for: .milliseconds(500))
        #expect(list() == nil, "Nothing to suggest yet")
        session.browser.searchText = "gamma"
        #expect(await soon { list() != nil })
    }
}

extension NSWindow {
    fileprivate var allButtons: [NSButton] {
        func all(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return contentView.map(all) ?? []
    }
    fileprivate func firstButton(_ title: String) -> NSButton? { allButtons.first { $0.title == title } }
}
