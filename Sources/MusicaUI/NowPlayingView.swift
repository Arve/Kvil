import MusicaPlayback
import SwiftUI

/// Fills the window (UI-008): the cover, and large controls beside it (UI-027).
struct NowPlayingView: View {
    let session: AppSession
    private var player: Player { session.player }

    var body: some View {
        ZStack {
            if let entry = player.queue.current, let track = player.queue.currentTrack {
                CoverBackdrop(album: entry.album, model: session.model)
                HStack(spacing: 48) {
                    CoverView(entry.album, .large, model: session.model)
                        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
                        .frame(maxWidth: 900, maxHeight: 900)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    details(entry.album, track)
                        .frame(maxWidth: 560, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 48).padding(.vertical, 32)
            } else {
                Color.black.ignoresSafeArea()
                ContentUnavailableView("Nothing is playing", systemImage: "opticaldisc")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            Button("Close Full Window Player", systemImage: "chevron.down") {
                session.browser.isNowPlaying = false
            }
            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            .controlSize(.large).padding().help("Back to browsing")
        }
        // The backdrop is always dark, whatever the system uses.
        .environment(\.colorScheme, .dark)
        .toolbar(removing: .title)
        .onAppear { session.setTitleBar(isClear: true) }
        .onDisappear { session.setTitleBar(isClear: false) }
    }

    private func details(_ album: PlayableAlbum, _ track: PlayableTrack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(track.title).font(.system(size: 34, weight: .bold)).lineLimit(3)
                .minimumScaleFactor(0.7)
            Text(track.artist ?? album.artist ?? "").font(.title).lineLimit(2)
            Button(album.title) { session.browser.showAlbum(album.id) }
                .buttonStyle(.plain).font(.title2).foregroundStyle(.secondary).lineLimit(2)
                .help("Show the album")
            LargeControls(player: player).padding(.top, 20)
            HStack(spacing: 20) {
                OutputMenu(player: player)
                if let next = player.queue.upcoming.first {
                    Text("Next: \(next.album.title)").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.top, 14)
            NoticeRow(player: player).padding(.top, 8)
        }
    }
}
