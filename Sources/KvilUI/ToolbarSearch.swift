import KvilLibrary
import SwiftUI

/// The search field at the top of the window, with the best matches below it (SRCH-009).
struct ToolbarSearch: ViewModifier {
    let session: AppSession
    @ViewState private var found: [SearchHit] = []

    private struct Query: Hashable {
        var text: String
        var isSearching: Bool
    }

    func body(content: Content) -> some View {
        @Bindable var browser = session.browser
        content
            .searchable(
                text: $browser.searchText, isPresented: $browser.isSearching, placement: .toolbar,
                prompt: "Search")
            .searchSuggestions {
                if browser.isSearching, !browser.searchText.isEmpty, !found.isEmpty {
                    ForEach(found) { hit in
                        Button { session.chooseSuggestion(hit) } label: { SuggestionRow(hit: hit, session: session) }
                    }
                    Divider()
                    Button { session.search(browser.searchText) } label: {
                        Label("Show all results for “\(browser.searchText)”", systemImage: "magnifyingglass")
                    }
                }
            }
            .onSubmit(of: .search) { session.search(browser.searchText) }
            .task(id: Query(text: browser.searchText, isSearching: browser.isSearching)) {
                guard browser.isSearching, !browser.searchText.isEmpty else {
                    found = []
                    return
                }
                guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
                let results = try? await session.model.search(browser.searchText)
                if !Task.isCancelled { found = results?.suggestions() ?? [] }
            }
    }
}

private struct SuggestionRow: View {
    let hit: SearchHit
    let session: AppSession

    var body: some View {
        HStack(spacing: 10) {
            HitCover(hit: hit, session: session).frame(width: 34, height: 34)
            VStack(alignment: .leading) {
                switch hit {
                case .artist(_, let name): lines(name, String(localized: "Artist"))
                case .album(let album):
                    lines(PlaybackText.title(album), String(localized: "Album") + " · " + PlaybackText.artist(album))
                case .track(let track):
                    lines(
                        PlaybackText.title(track),
                        [String(localized: "Track"), track.artist].compactMap { $0 }.joined(separator: " · "))
                case .genre(let name): lines(name, String(localized: "Genre"))
                }
            }
        }
    }

    @ViewBuilder private func lines(_ title: String, _ detail: String) -> some View {
        Text(title).lineLimit(1)
        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
}

/// Album art for anything that was found. Artists are round.
struct HitCover: View {
    let hit: SearchHit
    let session: AppSession

    var body: some View {
        switch hit {
        case .artist(_, let name):
            if let album = session.model.albums(of: hit).first {
                CoverView(portrait: name, album: album.id, model: session.model)
            } else {
                symbol("music.microphone")
            }
        case .album(let album): CoverView(album, .grid, model: session.model)
        case .track(let track):
            if let album = session.model.albums.first(where: { $0.id == track.albumID }) {
                CoverView(album, .grid, model: session.model)
            } else {
                symbol("music.note")
            }
        case .genre:
            if let album = session.model.albums(of: hit).first {
                CoverView(album, .grid, model: session.model)
            } else {
                symbol("guitars")
            }
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary, in: .rect(cornerRadius: 8))
    }
}

extension LibraryModel {
    /// The albums that go with something found.
    func albums(of hit: SearchHit) -> [LibraryAlbum] {
        switch hit {
        case .artist(let id?, _): albums.filter { $0.artistID == id }
        case .artist(nil, let name): albums.filter { $0.artistID == nil && $0.artist == name }
        case .album(let album): [album]
        case .track(let track): albums.filter { $0.id == track.albumID }
        case .genre(let name): albums.filter { $0.has(genre: name) }
        }
    }
}
