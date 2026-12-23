import MusicaLibrary
import SwiftUI

/// Rows of albums to pick up again. Recommendations join them in P7 (UI-005).
struct HomeView: View {
    let session: AppSession

    var body: some View {
        let recent = session.model.albums.recentlyPlayed
        let favorites = session.model.albums.favorites
        if recent.isEmpty, favorites.isEmpty {
            ContentUnavailableView {
                Label("Nothing here yet", systemImage: "house")
            } description: {
                Text("Albums you have played and your favorites appear here.")
            } actions: {
                Button("Browse Albums") { session.browser.section = .albums }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    shelf(.recentlyPlayed, recent)
                    shelf(.favorites, favorites)
                }
                .padding(.vertical, 20)
            }
        }
    }

    @ViewBuilder private func shelf(_ section: BrowserSection, _ albums: [LibraryAlbum]) -> some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button { session.browser.section = section } label: {
                    HStack(spacing: 6) {
                        Text(section.title).font(.title2.bold())
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).help("Show all")
                .padding(.horizontal, 28)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(albums.prefix(20)) {
                            AlbumTile(album: $0, session: session).frame(width: 170)
                        }
                    }
                }
                .contentMargins(.horizontal, 28, for: .scrollContent)
                .scrollIndicators(.never)
            }
        }
    }
}
