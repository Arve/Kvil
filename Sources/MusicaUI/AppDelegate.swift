import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    /// UI-020. Must be set before the first window opens.
    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        // Musica has its own full screen command, so macOS should not add a second one (KEY-006).
        UserDefaults.standard.register(defaults: ["NSFullScreenMenuItemEverywhere": false])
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
