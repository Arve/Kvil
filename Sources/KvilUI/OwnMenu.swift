import AppKit
import SwiftUI

extension View {
    /// For several views in one row of a list, where `contextMenu` does not work: a list opens the menu
    /// of the first view in the row, wherever the click is (REC-005). Works only in a list.
    func ownMenu(@ViewBuilder _ items: () -> some View) -> some View {
        let items = items()
        return overlay { MenuArea(items: items) }
    }
}

private struct MenuArea<Items: View>: NSViewRepresentable {
    let items: Items

    func makeNSView(context: Context) -> MenuAreaView { MenuAreaView() }

    func updateNSView(_ view: MenuAreaView, context: Context) {
        let items = items
        view.makeMenu = { NSHostingMenu(rootView: items) }
    }
}

/// Lets all but clicks for the menu through to what is below.
final class MenuAreaView: NSView {
    var makeMenu: () -> NSMenu? = { nil }

    static func opensMenu(_ event: NSEvent?) -> Bool {
        switch event?.type {
        case .rightMouseDown: true
        case .leftMouseDown: event?.modifierFlags.contains(.control) == true
        default: false
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        Self.opensMenu(NSApp?.currentEvent) ? super.hitTest(point) : nil
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
}
