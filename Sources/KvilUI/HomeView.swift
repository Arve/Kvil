import KvilLibrary
import SwiftUI

/// Suggestions, and rows of albums to pick up again (UI-005, UI-030).
struct HomeView: View {
    let session: AppSession

    var body: some View {
        let albums = session.model.albums
        if albums.isEmpty {
            ContentUnavailableView("No albums to show", systemImage: "house")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    SuggestionsRow(session: session)
                    shelf("Recently Played", albums.recentlyPlayed) {
                        session.browser.section = .recentlyPlayed
                    }
                    shelf("Recently Added", albums.recentlyAdded) {
                        session.browser.open(.recentlyAdded)
                    }
                    shelf("Favorites", albums.favorites, artists: session.model.artistGroups.favorites) {
                        session.browser.section = .favorites
                    }
                }
                .padding(.vertical, 20)
            }
        }
    }

    /// Artists come before albums (UI-030). The heading opens a page with all of them (UI-048).
    @ViewBuilder private func shelf(
        _ title: LocalizedStringResource, _ albums: [LibraryAlbum], artists: [AlbumGroup] = [],
        showAll: @escaping () -> Void
    ) -> some View {
        if !albums.isEmpty || !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: showAll) {
                    HStack(spacing: 6) {
                        Text(title)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).help("Show all")
                .font(.title2.bold())
                .padding(.horizontal, 28)
                AlbumShelf(margin: 28) {
                    ForEach(artists.prefix(20)) {
                        ArtistTile(group: $0, session: session).frame(width: ShelfScroll.tile)
                    }
                    ForEach(albums.prefix(20)) {
                        AlbumTile(album: $0, session: session).frame(width: ShelfScroll.tile)
                    }
                }
            }
        }
    }
}
