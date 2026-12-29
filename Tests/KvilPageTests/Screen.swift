import AppKit
import KvilPlayback
import SwiftUI
import Testing

@testable import KvilUI

/// Shows a view in a window that is never on the screen and never takes the focus. Tests read it and
/// use it the way VoiceOver does, so they depend on what a user finds there, not on how it is made.
@MainActor
final class Screen {
    let window: NSWindow

    init(_ view: some View, width: CGFloat = 1200, height: CGFloat = 1600) {
        // Without this, SwiftUI describes nothing, because nobody seems to be asking.
        _ = NSApplication.shared
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApp.responds(to: set) { NSApp.perform(set, with: true as NSNumber, with: "AXEnhancedUserInterface") }
        window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
            styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: view)
        window.setContentSize(NSSize(width: width, height: height))
    }

    // MARK: - Reading

    struct Element {
        let object: AnyObject
        let role: String
        let label: String
        let value: String
        let help: String
        let isEnabled: Bool
    }

    /// Everything on the page, in the order VoiceOver meets it.
    var elements: [Element] {
        window.layoutIfNeeded()
        var found: [Element] = []
        var seen: Set<ObjectIdentifier> = []
        func add(_ child: Any, _ depth: Int) {
            guard depth < 100, let object = child as? NSObject, seen.insert(ObjectIdentifier(object)).inserted
            else { return }
            func text(_ name: String) -> String {
                let selector = NSSelectorFromString(name)
                guard object.responds(to: selector),
                    let value = object.perform(selector)?.takeUnretainedValue()
                else { return "" }
                return value as? String ?? (value as? NSNumber)?.stringValue ?? ""
            }
            let label = [text("accessibilityLabel"), text("accessibilityTitle")].first { !$0.isEmpty } ?? ""
            found.append(
                Element(
                    object: object, role: text("accessibilityRole"), label: label, value: text("accessibilityValue"),
                    help: text("accessibilityHelp"), isEnabled: (object as AnyObject).isAccessibilityEnabled?() ?? true))
            for name in ["accessibilityChildren", "accessibilityRows"] where object.responds(to: NSSelectorFromString(name)) {
                for child in object.perform(NSSelectorFromString(name))?.takeUnretainedValue() as? [Any] ?? [] {
                    add(child, depth + 1)
                }
            }
            // The rows of a list know only the older way.
            let old = NSSelectorFromString("accessibilityAttributeValue:")
            if object.responds(to: old) {
                let children = object.perform(old, with: NSAccessibility.Attribute.children.rawValue)
                for child in children?.takeUnretainedValue() as? [Any] ?? [] { add(child, depth + 1) }
            }
        }
        add(window, 0)
        return found
    }

    /// All text, labels and values on the page.
    var texts: [String] { elements.flatMap { [$0.label, $0.value] }.filter { !$0.isEmpty } }
    func shows(_ text: String) -> Bool { texts.contains(text) }
    func contains(_ part: String) -> Bool { texts.contains { $0.contains(part) } }

    func buttons(_ label: String) -> [Element] {
        elements.filter { ["AXButton", "AXCheckBox", "AXRadioButton", "AXDisclosureTriangle", "AXLink"].contains($0.role) && $0.label == label
            // Not the window's own buttons.
            && !"\(type(of: $0.object))".hasPrefix("_NSTheme") }
    }

    /// Waits until the page shows something. The page is written to the log if it never does.
    func waitFor(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        #expect(await soon { self.contains(text) }, "\(text) is not among \(texts)", sourceLocation: sourceLocation)
    }
    func waitUntilGone(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        #expect(await soon { !self.contains(text) }, "\(text) is still there", sourceLocation: sourceLocation)
    }

    func frame(_ element: Element) -> NSRect {
        window.convertFromScreen((element.object as AnyObject).accessibilityFrame?() ?? .zero)
    }

    /// What macOS would show when the pointer rests on something. SwiftUI answers for its own views.
    func tooltip(_ element: Element) -> String? {
        let frame = frame(element), point = NSPoint(x: frame.midX, y: frame.midY)
        let get = NSSelectorFromString("_dynamicToolTipManager")
        let ask = NSSelectorFromString("dynamicToolTipStringAtPoint:trackingRect:")
        typealias Ask = @convention(c) (AnyObject, Selector, NSPoint, UnsafeMutablePointer<NSRect>) -> Unmanaged<AnyObject>?
        var next = window.contentView?.superview?.hitTest(point)
        while let view = next {
            if let text = view.toolTip { return text }
            if view.responds(to: get), let manager = view.perform(get)?.takeUnretainedValue() as? NSObject,
                manager.responds(to: ask)
            {
                var area = NSRect.zero
                let answer = unsafeBitCast(manager.method(for: ask), to: Ask.self)(
                    manager, ask, view.convert(point, from: nil), &area)
                if let text = answer?.takeUnretainedValue() as? String { return text }
            }
            next = view.superview
        }
        return nil
    }

    // MARK: - Using

    /// Presses a button or switch when it is there and enabled.
    func press(_ label: String, _ number: Int = 0, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        var found: Element?
        _ = await soon {
            let buttons = self.buttons(label).filter(\.isEnabled)
            found = buttons.indices.contains(number) ? buttons[number] : nil
            return found != nil
        }
        let button = try #require(found, "No button \(label) among \(texts)", sourceLocation: sourceLocation)
        _ = button.object.accessibilityPerformPress?()
    }

    func views<V: NSView>(_ type: V.Type) -> [V] {
        func all(in view: NSView) -> [V] { ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        window.layoutIfNeeded()
        return window.contentView.map(all) ?? []
    }

    /// Lists from left to right.
    var lists: [NSTableView] {
        views(NSTableView.self).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// The row of a list with this text.
    func row(_ text: String, of list: NSTableView) -> Int? {
        (0..<list.numberOfRows).first { index in
            guard let view = list.rowView(atRow: index, makeIfNecessary: true) else { return false }
            return Self.texts(in: view).contains { $0.contains(text) }
        }
    }

    private static func texts(in object: AnyObject, _ depth: Int = 0) -> [String] {
        guard depth < 40, let object = object as? NSObject else { return [] }
        var found = ["accessibilityLabel", "accessibilityValue"].compactMap { name -> String? in
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector) else { return nil }
            return object.perform(selector)?.takeUnretainedValue() as? String
        }
        let children = (object as AnyObject).accessibilityChildren?() ?? []
        for child in children { found += texts(in: child as AnyObject, depth + 1) }
        if children.isEmpty, let view = object as? NSView {
            for child in view.subviews { found += texts(in: child, depth + 1) }
        }
        return found
    }

    func select(_ rows: [Int], in list: NSTableView) {
        list.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
    }

    /// What a double-click does.
    func open(_ row: Int, in list: NSTableView) throws {
        select([row], in: list)
        // A real double-click would start an event loop of its own, which ends the test program. So
        // the list is only told which row was clicked.
        let getter = try #require(class_getInstanceMethod(NSTableView.self, #selector(getter: NSTableView.clickedRow)))
        let answer: @convention(block) (AnyObject) -> Int = { _ in row }
        let original = method_setImplementation(getter, imp_implementationWithBlock(answer))
        defer { method_setImplementation(getter, original) }
        #expect(NSApp.sendAction(try #require(list.doubleAction), to: list.target, from: list))
    }

    /// The menu of a row, which is not opened.
    func menu(_ row: Int, in list: NSTableView) throws -> MenuReader {
        MenuReader(try #require(list.menu(for: try click(.rightMouseDown, row, list))))
    }

    func click(_ type: NSEvent.EventType, _ row: Int, _ list: NSTableView, clicks: Int = 1) throws -> NSEvent {
        let area = list.rect(ofRow: row)
        return try #require(
            NSEvent.mouseEvent(
                with: type, location: list.convert(NSPoint(x: area.midX, y: area.midY), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: clicks, pressure: 1))
    }
}

/// Waits up to 30 seconds, which only a failing test does. Reading a page takes a while, so it is done less often than `eventually`.
@MainActor
func soon(_ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(40))
    }
    return condition()
}

