import KvilLibrary
import SwiftUI

/// Search is a place of its own (SRCH-005): recent searches while the field is empty, and what was
/// found while there is text in it.
struct SearchView: View {
    let session: AppSession
    @FocusState private var isFocused: Bool

    var body: some View {
        let browser = session.browser
        VStack(spacing: 0) {
            field.padding(.horizontal, 28).padding(.vertical, 20)
            if browser.searchText.isEmpty {
                RecentSearches(session: session)
            } else {
                SearchResultsView(session: session)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: browser.searchFocus) {
            // The sidebar takes the focus at the click that leads here.
            guard browser.path.isEmpty, (try? await Task.sleep(for: .milliseconds(100))) != nil,
                !browser.isSearching
            else { return }
            isFocused = true
        }
    }

    /// SRCH-006
    private var field: some View {
        @Bindable var browser = session.browser
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(
                session.model.usesRegexSearch ? "Regular expression" : "Artists, albums and tracks",
                text: $browser.searchText
            )
            .textFieldStyle(.plain).focused($isFocused)
            .onSubmit { session.search(browser.searchText) }
            if !browser.searchText.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { browser.showSectionPage() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Clear")
            }
        }
        .font(.title3)
        .padding(.horizontal, 14).frame(height: 40)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.1)) }
        .frame(maxWidth: 640)
    }
}

/// SRCH-007
private struct RecentSearches: View {
    let session: AppSession
    @ViewState private var albums: [String: [LibraryAlbum]] = [:]

    private struct Content: Hashable {
        var searches: [String]
        var revision: Int
    }

    var body: some View {
        let history = session.searchHistory
        if history.searches.isEmpty {
            Spacer()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Recent Searches").font(.title2.bold())
                        Spacer()
                        Button("Clear") { history.clear() }.buttonStyle(.link)
                    }
                    .padding(.horizontal, 28)
                    AlbumShelf(margin: 28, height: RecentSearchTile.height) {
                        ForEach(history.searches, id: \.self) { search in
                            RecentSearchTile(search: search, albums: albums[search] ?? [], session: session)
                        }
                    }
                }
                .padding(.bottom, 20)
            }
            .task(id: Content(searches: history.searches, revision: session.model.revision)) {
                for search in history.searches {
                    guard let results = try? await session.model.search(search), !Task.isCancelled else { continue }
                    albums[search] = results.covers(among: session.model.albums)
                }
            }
        }
    }
}

extension SearchResults {
    /// Two albums that stand for a search.
    func covers(among all: [LibraryAlbum], limit: Int = 2) -> [LibraryAlbum] {
        var ids: [Int64] = []
        for hit in albums + tracks where ids.count < limit {
            let id: Int64? =
                switch hit {
                case .album(let album): album.id
                case .track(let track): track.albumID
                case .artist: nil
                }
            if let id, !ids.contains(id) { ids.append(id) }
        }
        return ids.compactMap { id in all.first { $0.id == id } }
    }
}

/// As wide as an album, and half as high.
private struct RecentSearchTile: View {
    static let height = ShelfScroll.tile / 2
    let search: String
    let albums: [LibraryAlbum]
    let session: AppSession

    var body: some View {
        Button { session.search(search) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    ForEach(albums) { album in
                        // The tile has the round corners, not each picture.
                        Color.clear.overlay { CoverView(album, .grid, model: session.model).scaleEffect(1.04) }
                            .frame(width: Self.height, height: Self.height).clipped()
                    }
                    if albums.count < 2 {
                        Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: ShelfScroll.tile, height: Self.height)
                .background(.quaternary)
                .clipShape(.rect(cornerRadius: 8))
                Text(search).lineLimit(1)
            }
            .frame(width: ShelfScroll.tile, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(search)
        .contextMenu {
            Button("Remove from Recent Searches") { session.searchHistory.remove(search) }
        }
    }
}

/// SRCH-015
private struct SearchResultsView: View {
    let session: AppSession
    @ViewState private var results: SearchResults?
    @ViewState private var problem: String?
    @ViewState private var showsAllTracks = false

    private struct Query: Hashable {
        var text: String
        var usesRegex: Bool
        var filter: [Bool]
        var revision: Int
    }
    private var query: Query {
        Query(
            text: session.browser.searchText, usesRegex: session.model.usesRegexSearch,
            filter: [session.model.filter.hidesLossy, session.model.filter.hidesSingles],
            revision: session.model.revision)
    }

