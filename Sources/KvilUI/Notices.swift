import AppKit
import UserNotifications

/// Notifications from macOS. Pretended in tests, because the real ones need an app and show on the screen.
@MainActor
protocol NoticeCenter: AnyObject {
    func permission() async -> NoticePermission
    /// macOS asks the user, but only the first time.
    func askForPermission() async
    /// Takes the place of an earlier one. Does nothing without permission.
    func show(_ title: String, _ text: String)
    func remove()
}

enum NoticePermission { case notAsked, allowed, refused }

/// Shows one notification at a time. A click on it opens Kvil.
@MainActor
final class SystemNotices: NSObject, NoticeCenter, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var wanted: String?

    override init() {
        super.init()
        center.delegate = self
        // From the last time, if Kvil ended without taking it away.
        center.removeAllDeliveredNotifications()
    }

    func permission() async -> NoticePermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .refused
        default: .allowed
        }
    }

    func askForPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    func show(_ title: String, _ text: String) {
        remove()
        let id = UUID().uuidString
        wanted = id
        Task {
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) = (title, text, .default)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            // It may have been answered in the meantime.
            if wanted != id { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        }
    }

    func remove() {
        guard let id = wanted else { return }
        wanted = nil
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Without this, macOS shows nothing while Kvil is in front, also when it has no window.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await Self.openKvil()
    }

    /// The same as a click in the Dock, so a window opens if there is none.
    private static func openKvil() async {
        _ = try? await NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
    }
}
