import MusicaLibrary
import MusicaPlayback
import SwiftUI

public struct RootView: View {
    private let model: LibraryModel
    private let player: Player
    @ViewState private var selection: BrowserItem? = .library
    @ViewState private var isChoosingFolders = false

    public init(model: LibraryModel, player: Player) {
        self.model = model
        self.player = player
    }

    public var body: some View {
        content
            .frame(minWidth: 640, minHeight: 420)
            .fileImporter(
                isPresented: $isChoosingFolders, allowedContentTypes: [.folder],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result { model.addFolders(urls) }
            }
            .task { await model.start() }
    }

    @ViewBuilder private var content: some View {
        if let error = model.openError {
            ContentUnavailableView(
                "The library cannot be opened", systemImage: "exclamationmark.triangle",
                description: Text(error))
        } else if !model.isLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.snapshot.roots.isEmpty {
            ContentUnavailableView {
                Label(AppIdentity.name, systemImage: "opticaldisc")
            } description: {
                Text("Choose the folders that hold your music. Your files are never changed.")
            } actions: {
                Button("Add Music Folders…") { isChoosingFolders = true }
            }
        } else {
            browser
        }
    }

    private var browser: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Library", systemImage: "music.note.house").tag(BrowserItem.library)
                Section("Albums") {
                    ForEach(model.albums) { album in
                        VStack(alignment: .leading) {
                            Text(PlaybackText.title(album)).lineLimit(1)
                            Text(PlaybackText.artist(album)).font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        .tag(BrowserItem.album(album.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 280)
        } detail: {
            detail
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlaybackBar(player: player) { selection = .album($0) }
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .library:
            LibraryStatusView(model: model) { isChoosingFolders = true }
        case .album(let id):
            if let album = model.albums.first(where: { $0.id == id }) {
                AlbumView(album: album, model: model, player: player).id(id)
            } else {
                ContentUnavailableView("This album is no longer in the library", systemImage: "opticaldisc")
            }
        case nil:
            ContentUnavailableView("Choose an album", systemImage: "opticaldisc")
        }
    }
}

enum BrowserItem: Hashable {
    case library
    case album(Int64)
}
