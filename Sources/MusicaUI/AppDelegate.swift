import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app stays running without a window, as KEY-003 and SRV-001 need.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
