import KvilLibrary
import KvilPlayback
import SwiftUI

/// One album and its tracks.
struct AlbumView: View {
    let album: LibraryAlbum
    let session: AppSession
    @ViewState private var tracks: [LibraryTrack] = []
    @ViewState private var selection: Set<Int64>
    @ViewState private var width: CGFloat = 0
    @ViewState private var similar = SimilarAlbums()

    private var model: LibraryModel { session.model }
    private var player: Player { session.player }

    init(album: LibraryAlbum, session: AppSession, highlighted: Int64? = nil) {
        self.album = album
        self.session = session
        _selection = ViewState(initialValue: highlighted.map { [$0] } ?? [])
    }

    var body: some View {
        ScrollViewReader { scroll in
            List(selection: $selection) {
                AlbumHeader(album: album, session: session, formats: formats, hasTracks: !tracks.isEmpty, width: width)
                    .padding(.vertical, 20)
                    .listRowInsets(Self.insets)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                ForEach(tracks) { track in
                    TrackRow(
                        track: track, albumArtist: album.artist, isCurrent: isCurrent(track),
                        showsFormat: formats.count > 1, session: session
                    )
                    .listRowInsets(Self.insets)
                }
                // One row, which grows. Inserting a tall row makes macOS warn about its own table.
                VStack(alignment: .leading, spacing: 20) {
                    Text(PlaybackText.summary(album, tracks))
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                    if !album.isSingle, !SimilarAlbumsRow.isEmpty(similar, album, model) {
                        SimilarAlbumsRow(album: album, session: session, similar: $similar)
                    }
                }
                .padding(.vertical, 20)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
            .listStyle(.plain)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            // Double-click plays the album from here (PLAY-004). Rows have no buttons (PLAY-003).
            .contextMenu(forSelectionType: Int64.self) { picked in
                TrackCommands(tracks: tracks.filter { picked.contains($0.id) }, session: session)
            } primaryAction: { picked in
                if let id = picked.first { play(from: id) }
            }
            .onChange(of: tracks.isEmpty) { if let first = selection.first { scroll.scrollTo(first) } }
        }
        .navigationTitle(PlaybackText.title(album))
        .task(id: Reload(revision: model.revision, filter: model.filter)) {
            tracks = await model.tracks(album)
        }
        .task {
            model.opened(await model.tracks(album))
            await model.refreshCover(album.id)
        }
        // Once for each visit, so that the row stays still while tracks are being analysed.
        .task { if !album.isSingle { similar = await model.similarAlbums(to: album) } }
    }

    private struct Reload: Equatable {
        var revision: Int
        var filter: LibraryFilter
    }

    private var formats: [String] { PlaybackText.formats(tracks) }
    private static let insets = EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)

    private func isCurrent(_ track: LibraryTrack) -> Bool {
        player.queue.current?.album.id == album.id && player.queue.currentTrack?.id == track.id
    }

    private func play(from id: Int64?) {
        Task { await session.play(album, from: id, opensAlbum: false) }
    }
}

struct TrackRow: View {
    let track: LibraryTrack
    let albumArtist: String?
    let isCurrent: Bool
    let showsFormat: Bool
    let session: AppSession
    var showsFolderCommand = true

