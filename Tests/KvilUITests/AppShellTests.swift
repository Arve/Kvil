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

    @Test("UI-049: tooltips appear after half a second, in Kvil only")
    func tooltipDelay() {
        AppDelegate().applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        let key = "NSInitialToolTipDelay"
        // Registered means that it is not written anywhere, and gives way to what the user has chosen.
        #expect(UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)[key] as? Int == 500)
        let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        #expect(own?[key] == nil)
    }
}
