import MusicaUI
import SwiftUI

@main
struct MusicaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var session = AppSession()

    var body: some Scene {
        WindowGroup(AppIdentity.name) {
            RootView(session: session)
        }
        .defaultSize(width: 1100, height: 720)
        .commands { PlaybackCommands(session: session) }

        Settings { SettingsView(session: session) }
    }
}