/// Reads a menu and chooses from it without opening it.
@MainActor
struct MenuReader {
    let menu: NSMenu

    init(_ menu: NSMenu) {
        // Without it, choosing does nothing, also when this is the first test that runs.
        _ = NSApplication.shared
        self.menu = menu
    }
    init(@ViewBuilder _ items: () -> some View) { self.init(NSHostingMenu(rootView: items())) }

    private func item(_ path: [String], in menu: NSMenu) -> (NSMenu, Int)? {
        menu.update()
        guard let index = menu.items.firstIndex(where: { $0.title == path[0] }) else { return nil }
        if path.count == 1 { return (menu, index) }
        return menu.items[index].submenu.flatMap { item(Array(path.dropFirst()), in: $0) }
    }
    /// The titles, without separators.
    func titles(_ path: String...) -> [String] {
        var menu = menu
        for title in path {
            guard let (parent, index) = item([title], in: menu), let sub = parent.items[index].submenu else { return [] }
            menu = sub
        }
        menu.update()
        return menu.items.filter { !$0.isSeparatorItem }.map(\.title)
    }
    func isOn(_ path: String...) -> Bool { item(path, in: menu).map { $0.0.items[$0.1].state == .on } ?? false }
    func isEnabled(_ path: String...) -> Bool { item(path, in: menu).map { $0.0.items[$0.1].isEnabled } ?? false }
    func choose(_ path: String..., sourceLocation: SourceLocation = #_sourceLocation) throws {
        let (menu, index) = try #require(item(path, in: menu), "No \(path) in the menu", sourceLocation: sourceLocation)
        menu.performActionForItem(at: index)
    }
}

/// Keeps the media keys and Control Center of this Mac out of the tests.
@MainActor
final class SilentMedia: MediaCenter {
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) {}
    func show(_ info: MediaInfo?) {}
    func connectSeeking(_ handle: @escaping @MainActor (Double) -> Void) {}
    func showPosition(_ position: MediaPosition?) {}
}

/// Every page needs the main thread, so tests that run at once only make each other wait, until some
/// give up. This lets one page test run at a time, also across suites.
struct OnePageAtATime: SuiteTrait, TestTrait, TestScoping {
    private actor Turn {
        private var isTaken = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func take() async {
            if isTaken { await withCheckedContinuation { waiting.append($0) } } else { isTaken = true }
        }
        /// The turn goes straight to the next one.
        func pass() { if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() } }
    }
    private static let turn = Turn()

    var isRecursive: Bool { true }
    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        // Suites and tests with several cases are asked too. Only what runs takes a turn.
        guard testCase != nil else { return try await function() }
        await Self.turn.take()
        do { try await function() } catch {
            await Self.turn.pass()
            throw error
        }
        await Self.turn.pass()
    }
}

extension Trait where Self == OnePageAtATime {
    static var onePageAtATime: Self { Self() }
}
