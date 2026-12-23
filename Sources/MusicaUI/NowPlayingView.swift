import MusicaPlayback
import SwiftUI

/// Fills the window (UI-008).
struct NowPlayingView: View {
    let session: AppSession
    private var player: Player { session.player }

    var body: some View {
        VStack(spacing: 24) {
            if let entry = player.queue.current, let track = player.queue.currentTrack {
                CoverView(
                    album: entry.album.id, title: entry.album.title,
                    artist: entry.album.artist ?? "", size: .large, model: session.model
                )
                .shadow(radius: 20)
                .frame(maxWidth: 900, maxHeight: 900)
                VStack(spacing: 6) {
                    Text(track.title).font(.largeTitle).lineLimit(2)
                    Text(track.artist ?? entry.album.artist ?? "").font(.title2)
                    Text(entry.album.title).font(.title3).foregroundStyle(.secondary)
                    if let next = player.queue.upcoming.first {
                        Text("Next: \(next.album.title)").foregroundStyle(.secondary).padding(.top, 4)
                    }
                }
                .multilineTextAlignment(.center)
            } else {
                ContentUnavailableView("Nothing is playing", systemImage: "opticaldisc")
            }
            NoticeRow(player: player)
            HStack(spacing: 24) {
                TransportButtons(player: player).font(.title)
                OutputMenu(player: player)
                VolumeSlider(player: player)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            Button("Close Now Playing", systemImage: "chevron.down") {
                session.browser.isNowPlaying = false
            }
            .labelStyle(.iconOnly).padding().help("Back to browsing")
        }
        .background(.background)
    }
}
