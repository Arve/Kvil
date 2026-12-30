import KvilLibrary
import SwiftUI

extension AlbumGroup {
    /// The artist that was found, with all albums.
    @MainActor init?(_ hit: SearchHit, _ model: LibraryModel) {
        guard case .artist(let id, let name) = hit else { return nil }
        self.init(
            name: name, albums: model.albums(of: hit), artist: id.flatMap { id in model.artists.first { $0.id == id } })
    }
}

/// One kind of result, with album art or as a list (SRCH-019).
struct KindResults: View {
    let kind: SearchKind
    let results: SearchResults
    let session: AppSession

    var body: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title2.bold())
                Text((results.counts[kind] ?? 0).formatted()).font(.title2).foregroundStyle(.secondary)
                Spacer()
                CopyResults(session: session)
                Picker("View", selection: $session.listsSearchResults) {
                    Label("Album art", systemImage: "square.grid.2x2").tag(false)
                    Label("List", systemImage: "list.bullet").tag(true)
                }
                .pickerStyle(.segmented).labelStyle(.iconOnly).labelsHidden().fixedSize().help("View")
            }
            if session.listsSearchResults {
                LazyVStack(spacing: 0) {
                    ForEach(results[kind]) { HitRow(hit: $0, results: results, session: session) }
                }
            } else {
                LazyVGrid(columns: AlbumGrid<EmptyView>.columns, spacing: 24) {
                    ForEach(results[kind]) { tile($0) }
                }
            }
            if let count = results.counts[kind], count > results[kind].count {
                Text("Only the first \(results[kind].count.formatted()) are shown.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 28)
    }

    private var title: String {
        switch kind {
        case .artist: String(localized: "Artists")
        case .album: String(localized: "Albums")
        case .track: String(localized: "Tracks")
        case .genre: String(localized: "Genres")
        }
    }

    private func tile(_ hit: SearchHit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch hit {
            case .album(let album):
                AlbumTile(album: album, session: session, willOpen: { session.remember(hit) })
            case .artist:
                if let group = AlbumGroup(hit, session.model) {
                    ArtistTile(group: group, session: session, willOpen: { session.remember(hit) })
                }
            case .track(let track): plain(hit, PlaybackText.title(track), track.artist)
            case .genre(let name):
                plain(hit, name, LibraryText.count(session.model.albums(of: hit).count, "album", "albums"))
            }
            HitValues(hit: hit, results: results)
        }
    }

    private func plain(_ hit: SearchHit, _ title: String, _ detail: String?) -> some View {
        Button { session.choose(hit) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HitCover(hit: hit, session: session).aspectRatio(1, contentMode: .fit)
                Text(title).lineLimit(1)
                Text(detail ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { HitCommands(hit: hit, session: session) }
    }
}

/// Something that was found, on one line.
struct HitRow: View {
    let hit: SearchHit
    let results: SearchResults
    let session: AppSession

    var body: some View {
        Button { session.choose(hit) } label: {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    HitCover(hit: hit, session: session).frame(width: 36, height: 36)
                    VStack(alignment: .leading) {
                        Text(title).lineLimit(1)
                        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    HitValues(hit: hit, results: results)
                    if case .track(let track) = hit {
                        Text(PlaybackText.duration(track.duration)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(height: 48)
                Divider()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { HitCommands(hit: hit, session: session) }
    }

    private var title: String {
        switch hit {
        case .artist(_, let name), .genre(let name): name
        case .album(let album): PlaybackText.title(album)
        case .track(let track): PlaybackText.title(track)
        }
    }
    private var detail: String? {
        switch hit {
        case .artist, .genre: LibraryText.count(session.model.albums(of: hit).count, "album", "albums")
        case .album(let album): PlaybackText.artist(album)
        case .track(let track): [track.artist, track.album].compactMap { $0 }.joined(separator: " — ")
        }
    }
}

/// The numbers that were searched for or sorted by, under the names of their operators.
struct HitValues: View {
    let hit: SearchHit
    let results: SearchResults

    var body: some View {
        let text = Self.text(results.fields, results.values[hit.id] ?? [])
        if !text.isEmpty {
            Text(text).font(.caption.monospacedDigit()).foregroundStyle(Color.accentColor).lineLimit(1)
        }
    }

    static func text(_ fields: [SearchField], _ values: [Double?]) -> String {
        zip(fields, values).compactMap { field, value in
            guard let value else { return nil }
            return "\(field.rawValue) \(text(field, value))"
        }.joined(separator: " · ")
    }

    static func text(_ field: SearchField, _ value: Double) -> String {
        switch field {
        case .year: String(Int(value))
        case .length: PlaybackText.duration(value)
        case .dynamics, .range, .il, .peak, .attenuation: MeasuredValue.text(value)
        default: MeasuredValue.text(value, decimals: 0...0)
        }
    }
}
