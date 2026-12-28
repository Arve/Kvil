import AppKit
import SwiftUI
import Testing

@testable import KvilUI

@MainActor
@Suite("Clicks on the chosen row of a list")
struct ChosenRowClickTests {
    private struct Sidebar: View {
        var body: some View {
            HStack(spacing: 0) {
                List(selection: .constant(Optional(1))) {
                    ForEach(0..<3, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                .onChosenRowClick {}
                .frame(width: 200)
                List(selection: .constant(Optional(1))) {
                    ForEach(0..<3, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                .frame(width: 200)
            }
        }
    }

    @Test("UI-047: Only a plain click on the chosen row of this list counts")
    func clicks() async throws {
        // Never shown.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: Sidebar())
        window.contentView = content

        var tables: [NSTableView] = []
        for _ in 0..<100 where tables.count < 2 || tables.contains(where: { $0.selectedRow != 1 }) {
            content.layoutSubtreeIfNeeded()
            tables = Self.all(NSTableView.self, in: content)
            try await Task.sleep(for: .milliseconds(20))
        }
        tables.sort { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        try #require(tables.count == 2 && tables.allSatisfy { $0.numberOfRows == 3 && $0.selectedRow == 1 })
        let clicks = try #require(Self.all(ChosenRowClickView.self, in: content).first)

        func counts(_ row: Int, of table: NSTableView, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            let area = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
            let event = try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: point, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            return clicks.isOnChosenRow(event)
        }
        #expect(try counts(1, of: tables[0]))
        #expect(try !counts(0, of: tables[0]))
        #expect(try !counts(2, of: tables[0]))
        #expect(try !counts(1, of: tables[0], .command))
        #expect(try !counts(1, of: tables[0], .control))
        #expect(try !counts(1, of: tables[1]))
    }

    private static func all<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }
}
