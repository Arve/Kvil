import AppKit
import Testing

@testable import KvilUI

@MainActor
struct AppShellTests {
    @Test("TECH-010: the application is named Kvil")
    func name() {
        #expect(AppIdentity.name == "Kvil")
    }

    @Test("KEY-003, SRV-001: closing the last window does not quit the app")
    func staysRunningWithoutWindows() {
        let delegate = AppDelegate()
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
    }
}
