import KvilLibrary
import SwiftUI

struct AlbumGrid<Header: View>: View {
    let albums: [LibraryAlbum]
    let session: AppSession
    @ViewBuilder let header: Header

    static var columns: [GridItem] { [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 20)] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                LazyVGrid(columns: Self.columns, spacing: 24) {
                    ForEach(albums) { AlbumTile(album: $0, session: session) }
                }
            }
            .padding(20)
        }
    }
}

extension AlbumGrid where Header == EmptyView {
    init(albums: [LibraryAlbum], session: AppSession) {
        self.init(albums: albums, session: session) { EmptyView() }
    }
}

struct AlbumTile: View {
    let album: LibraryAlbum
    let session: AppSession
    /// Set where the album is shown because it is similar to another (REC-005). That is in a list.
    var markNotSimilar: (() -> Void)?
    /// Set in the row of suggestions in Home (REC-011).
    var suggestLessOften: (() -> Void)?
    /// Runs before the album opens.
    var willOpen: () -> Void = {}
    @ViewState private var isHovered = false

    var body: some View {
        if let markNotSimilar {
            tile.ownMenu {
                Button("Not Similar", action: markNotSimilar)
                Divider()
                AlbumCommands(album: album, session: session)
            }
        } else {
            tile.contextMenu {
                if let suggestLessOften {
                    Button("Suggest Less Often", action: suggestLessOften)
                    Divider()
                }
                AlbumCommands(album: album, session: session, isSuggested: suggestLessOften != nil)
            }
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                willOpen()
                session.browser.open(.album(album.id))
            } label: {
                CoverView(album, .grid, model: session.model)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(PlaybackText.title(album)), \(PlaybackText.artist(album))")
            .overlay(alignment: .bottomTrailing) {
                if isHovered {
                    Button("Play", systemImage: "play.circle.fill") {
                        Task { await session.play(album, isSuggested: suggestLessOften != nil) }
                    }
                    .labelStyle(.iconOnly).font(.largeTitle).buttonStyle(.plain)
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                    .padding(8).help("Play")
                }
            }
            HStack(spacing: 4) {
                Text(PlaybackText.title(album)).lineLimit(1)
                if album.isFavorite {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Favorite")
                }
            }
            Text(PlaybackText.artist(album)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .onHover { isHovered = $0 }
    }
}

/// Shared by the grid and the album view.
struct AlbumCommands: View {
    let album: LibraryAlbum
    let session: AppSession
    var isSuggested = false

    var body: some View {
        Button("Play") { Task { await session.play(album, isSuggested: isSuggested) } }
        if !album.isSingle {
            Button("Add to Queue") { Task { await session.addToQueue(album, isSuggested: isSuggested) } }
        }
        Divider()
        Button(album.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            session.model.setFavorite(album, !album.isFavorite)
        }
        Menu("Rating") {
            ForEach(1...5, id: \.self) { stars in
                Toggle(
                    RatingStars.title(stars),
                    isOn: Binding { album.rating == stars } set: { _ in session.model.toggleRating(album, stars) })
            }
        }
        LanguageMenu(target: .album(album), session: session)
        if let artist = album.artistID { NeverRecommendToggle(artist: artist, model: session.model) }
        if !album.isSingle {
            Button("Find Missing Album Art") { session.artFinder.find(album) }
        }
        Divider()
        AlbumOrganisingCommands(album: album, session: session)
    }
}

struct AlbumOrganisingCommands: View {
    let album: LibraryAlbum
    let session: AppSession

    var body: some View {
        Button("Edit Info…") { Task { await session.editInfo(album) } }
        Button("Fix Grouping in Folder Browser") {
            Task { session.showFolder(of: await session.model.allTracks(album.id)) }
        }
        Button("Show in Finder") {
            Task {
                let tracks = await session.model.allTracks(album.id)
                let folders = Set(tracks.map { ($0.path as NSString).deletingLastPathComponent })
                session.showInFinder(folders.sorted())
            }
        }
    }
}

/// For one or more tracks. Has no play commands (PLAY-003).
struct TrackCommands: View {
    let tracks: [LibraryTrack]
    let session: AppSession
    var showsFolderCommand = true

    var body: some View {
        if !tracks.isEmpty {
            Button("Edit Info…") { Task { await session.editInfo(tracks.map(\.id)) } }
            LanguageMenu(target: .tracks(tracks), session: session)
            if showsFolderCommand {
                Button("Reveal Track Folder in Browser") { session.showFolder(of: tracks) }
            }
            Button("Show in Finder") { session.showInFinder(tracks.map(\.path)) }
                .disabled(!tracks.allSatisfy { session.model.isAvailable($0.path) })
        }
    }
}

/// A list of names beside the albums of the chosen one, for artists and genres.
struct GroupsView: View {
    let section: BrowserSection
    let groups: [AlbumGroup]
    let session: AppSession

    /// Typing chooses by name, clicking by identity.
    private func find(_ choice: String?) -> AlbumGroup? {
        choice.flatMap { choice in
            groups.first { $0.id == choice } ?? groups.first { $0.name == choice }
        }
    }

    var body: some View {
        let choice = session.browser.selectedGroup[section]
        let selected = choice == nil ? groups.first : find(choice)
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                List(selection: Binding { selected?.id } set: { session.browser.choose($0, in: section) }) {
                    ForEach(groups) { group in
                        HStack {
                            Text(group.name).lineLimit(1)
                            if let artist = group.artist, artist.isFavorite {
                                Spacer()
                                Image(systemName: "heart.fill").font(.caption)
                                    .foregroundStyle(.secondary).accessibilityLabel("Favorite")
                            }
                        }
                        .contextMenu {
                            if let artist = group.artist {
                                ArtistCommands(artist: artist, session: session)
                            }
                        }
                    }
                }
                .onChange(of: choice) { _, new in
                    if let id = find(new)?.id { scroll.scrollTo(id) }
                }
            }
            .frame(width: 220)
            Divider()
            AlbumGrid(albums: selected?.albums ?? [], session: session) {
                if section == .artists, let selected { ArtistHeader(group: selected, session: session) }
            }
            .id(selected?.id)
        }
        .onChange(of: groups.map(\.name), initial: true) { _, names in
            session.browser.groupNames = names
        }
    }
}
