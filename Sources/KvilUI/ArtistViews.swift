import KvilLibrary
import SwiftUI

/// An artist's name and heart above the albums (UI-019).
struct ArtistHeader: View {
    let group: AlbumGroup
    let session: AppSession

    var body: some View {
        HStack(spacing: 14) {
            Text(group.name).font(.title.bold()).lineLimit(2)
            if let artist = group.artist {
                Button(
                    ArtistCommands.title(artist),
                    systemImage: artist.isFavorite ? "heart.fill" : "heart"
                ) { session.model.setFavorite(artist, !artist.isFavorite) }
                .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                .controlSize(.large).help(ArtistCommands.title(artist))
            }
            Spacer()
        }
    }
}

struct ArtistCommands: View {
    let artist: LibraryArtist
    let session: AppSession

    static func title(_ artist: LibraryArtist) -> String {
        artist.isFavorite
            ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
    }
    var body: some View {
        Button(Self.title(artist)) { session.model.setFavorite(artist, !artist.isFavorite) }
        LanguageMenu(target: .artist(artist), session: session)
        NeverRecommendToggle(artist: artist.id, model: session.model)
    }
}

/// REC-014. Choosing it again brings the artist back.
struct NeverRecommendToggle: View {
    let artist: Int64
    let model: LibraryModel

    var body: some View {
        Toggle(
            "Never Recommend This Artist",
            isOn: Binding { model.unwantedArtists.contains(artist) } set: {
                model.setNeverRecommended(artist: artist, $0)
            })
    }
}

/// An artist with the cover of one of the albums. Round, to tell it from an album.
struct ArtistTile: View {
    let group: AlbumGroup
    let session: AppSession
    /// Runs before the artist opens.
    var willOpen: () -> Void = {}

    var body: some View {
        if let album = group.albums.first(where: \.isFavorite) ?? group.albums.first {
            Button {
                willOpen()
                session.browser.open(group.artist.map { .artistID($0.id) } ?? .artist(group.name))
            } label: {
                // As tall as an album, so that both fit in one row.
                VStack(spacing: 4) {
                    CoverView(portrait: group.name, album: album.id, model: session.model)
                    Text(group.name).lineLimit(1)
                    Text("Artist").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.name), artist")
            .contextMenu {
                if let artist = group.artist { ArtistCommands(artist: artist, session: session) }
            }
        }
    }
}

/// Favorite artists, then favorite albums (UI-019).
struct FavoritesView: View {
    let session: AppSession

    var body: some View {
        let albums = session.model.albums.favorites
        let artists = session.model.artistGroups.favorites
        if albums.isEmpty, artists.isEmpty {
            ContentUnavailableView(
                "Add an album or an artist to Favorites to see it here", systemImage: "opticaldisc")
        } else if artists.isEmpty {
            AlbumGrid(albums: albums, session: session)
        } else {
            AlbumGrid(albums: albums, session: session) {
                Text("Artists").font(.title2.bold())
                LazyVGrid(columns: AlbumGrid<EmptyView>.columns, spacing: 24) {
                    ForEach(artists) { ArtistTile(group: $0, session: session) }
                }
                if !albums.isEmpty { Text("Albums").font(.title2.bold()).padding(.top, 12) }
            }
        }
    }
}
