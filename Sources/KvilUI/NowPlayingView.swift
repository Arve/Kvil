import KvilLibrary
import KvilPlayback
import SwiftUI

/// Fills the window (UI-008): the cover, and large controls beside it (UI-027).
struct NowPlayingView: View {
    let session: AppSession
    private var player: Player { session.player }
    /// Year and format, which the queue does not know.
    @ViewState private var facts = ""

    private struct Reload: Equatable {
        var album: Int64?
        var track: Int64?
        var revision: Int
    }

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
                        offersRecord ? "Show Record" : "Show Album Art",
                        systemImage: offersRecord ? "opticaldisc" : "photo"
                    ) {
                        // Out of the hidden picture, back to what was there.
                        if session.browser.isFlying { session.browser.isFlying = false } else { session.showsRecord.toggle() }
                    }
                    .help(offersRecord ? "Show the vinyl record" : "Show the album art")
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
        .task(id: Reload(
            album: player.queue.current?.album.id, track: player.queue.currentTrack?.id,
            revision: session.model.revision)
        ) {
            guard let album = player.queue.current?.album.id, let id = player.queue.currentTrack?.id else { return }
            let track = await session.model.allTracks(album).first { $0.id == id }
            guard !Task.isCancelled else { return }
            facts = PlaybackText.details(session.model.albums.first { $0.id == album }, playing: track)
        }
        .onAppear { session.setTitleBar(isClear: true) }
        .onDisappear { session.setTitleBar(isClear: false) }
    }

    /// What the button leads to.
    private var offersRecord: Bool { session.showsRecord == session.browser.isFlying }

    @ViewBuilder private func picture(_ album: PlayableAlbum, _ track: PlayableTrack) -> some View {
        if session.browser.isFlying {
            FlightView(album: album, session: session)
        } else if session.showsRecord {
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
            if !facts.isEmpty { Text(facts).font(.title3).foregroundStyle(.secondary).lineLimit(1) }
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
