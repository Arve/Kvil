import MusicaLibrary
import MusicaPlayback
import SwiftUI

/// One album and its tracks. A plain version; full browsing comes in P4.
struct AlbumView: View {
    let album: LibraryAlbum
    let model: LibraryModel
    let player: Player
    @ViewState private var tracks: [LibraryTrack] = []
    @ViewState private var selection: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding()
            List(tracks, selection: $selection) { track in
                TrackRow(track: track, isCurrent: isCurrent(track))
            }
            // Double-click plays the album from here (PLAY-004). Rows have no buttons (PLAY-003).
            .contextMenu(forSelectionType: Int64.self) { _ in
            } primaryAction: { picked in
                if let id = picked.first { play(from: id) }
            }
        }
        .task(id: model.snapshot) { tracks = await model.tracks(album) }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                Text(PlaybackText.title(album)).font(.title)
                Text(PlaybackText.artist(album)).font(.title3).foregroundStyle(.secondary)
                Text(PlaybackText.details(album)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Play", systemImage: "play.fill") { play(from: nil) }
                .buttonStyle(.borderedProminent)
                .disabled(tracks.isEmpty)
            if !album.isSingle {
                Button("Add to Queue", systemImage: "text.append") {
                    player.addToQueue(PlaybackText.playable(album, tracks))
                }
                .disabled(tracks.isEmpty)
            }
        }
    }

    private func isCurrent(_ track: LibraryTrack) -> Bool {
        player.queue.current?.album.id == album.id && player.queue.currentTrack?.id == track.id
    }

    private func play(from id: Int64?) {
        let playable = PlaybackText.playable(album, tracks, picked: id)
        player.play(playable, at: playable.tracks.firstIndex { $0.id == id } ?? 0)
    }
}

private struct TrackRow: View {
    let track: LibraryTrack
    let isCurrent: Bool

    var body: some View {
        HStack {
            Group {
                if isCurrent {
                    Image(systemName: "speaker.wave.2.fill").accessibilityLabel("Current track")
                } else {
                    Text(PlaybackText.number(track)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, alignment: .trailing)
            VStack(alignment: .leading) {
                Text(PlaybackText.title(track))
                if let artist = track.artist {
                    Text(artist).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(track.format ?? "").font(.caption).foregroundStyle(.secondary)
            Text(PlaybackText.duration(track.duration)).monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help(track.path)
    }
}

/// Wording and conversion, kept apart from the views so they can be tested.
enum PlaybackText {
    static func title(_ album: LibraryAlbum) -> String { album.title ?? "Unknown album" }

    static func artist(_ album: LibraryAlbum) -> String {
        album.artist ?? (album.isCompilation ? "Various Artists" : "Unknown artist")
    }

    static func title(_ track: LibraryTrack) -> String {
        track.title ?? ((track.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    static func details(_ album: LibraryAlbum) -> String {
        var parts = [LibraryText.count(album.trackCount, "track", "tracks")]
        if album.isSingle { parts.append("Single") }
        if album.isInferred { parts.append("Grouped by folder, not by tags") }
        if album.hasNumberClash { parts.append("Some track numbers are used twice") }
        return parts.joined(separator: " · ")
    }

    static func number(_ track: LibraryTrack) -> String {
        guard let number = track.trackNumber else { return "" }
        return track.disc.map { "\($0)-\(number)" } ?? "\(number)"
    }

    static func duration(_ seconds: Double?) -> String {
        guard let seconds else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func playable(
        _ album: LibraryAlbum, _ tracks: [LibraryTrack], picked: Int64? = nil
    ) -> PlayableAlbum {
        PlayableAlbum(
            id: album.id, title: title(album), artist: artist(album), isSingle: album.isSingle,
            tracks: LibraryTrack.playbackOrder(tracks, picked: picked).map {
                PlayableTrack(
                    id: $0.id, url: URL(fileURLWithPath: $0.path), title: title($0),
                    artist: $0.artist)
            })
    }
}
