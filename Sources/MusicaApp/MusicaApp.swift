import MusicaUI
import SwiftUI

@main
struct MusicaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(AppIdentity.name) {
            RootView()
        }
        .defaultSize(width: 1100, height: 720)
    }
}