    var body: some View {
        Group {
            if let problem {
                ContentUnavailableView(problem, systemImage: "exclamationmark.magnifyingglass")
            } else if let results, results.isEmpty {
                ContentUnavailableView.search(text: query.text)
            } else if let results {
                ScrollView { page(results).padding(.bottom, 20) }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: query.text) { showsAllTracks = false }
        .task(id: query) {
            // Wait for a pause in typing.
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            do {
                let found = try await session.model.search(query.text)
                guard !Task.isCancelled else { return }
                (results, problem) = (found, nil)
            } catch let error as SearchError {
                problem = StoredText.translated(error.message)
            } catch {}
        }
    }

    private func page(_ results: SearchResults) -> some View {
        LazyVStack(alignment: .leading, spacing: 28) {
            // Beside each other where there is room.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) {
                    top(results).frame(width: 340)
                    tracks(results).frame(minWidth: 340)
                }
                VStack(alignment: .leading, spacing: 28) {
                    top(results)
                    tracks(results)
                }
            }
            .padding(.horizontal, 28)
            if !results.albums.isEmpty {
                shelf("Albums") {
                    ForEach(results.albums) { hit in
                        if case .album(let album) = hit {
                            AlbumTile(album: album, session: session, willOpen: { session.remember(hit) })
                                .frame(width: ShelfScroll.tile)
                        }
                    }
                }
            }
            if !results.artists.isEmpty {
                shelf("Artists") {
                    ForEach(results.artists) { hit in
                        if let group = group(hit) {
                            ArtistTile(group: group, session: session, willOpen: { session.remember(hit) })
                                .frame(width: ShelfScroll.tile)
                        }
                    }
                }
            }
        }
    }

    private func group(_ hit: SearchHit) -> AlbumGroup? {
        guard case .artist(let id, let name) = hit else { return nil }
        return AlbumGroup(
            name: name, albums: session.model.albums(of: hit),
            artist: id.flatMap { id in session.model.artists.first { $0.id == id } })
    }

    private func shelf(_ title: LocalizedStringKey, @ViewBuilder _ tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).padding(.horizontal, 28)
            AlbumShelf(margin: 28, tiles: tiles)
        }
    }

    @ViewBuilder private func top(_ results: SearchResults) -> some View {
        if let hit = results.top {
            VStack(alignment: .leading, spacing: 12) {
                Text("Top Result").font(.title2.bold())
                Button { session.choose(hit) } label: {
                    HStack(spacing: 18) {
                        HitCover(hit: hit, session: session).frame(width: 120, height: 120)
                        VStack(alignment: .leading, spacing: 4) { describe(hit) }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu { HitCommands(hit: hit, session: session) }
            }
        }
    }

    @ViewBuilder private func describe(_ hit: SearchHit) -> some View {
        let (title, detail): (String, String) =
            switch hit {
            case .artist(_, let name): (name, String(localized: "Artist"))
            case .album(let album): (PlaybackText.title(album), PlaybackText.artist(album))
            case .track(let track):
                (PlaybackText.title(track), [track.artist, track.album].compactMap { $0 }.joined(separator: " — "))
            }
        Text(title).font(.title2.bold()).lineLimit(2)
        Text(detail).foregroundStyle(.secondary).lineLimit(2)
    }

    @ViewBuilder private func tracks(_ results: SearchResults) -> some View {
        if !results.tracks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Tracks").font(.title2.bold())
                    Spacer()
                    if results.tracks.count > 3, !showsAllTracks {
                        Button("Show all") { showsAllTracks = true }.buttonStyle(.link)
                    }
                }
                ForEach(results.tracks.prefix(showsAllTracks ? .max : 3)) { hit in
                    if case .track(let track) = hit { row(track, hit) }
                }
            }
        }
    }

    private func row(_ track: LibraryTrack, _ hit: SearchHit) -> some View {
        Button { session.choose(hit) } label: {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    HitCover(hit: hit, session: session).frame(width: 36, height: 36)
                    VStack(alignment: .leading) {
                        Text(PlaybackText.title(track)).lineLimit(1)
                        Text([track.artist, track.album].compactMap { $0 }.joined(separator: " — "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(PlaybackText.duration(track.duration)).monospacedDigit().foregroundStyle(.secondary)
                }
                .frame(height: 48)
                Divider()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { HitCommands(hit: hit, session: session) }
    }
}

private struct HitCommands: View {
    let hit: SearchHit
    let session: AppSession

    var body: some View {
        switch hit {
        case .artist(let id, _):
            if let artist = session.model.artists.first(where: { $0.id == id }) {
                ArtistCommands(artist: artist, session: session)
            }
        case .album(let album): AlbumCommands(album: album, session: session)
        case .track(let track): TrackCommands(tracks: [track], session: session)
        }
    }
}
