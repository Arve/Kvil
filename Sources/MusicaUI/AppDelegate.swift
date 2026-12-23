import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    /// UI-020. Must be set before the first window opens.
    public func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// The app stays running without a window, as KEY-003 and SRV-001 need.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
