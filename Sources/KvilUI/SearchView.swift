import KvilLibrary
import SwiftUI

struct SearchView: View {
    let session: AppSession
    @ViewState private var results: SearchResults?
    @ViewState private var problem: String?

    private struct Query: Hashable {
        var text: String
        var usesRegex: Bool
        var hidesLossy: Bool
        var hidesSingles: Bool
    }
    private var query: Query {
        Query(
            text: session.browser.searchText, usesRegex: session.model.usesRegexSearch,
            hidesLossy: session.model.filter.hidesLossy,
            hidesSingles: session.model.filter.hidesSingles)
    }

    var body: some View {
        Group {
            if let problem {
                ContentUnavailableView(problem, systemImage: "exclamationmark.magnifyingglass")
            } else if let results, results.isEmpty {
                ContentUnavailableView.search(text: query.text)
            } else if let results {
                List {
                    if let top = results.top { Section("Top Result") { row(top) } }
                    section("Artists", results.artists)
                    section("Albums", results.albums)
                    section("Tracks", results.tracks)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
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

    @ViewBuilder private func section(_ title: LocalizedStringResource, _ hits: [SearchHit]) -> some View {
        if !hits.isEmpty { Section(String(localized: title)) { ForEach(hits) { row($0) } } }
    }

    private func row(_ hit: SearchHit) -> some View {
        Button { session.choose(hit) } label: {
            HStack {
                switch hit {
                case .artist(_, let name):
                    Image(systemName: "music.microphone").frame(width: 36, height: 36)
                    Text(name)
                case .album(let album):
                    CoverView(album, .grid, model: session.model).frame(width: 36)
                    lines(PlaybackText.title(album), PlaybackText.artist(album))
                case .track(let track):
                    Image(systemName: "music.note").frame(width: 36, height: 36)
                    lines(
                        PlaybackText.title(track),
                        [track.artist, track.album].compactMap { $0 }.joined(separator: " — "))
                }
                Spacer()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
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

    private func lines(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).lineLimit(1)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
