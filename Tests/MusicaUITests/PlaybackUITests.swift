import AppKit
import MusicaLibrary
import Testing

@testable import MusicaUI

@MainActor
struct PlaybackUITests {
    @Test("UI-020: windows do not use tabs")
    func noTabs() {
        NSWindow.allowsAutomaticWindowTabbing = true
        AppDelegate().applicationWillFinishLaunching(
            Notification(name: NSApplication.willFinishLaunchingNotification))
        #expect(!NSWindow.allowsAutomaticWindowTabbing)
    }

    @Test("Durations are shown in minutes and seconds")
    func duration() {
        #expect(PlaybackText.duration(59.6) == "1:00")
        #expect(PlaybackText.duration(3_605) == "60:05")
        #expect(PlaybackText.duration(nil) == "")
    }
}
