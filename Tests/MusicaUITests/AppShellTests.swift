import AppKit
import Testing

@testable import MusicaUI

@MainActor
struct AppShellTests {
    @Test("TECH-010: the application is named Musica")
    func name() {
        #expect(AppIdentity.name == "Musica")
    }

    @Test("KEY-003, SRV-001: closing the last window does not quit the app")
    func staysRunningWithoutWindows() {
        let delegate = AppDelegate()
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
    }
}
