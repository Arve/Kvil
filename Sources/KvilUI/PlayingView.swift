import KvilLibrary
import KvilPlayback
import SwiftUI

/// The playing album and the queued ones after it, as one page (UI-038).
struct PlayingView: View {
    let session: AppSession
    /// By album, then by track.
    @ViewState private var tracks: [Int64: [Int64: LibraryTrack]] = [:]
    @ViewState private var selection: Set<Row> = []
    @ViewState private var width: CGFloat = 0

    private var model: LibraryModel { session.model }
    private var player: Player { session.player }

    /// An album can be in the queue more than once, so tracks alone do not tell rows apart.
    struct Row: Hashable {
        var entry: Int
        var index: Int
    }

    var body: some View {
        let entries = player.queue.entries
        Group {
            if entries.isEmpty {
                ContentUnavailableView("Nothing is playing", systemImage: "opticaldisc")
            } else {
                page(entries)
            }
        }
        .navigationTitle("Now Playing")
        .task(id: Reload(albums: entries.map(\.album.id), revision: model.revision)) {
            var found: [Int64: [Int64: LibraryTrack]] = [:]
            for id in Set(entries.map(\.album.id)) {
                found[id] = Dictionary(
                    await model.allTracks(id).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
            if !Task.isCancelled { tracks = found }
        }
    }

    private struct Reload: Equatable {
        var albums: [Int64]
        var revision: Int
    }

    private func page(_ entries: [PlaybackQueue.Entry]) -> some View {
        ScrollViewReader { scroll in
            List(selection: $selection) {
                ForEach(entries) { entry in
                    let isCurrent = entry.id == player.queue.current?.id
                    Group {
                        if isCurrent, let album = model.albums.first(where: { $0.id == entry.album.id }) {
                            AlbumHeader(
                                album: album, session: session, formats: formats(entry),
                                hasTracks: tracks[album.id]?.isEmpty == false, width: width, isNowPlaying: true
                            )
                            .padding(.vertical, 20)
                        } else if isCurrent {
                            header(entry, isCurrent: true).padding(.vertical, 20)
                        } else {
                            VStack(spacing: 28) {
                                Divider()
                                header(entry, isCurrent: false)
                            }
                            .padding(.top, 28).padding(.bottom, 16)
                        }
                    }
                    .id(entry.id)
                    .listRowInsets(Self.insets)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                    rows(entry, isCurrent: isCurrent)
                }
            }
            .listStyle(.plain)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contextMenu(forSelectionType: Row.self) { picked in
                TrackCommands(tracks: picked.compactMap { track($0, entries) }, session: session)
            } primaryAction: { picked in
                // Queued albums wait for their turn (QUE-003).
                if let row = picked.first, let current = player.queue.current, row.entry == current.id {
                    player.play(current.album, at: row.index)
                }
            }
            // The page moves on together with the music.
            .onChange(of: player.queue.current?.id) { _, id in
                // Afterwards, because the list is still taking out the album that ended.
                Task {
                    selection = []
                    if let id { scroll.scrollTo(id, anchor: .top) }
                }
            }
        }
    }

    /// Every row is there from the start. The library fills in the rest a moment later.
    private func rows(_ entry: PlaybackQueue.Entry, isCurrent: Bool) -> some View {
        ForEach(entry.album.tracks.indices.map { Row(entry: entry.id, index: $0) }, id: \.self) { row in
            let playable = entry.album.tracks[row.index]
            VStack(spacing: 0) {
                if let track = tracks[entry.album.id]?[playable.id] {
                    TrackRow(
                        track: track, albumArtist: entry.album.artist,
                        isCurrent: isCurrent && row.index == player.queue.trackIndex,
                        showsFormat: formats(entry).count > 1, session: session)
                } else {
                    HStack {
                        Text(playable.title).padding(.leading, 48)
                        Spacer()
                        Text(PlaybackText.duration(playable.duration)).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
            .tag(row)
            .selectionDisabled(!isCurrent)
            .listRowInsets(Self.insets)
        }
    }

    private static let insets = EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)

    /// Empty until the tracks have been read.
    private func formats(_ entry: PlaybackQueue.Entry) -> [String] {
        guard let known = tracks[entry.album.id] else { return [] }
        return PlaybackText.formats(entry.album.tracks.compactMap { known[$0.id] })
    }

    private func track(_ row: Row, _ entries: [PlaybackQueue.Entry]) -> LibraryTrack? {
        guard let album = entries.first(where: { $0.id == row.entry })?.album,
            album.tracks.indices.contains(row.index)
        else { return nil }
        return tracks[album.id]?[album.tracks[row.index].id]
    }

    /// For queued albums, which cannot be changed here, and for an album that the library does not show.
    private func header(_ entry: PlaybackQueue.Entry, isCurrent: Bool) -> some View {
        HStack(alignment: .center, spacing: 32) {
            CoverView(entry.album, .large, model: model)
                .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                .frame(width: isCurrent ? min(270, max(170, width * 0.36)) : 170)
            VStack(alignment: .leading, spacing: 4) {
                Button(entry.album.title) { session.browser.showAlbum(entry.album.id) }
                    .buttonStyle(.plain).font(isCurrent ? .title.bold() : .title2.bold())
                    .lineLimit(3).help("Show the album")
                let album = model.albums.first { $0.id == entry.album.id }
                Button(entry.album.artist ?? PlaybackText.unknownArtist) {
                    if let route = album.flatMap(Route.artist) { session.browser.open(route) }
                }
                .buttonStyle(.plain).font(isCurrent ? .title2 : .title3).foregroundStyle(.tint)
                .disabled(album?.artist == nil)
                if let album {
                    Text(PlaybackText.details(album, formats: formats(entry))).font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if isCurrent { LargeControls(player: player).padding(.top, 12) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
