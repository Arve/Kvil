import KvilLibrary
import SwiftUI

/// Rows of albums to pick up again. Recommendations join them in P7 (UI-005).
struct HomeView: View {
    let session: AppSession

    var body: some View {
        let albums = session.model.albums
        if albums.isEmpty {
            ContentUnavailableView("No albums to show", systemImage: "house")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    shelf("Recently Played", albums.recentlyPlayed, all: .recentlyPlayed)
                    shelf("Recently Added", albums.recentlyAdded)
                    shelf("Favorites", albums.favorites, artists: session.model.artistGroups.favorites, all: .favorites)
                }
                .padding(.vertical, 20)
            }
        }
    }

    /// Artists come before albums (UI-030). `all` is the section with the same content, if there is one.
    @ViewBuilder private func shelf(
        _ title: LocalizedStringResource, _ albums: [LibraryAlbum], artists: [AlbumGroup] = [], all: BrowserSection? = nil
    ) -> some View {
        if !albums.isEmpty || !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    if let all {
                        Button { session.browser.section = all } label: {
                            HStack(spacing: 6) {
                                Text(title)
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).help("Show all")
                    } else {
                        Text(title)
                    }
                }
                .font(.title2.bold())
                .padding(.horizontal, 28)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(artists.prefix(20)) {
                            ArtistTile(group: $0, session: session).frame(width: 170)
                        }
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
