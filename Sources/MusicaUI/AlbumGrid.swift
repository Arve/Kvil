import MusicaLibrary
import SwiftUI

struct AlbumGrid: View {
    let albums: [LibraryAlbum]
    let session: AppSession

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 20)], spacing: 24) {
                ForEach(albums) { AlbumTile(album: $0, session: session) }
            }
            .padding(20)
        }
    }
}

struct AlbumTile: View {
    let album: LibraryAlbum
    let session: AppSession
    @ViewState private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { session.browser.open(.album(album.id)) } label: {
                CoverView(album, .grid, model: session.model)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(PlaybackText.title(album)), \(PlaybackText.artist(album))")
            .overlay(alignment: .bottomTrailing) {
                if isHovered {
                    Button("Play", systemImage: "play.circle.fill") {
                        Task { await session.play(album) }
                    }
                    .labelStyle(.iconOnly).font(.largeTitle).buttonStyle(.plain)
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                    .padding(8).help("Play")
                }
            }
            HStack(spacing: 4) {
                Text(PlaybackText.title(album)).lineLimit(1)
                if album.isFavorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Favorite")
                }
            }
            Text(PlaybackText.artist(album)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .onHover { isHovered = $0 }
        .contextMenu { AlbumCommands(album: album, session: session) }
    }
}

/// Shared by the grid and the album view.
struct AlbumCommands: View {
    let album: LibraryAlbum
    let session: AppSession

    var body: some View {
        Button("Play") { Task { await session.play(album) } }
        if !album.isSingle {
            Button("Add to Queue") { Task { await session.addToQueue(album) } }
        }
        Divider()
        Button(album.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            session.model.setFavorite(album, !album.isFavorite)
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

    private var selection: String? { session.browser.selectedGroup[section] ?? groups.first?.name }

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                List(selection: Binding { selection } set: { session.browser.selectedGroup[section] = $0 }) {
                    ForEach(groups) { Text($0.name).lineLimit(1).tag($0.name) }
                }
                .onChange(of: session.browser.selectedGroup[section]) { _, name in
                    if let name { scroll.scrollTo(name) }
                }
            }
            .frame(width: 220)
            Divider()
            AlbumGrid(albums: groups.first { $0.name == selection }?.albums ?? [], session: session)
                .id(selection)
        }
        .onChange(of: groups.map(\.name), initial: true) { _, names in
            session.browser.groupNames = names
        }
    }
}
