import MusicaPlayback
import MusicaUI
import SwiftUI

@main
struct MusicaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var model = LibraryModel()
    @ViewState private var player = Player()

    var body: some Scene {
        WindowGroup(AppIdentity.name) {
            RootView(model: model, player: player)
        }
        .defaultSize(width: 1100, height: 720)
        .commands { PlaybackCommands(player: player) }
    }
}