    var body: some View {
        HStack(spacing: 14) {
            // Not on the whole row, because it would replace the tooltip of the button.
            HStack(spacing: 14) {
                Group {
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                            .accessibilityLabel("Current track")
                    } else {
                        Text(PlaybackText.number(track)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: 34, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    Text(PlaybackText.title(track)).fontWeight(isCurrent ? .semibold : nil)
                    if let artist = track.artist, artist != albumArtist {
                        Text(artist).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if showsFormat {
                    Text(track.format ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Text(PlaybackText.duration(track.duration)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect).help(track.path)
            Menu("More", systemImage: "ellipsis") {
                TrackCommands(
                    tracks: [track], session: session, showsFolderCommand: showsFolderCommand)
            }
            .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .foregroundStyle(.secondary).fixedSize().help("More")
        }
        .padding(.vertical, 8)
        // Below the title in every row, whatever stands in for the number.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
    }
}

/// Wording and conversion, kept apart from the views so they can be tested.
enum PlaybackText {
    static var unknownArtist: String { String(localized: "Unknown artist") }
    static var variousArtists: String { String(localized: "Various Artists") }

    static func title(_ album: LibraryAlbum) -> String { album.title ?? String(localized: "Unknown album") }

    static func artist(_ album: LibraryAlbum) -> String {
        album.artist ?? (album.isCompilation ? variousArtists : unknownArtist)
    }

    static func artistAndTitle(_ album: LibraryAlbum) -> String { artist(album) + " – " + title(album) }

    static func title(_ track: LibraryTrack) -> String {
        track.title ?? ((track.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Such as "Jazz · 1959 · FLAC".
    static func details(_ album: LibraryAlbum, formats: [String] = []) -> String {
        var parts: [String] = []
        if !album.genres.isEmpty { parts.append(album.genres.joined(separator: ", ")) }
        if let years = years(album) { parts.append(years) }
        if album.isSingle { parts.append(String(localized: "Single")) }
        if formats.count == 1 { parts.append(formats[0]) }
        return parts.joined(separator: " · ")
    }

    /// For the full window player, such as "1959 · FLAC". The format is that of the track itself.
    static func details(_ album: LibraryAlbum?, playing track: LibraryTrack?) -> String {
        [album.flatMap(years), track?.format].compactMap { $0 }.joined(separator: " · ")
    }

    /// Such as "1959, reissued 1997" (META-017). A single known year is shown as it is.
    static func years(_ album: LibraryAlbum) -> String? {
        guard let original = album.originalYear else { return album.year }
        guard let release = album.year, release > original else { return original }
        return String(localized: "\(original), reissued \(release)")
    }

    /// What the user should know about how the album was put together.
    static func remarks(_ album: LibraryAlbum) -> [String] {
        var remarks: [String] = []
        if album.isInferred { remarks.append(String(localized: "Grouped by folder, not by tags")) }
        if album.hasNumberClash { remarks.append(String(localized: "Some track numbers are used twice")) }
        return remarks
    }

    /// NORM-018. Nil when there is nothing to point out.
    static func remark(_ loudness: AlbumLoudness?) -> String? {
        guard let count = loudness?.failedCount, count > 0 else { return nil }
        return String(localized: "The loudness of \(LibraryText.count(count, "track", "tracks")) could not be measured")
    }

    static func formats(_ tracks: [LibraryTrack]) -> [String] {
        Set(tracks.compactMap(\.format)).sorted()
    }

    /// Such as "10 tracks, 35 minutes". The time is left out unless every track has one.
    static func summary(_ album: LibraryAlbum, _ tracks: [LibraryTrack]) -> String {
        let count = LibraryText.count(album.trackCount, "track", "tracks")
        let durations = tracks.compactMap(\.duration)
        guard !tracks.isEmpty, durations.count == tracks.count,
            durations.allSatisfy(LibraryTrack.lengths.contains)
        else { return count }
        let minutes = max(1, Int((durations.reduce(0, +) / 60).rounded()))
        let hours = LibraryText.count(minutes / 60, "hour", "hours")
        let rest = LibraryText.count(minutes % 60, "minute", "minutes")
        if minutes < 60 { return "\(count), \(rest)" }
        return minutes % 60 == 0 ? "\(count), \(hours)" : "\(count), \(hours) \(rest)"
    }

    static func number(_ track: LibraryTrack) -> String {
        guard let number = track.trackNumber else { return "" }
        return track.disc.map { "\($0)-\(number)" } ?? "\(number)"
    }

    static func duration(_ seconds: Double?) -> String {
        guard let seconds, LibraryTrack.lengths.contains(seconds) else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func title(_ other: OtherPlayback) -> String {
        let known = [other.title, other.artist].compactMap { $0 }
        return known.isEmpty ? String(localized: "Another source") : known.joined(separator: " — ")
    }

    static func playable(
        _ album: LibraryAlbum, _ tracks: [LibraryTrack], picked: Int64? = nil,
        loudness: AlbumLoudness? = nil
    ) -> PlayableAlbum {
        PlayableAlbum(
            id: album.id, title: title(album), artist: artist(album), isSingle: album.isSingle,
            tracks: LibraryTrack.playbackOrder(tracks, picked: picked).map {
                PlayableTrack(
                    id: $0.id, url: URL(fileURLWithPath: $0.path, isDirectory: false), title: title($0),
                    artist: $0.artist, duration: $0.duration)
            },
            loudness: loudness.flatMap { known in
                known.loudest.flatMap { loudest in
                    known.peak.map { Loudness(loudest: loudest, peak: $0) }
                }
            })
    }
}
