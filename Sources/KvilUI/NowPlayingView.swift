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
            if session.browser.isFilling, let entry = player.queue.current, let track = player.queue.currentTrack {
                filled(entry.album, track)
            } else if let entry = player.queue.current, let track = player.queue.currentTrack {
                CoverBackdrop(album: entry.album, model: session.model)
                HStack(spacing: 48) {
                    picture(entry.album, track)
                        .overlay(alignment: .bottomTrailing) { turnButton }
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
            if !isFilled { buttons }
        }
        // The backdrop is always dark, whatever the system uses.
        .environment(\.colorScheme, .dark)
        .toolbar(removing: .title)
        .toolbarVisibility(isFilled ? .hidden : .automatic, for: .windowToolbar)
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

    private var isFilled: Bool { session.browser.isFilling && player.queue.current != nil }

    private var buttons: some View {
        HStack {
            if player.queue.current != nil { PictureButtons(session: session) }
            Button("Close Full Window Player", systemImage: "chevron.down") {
                session.browser.isNowPlaying = false
            }
            .help("Back to browsing")
        }
        .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
        .controlSize(.large).padding()
    }

    @ViewBuilder private var turnButton: some View {
        if player.isWaitingToTurn { TurnButton { player.turnOver() } }
    }

    /// The picture alone (VIN-016). A landscape has no edges, and the record and the cover have some air.
    private func filled(_ album: PlayableAlbum, _ track: PlayableTrack) -> some View {
        ZStack {
            switch session.picture {
            case .synthwave, .aurora:
                SceneryView(album: album, isAurora: session.picture == .aurora, session: session, isFilling: true)
            case .art, .vinyl:
                CoverBackdrop(album: album, model: session.model)
                picture(album, track).padding(40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) { turnButton.padding(40) }
        .ignoresSafeArea()
    }

    @ViewBuilder private func picture(_ album: PlayableAlbum, _ track: PlayableTrack) -> some View {
        switch session.picture {
        case .synthwave, .aurora:
            SceneryView(album: album, isAurora: session.picture == .aurora, session: session)
        case .vinyl: RecordView(album: album, track: track.id, session: session)
        case .art:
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
