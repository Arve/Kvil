import KvilPlayback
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
                    picture(entry.album, track)
                        .overlay(alignment: .bottomTrailing) {
                            if player.isWaitingToTurn { TurnButton { player.turnOver() } }
                        }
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
            HStack {
                if player.queue.current != nil {
                    Button(
                        session.showsRecord ? "Show Album Art" : "Show Record",
                        systemImage: session.showsRecord ? "photo" : "opticaldisc"
                    ) { session.showsRecord.toggle() }
                    .help(session.showsRecord ? "Show the album art" : "Show the vinyl record")
                }
                Button("Close Full Window Player", systemImage: "chevron.down") {
                    session.browser.isNowPlaying = false
                }
                .help("Back to browsing")
            }
            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
            .controlSize(.large).padding()
        }
        // The backdrop is always dark, whatever the system uses.
        .environment(\.colorScheme, .dark)
        .toolbar(removing: .title)
        .onAppear { session.setTitleBar(isClear: true) }
        .onDisappear { session.setTitleBar(isClear: false) }
    }

    @ViewBuilder private func picture(_ album: PlayableAlbum, _ track: PlayableTrack) -> some View {
        if session.showsRecord {
            RecordView(album: album, track: track.id, session: session)
        } else {
            CoverView(album, .large, model: session.model)
                .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        }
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
