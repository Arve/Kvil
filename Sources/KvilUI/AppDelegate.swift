import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    /// UI-020. Must be set before the first window opens.
    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        // Kvil has its own full screen command, so macOS should not add a second one (KEY-006). macOS
        // 27 adds it anyway, when the View menu is opened for the first time, so it is hidden as well.
        NotificationCenter.default.addObserver(
            self, selector: #selector(menuItemAdded), name: NSMenu.didAddItemNotification, object: nil)
        // Tooltips come after 0.5 seconds, not 1.5 (UI-049). Only in Kvil, and a choice that the user
        // has made for macOS counts more. Apple does not document this one.
        UserDefaults.standard.register(defaults: [
            "NSFullScreenMenuItemEverywhere": false, "NSInitialToolTipDelay": 500,
        ])
    }

    @objc private func menuItemAdded(_ notification: Notification) {
        // Kvil's own item does not use this action directly.
        guard let menu = notification.object as? NSMenu,
            let index = notification.userInfo?["NSMenuItemIndex"] as? Int,
            let item = menu.item(at: index), item.action == #selector(NSWindow.toggleFullScreen(_:))
        else { return }
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true  // Globe-F goes on working.
    }

    /// Work to finish before the app quits, such as stopping a WiiM (WIIM-028).
    @MainActor static var beforeQuitting: (@MainActor () async -> Void)?

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let work = Self.beforeQuitting else { return .terminateNow }
        Self.beforeQuitting = nil
        var hasReplied = false
        func reply() {
            guard !hasReplied else { return }
            hasReplied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task {
            await work()
            reply()
        }
        // A device that does not answer must not hold up quitting.
        Task {
            try? await Task.sleep(for: .seconds(2))
            reply()
        }
        return .terminateLater
    }

    /// The app stays running without a window, as KEY-003 and SRV-001 need.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
