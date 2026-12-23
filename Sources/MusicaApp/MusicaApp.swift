import MusicaUI
import SwiftUI

@main
struct MusicaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var model = LibraryModel()

    var body: some Scene {
        WindowGroup(AppIdentity.name) {
            RootView(model: model)
        }
        .defaultSize(width: 1100, height: 720)
    }
}
