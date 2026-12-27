import AppKit
import SwiftUI
import Testing

@testable import KvilUI

@MainActor
@Suite("Context menus of several views in one list row")
struct OwnMenuTests {
    private final class Chosen { var tile: Int? }

    @Test("REC-005: Each album in a list row has its own menu")
    func ownMenu() async throws {
        let chosen = Chosen()
        let list = List {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { tile in
                    Color.gray.frame(width: 100, height: 100)
                        .ownMenu { Button("Choose") { chosen.tile = tile } }
                }
            }
        }
        // Never shown.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: list)
        window.contentView = content

        var areas: [MenuAreaView] = []
        for _ in 0..<100 where areas.count < 3 {
            content.layoutSubtreeIfNeeded()
            areas = Self.areas(in: content)
            if areas.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        }
        areas.sort { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        try #require(areas.count == 3)
        let click = try Self.event(.rightMouseDown)
        for (tile, area) in areas.enumerated() {
            #expect(area.bounds.size == CGSize(width: 100, height: 100))
            let menu = try #require(area.menu(for: click))
            menu.update()
            chosen.tile = nil
            menu.performActionForItem(at: 0)
            #expect(chosen.tile == tile)
        }
    }

    @Test("REC-005: Only clicks for a menu are kept from the album")
    func clicks() throws {
        #expect(MenuAreaView.opensMenu(try Self.event(.rightMouseDown)))
        #expect(MenuAreaView.opensMenu(try Self.event(.leftMouseDown, .control)))
        #expect(!MenuAreaView.opensMenu(try Self.event(.leftMouseDown)))
        #expect(!MenuAreaView.opensMenu(try Self.event(.mouseMoved)))
        #expect(!MenuAreaView.opensMenu(nil))
    }

    private static func areas(in view: NSView) -> [MenuAreaView] {
        (view as? MenuAreaView).map { [$0] } ?? view.subviews.flatMap(areas)
    }

    private static func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
