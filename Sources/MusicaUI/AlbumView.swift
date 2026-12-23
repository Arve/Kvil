import MusicaLibrary
import MusicaPlayback
import SwiftUI

/// One album and its tracks.
struct AlbumView: View {
    let album: LibraryAlbum
    let session: AppSession
    @ViewState private var tracks: [LibraryTrack] = []
    @ViewState private var selection: Int64?
    @ViewState private var isChoosingCover = false
    @ViewState private var hasChosenCover = false
    @ViewState private var coverProblem = false

    private var model: LibraryModel { session.model }
    private var player: Player { session.player }

    init(album: LibraryAlbum, session: AppSession, highlighted: Int64? = nil) {
        self.album = album
        self.session = session
        _selection = ViewState(initialValue: highlighted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            ScrollViewReader { scroll in
                List(tracks, selection: $selection) { track in
                    TrackRow(track: track, isCurrent: isCurrent(track))
                }
                // Double-click plays the album from here (PLAY-004). Rows have no buttons (PLAY-003).
                .contextMenu(forSelectionType: Int64.self) { _ in
                } primaryAction: { picked in
                    if let id = picked.first { play(from: id) }
                }
                .onChange(of: tracks.isEmpty) { if let selection { scroll.scrollTo(selection) } }
            }
        }
        .navigationTitle(PlaybackText.title(album))
        .task(id: Reload(snapshot: model.snapshot, filter: model.filter)) {
            tracks = await model.tracks(album)
        }
        .task {
            hasChosenCover = await model.hasChosenCover(album.id)
            model.opened(await model.tracks(album))
            await model.refreshCover(album.id)
        }
        .fileImporter(isPresented: $isChoosingCover, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task { await setCover(url) }
        }
    }

    private struct Reload: Equatable {
        var snapshot: LibrarySnapshot
        var filter: LibraryFilter
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 20) {
            CoverView(album, .large, model: model).frame(width: 200)
                .contextMenu { coverCommands }
            VStack(alignment: .leading, spacing: 6) {
                Text(PlaybackText.title(album)).font(.title).lineLimit(3)
                Button(PlaybackText.artist(album)) {
                    if let artist = album.artist { session.browser.open(.artist(artist)) }
                }
                .buttonStyle(.plain).font(.title3).foregroundStyle(.secondary)
                Text(PlaybackText.details(album)).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Play", systemImage: "play.fill") { play(from: nil) }
                        .buttonStyle(.borderedProminent)
                    if !album.isSingle {
                        Button("Add to Queue", systemImage: "text.append") {
                            Task { await session.addToQueue(album) }
                        }
                    }
                }
                .disabled(tracks.isEmpty)
                .padding(.top, 8)
                HStack {
                    Button(
                        album.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        systemImage: album.isFavorite ? "star.fill" : "star"
                    ) { model.setFavorite(album, !album.isFavorite) }
                    Menu("Cover") { coverCommands }.fixedSize()
                }
                .buttonStyle(.borderless)
                if coverProblem {
                    Label("That file could not be used as a cover.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder private var coverCommands: some View {
        Button("Choose Cover…") { isChoosingCover = true }
        Button("Remove Chosen Cover") { Task { await setCover(nil) } }.disabled(!hasChosenCover)
    }

    private func setCover(_ image: URL?) async {
        coverProblem = !(await model.chooseCover(image, for: album.id))
        hasChosenCover = await model.hasChosenCover(album.id)
    }

    private func isCurrent(_ track: LibraryTrack) -> Bool {
        player.queue.current?.album.id == album.id && player.queue.currentTrack?.id == track.id
    }

    private func play(from id: Int64?) {
        Task { await session.play(album, from: id, opensAlbum: false) }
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
        if let year = album.year { parts.append(year) }
        if !album.genres.isEmpty { parts.append(album.genres.joined(separator: ", ")) }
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
