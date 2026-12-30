import KvilLibrary
import KvilPlayback
import SwiftUI

/// The album art, what is known about the album, and its buttons. The same on the page of the album
/// and for the album that plays in Now Playing (UI-038).
struct AlbumHeader: View {
    let album: LibraryAlbum
    let session: AppSession
    let formats: [String]
    let hasTracks: Bool
    /// Of the page.
    let width: CGFloat
    /// The title leads to the page of the album, and the controls are always there.
    var isNowPlaying = false
    @ViewState private var isChoosingCover = false
    @ViewState private var hasChosenCover = false
    @ViewState private var hasFoundArt = false
    @ViewState private var coverProblem = false
    @ViewState private var isDropTarget = false
    @ViewState private var droppedArt: DroppedArt?
    @ViewState private var currentArt: NSImage?
    @ViewState private var loudness: AlbumLoudness?

    private var model: LibraryModel { session.model }
    private var player: Player { session.player }
    private var isPlaying: Bool {
        isNowPlaying || player.state != .stopped && player.queue.current?.album.id == album.id
    }

    var body: some View {
        HStack(alignment: .center, spacing: 32) {
            CoverView(album, .large, model: model)
                .overlay {
                    if isDropTarget { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 4) }
                }
                .overlay { ArtDropArea(isTargeted: $isDropTarget) { ask(about: $0) } }
                .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                .frame(width: min(270, max(170, width * 0.36)))
                .contextMenu { coverCommands }
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if isNowPlaying {
                        Button(PlaybackText.title(album)) { session.browser.showAlbum(album.id) }
                            .buttonStyle(.plain).help("Show the album")
                    } else {
                        Text(PlaybackText.title(album))
                    }
                }
                .font(.title.bold()).lineLimit(3)
                Button(PlaybackText.artist(album)) {
                    if let route = Route.artist(of: album) { session.browser.open(route) }
                }
                .buttonStyle(.plain).font(.title2).foregroundStyle(.tint)
                .disabled(album.artist == nil)
                Text(PlaybackText.details(album, formats: formats))
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                ForEach(
                    PlaybackText.remarks(album) + [PlaybackText.remark(loudness)].compactMap { $0 },
                    id: \.self
                ) {
                    Text($0).font(.caption).foregroundStyle(.secondary)
                }
                RatingStars(album: album, model: model).padding(.top, 6)
                // Controls for what is playing belong here only if that is this album (UI-027).
                if isPlaying { LargeControls(player: player).padding(.top, 12) }
                actions.padding(.top, 16)
                if coverProblem {
                    Label("That file could not be used as album art.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { hasChosenCover = await model.hasChosenCover(album.id) }
        .task(id: model.snapshot.loudness.failureCount) { loudness = await model.loudness(album.id) }
        .task(id: model.coverRevision[album.id]) { hasFoundArt = await model.hasFoundArt(album.id) }
        .fileImporter(isPresented: $isChoosingCover, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task { await setCover(url) }
        }
        .sheet(item: $droppedArt) { art in
            ArtQuestion(art: art, current: currentArt) {
                Task {
                    coverProblem = !(await model.chooseCover(art.data, for: album.id))
                    hasChosenCover = await model.hasChosenCover(album.id)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if !isPlaying {
                Button { Task { await session.play(album, from: nil, opensAlbum: false) } } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.title3.weight(.semibold)).frame(width: 110)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(!hasTracks)
            }
            Group {
                if !album.isSingle {
                    Button {
                        Task { await session.addToQueue(album) }
                    } label: { Self.label("Add to Queue", "text.append") }
                    .help("Add to Queue").disabled(!hasTracks)
                }
                Button { model.setFavorite(album, !album.isFavorite) } label: {
                    Self.label(
                        album.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        album.isFavorite ? "heart.fill" : "heart")
                }
                .help(album.isFavorite ? "Remove from Favorites" : "Add to Favorites")
                Menu { coverCommands } label: { Self.label("Album Art", "photo") }
                    .menuIndicator(.hidden).help("Album Art")
                Menu {
                    AlbumOrganisingCommands(album: album, session: session)
                } label: { Self.label("More", "ellipsis") }
                .menuIndicator(.hidden).help("More")
            }
            .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
        }
        .controlSize(.extraLarge)
    }

    /// A round button is as large as its symbol, and the dots of "More" are low. So all get the same room.
    private static func label(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).frame(width: 14, height: 14) }
    }

    @ViewBuilder private var coverCommands: some View {
        Button("Choose Album Art…") { isChoosingCover = true }
        WebArtMenu(album: album, search: session.webArt)
        Button("Remove Chosen Album Art") { Task { await setCover(nil) } }.disabled(!hasChosenCover)
        Divider()
        FindAlbumArtButton(album: album, finder: session.artFinder)
        Button("Remove Found Album Art") { Task { await model.removeFoundArt(album.id) } }
            .disabled(!hasFoundArt)
    }

    private func ask(about dropped: NSPasteboard) {
        let image = ArtDrop.image(from: dropped)
        Task {
            let art = await DroppedArt.read(await image.value)
            coverProblem = art == nil
            currentArt = await model.cover(album.id, .large)
            droppedArt = art
        }
    }

    private func setCover(_ image: URL?) async {
        coverProblem = !(await model.chooseCover(image, for: album.id))
        hasChosenCover = await model.hasChosenCover(album.id)
    }
}
