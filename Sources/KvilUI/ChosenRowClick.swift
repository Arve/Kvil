import AppKit
import SwiftUI

extension View {
    /// Reports a click on the row of this list that is already chosen (UI-047). A list reports only
    /// changes of the choice.
    func onChosenRowClick(_ action: @escaping () -> Void) -> some View {
        background { ChosenRowClick(action: action) }
    }
}

private struct ChosenRowClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ChosenRowClickView { ChosenRowClickView() }
    func updateNSView(_ view: ChosenRowClickView, context: Context) { view.action = action }
}

/// Lies behind the list and covers the same area. It only watches clicks, and the list still gets them.
final class ChosenRowClickView: NSView {
    var action: () -> Void = {}
    private var monitor: Any?

    override func viewWillMove(toWindow new: NSWindow?) {
        super.viewWillMove(toWindow: new)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard new != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, self.isOnChosenRow(event) { self.action() }
            }
            return event
        }
    }

    /// Runs before the list has changed its choice.
    func isOnChosenRow(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil,
            event.modifierFlags.isDisjoint(with: [.command, .shift, .control]),
            bounds.contains(convert(event.locationInWindow, from: nil)),
            let frame = window.contentView?.superview
        else { return false }
        var view = frame.hitTest(frame.convert(event.locationInWindow, from: nil))
        while let current = view {
            if let row = current as? NSTableRowView { return row.isSelected }
            view = current.superview
        }
        return false
    }
}
