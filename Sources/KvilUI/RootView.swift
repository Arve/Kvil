import AppKit
import KvilLibrary
import SwiftUI

public struct RootView: View {
    private let session: AppSession
    @ViewState private var isChoosingFolders = false
    private var model: LibraryModel { session.model }

    public init(session: AppSession) { self.session = session }

    public var body: some View {
        content
            .frame(minWidth: 760, minHeight: 480)
            .background(WindowReader { session.attach($0) })
            .fileImporter(
                isPresented: $isChoosingFolders, allowedContentTypes: [.folder],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result { model.addFolders(urls) }
            }
            .sheet(item: Bindable(session).editor) { InfoEditorView(editor: $0, session: session) }
            .sheet(item: Bindable(session).languageTarget) { LanguagePicker(target: $0, session: session) }
            .savedSearchDialogs(session)
            .task { await model.start() }
    }

    @ViewBuilder private var content: some View {
        if let error = model.openError {
            ContentUnavailableView(
                "The library cannot be opened", systemImage: "exclamationmark.triangle",
                description: Text(StoredText.translated(error)))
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
        } else if session.browser.isNowPlaying {
            NowPlayingView(session: session)
        } else {
            BrowserView(session: session) { isChoosingFolders = true }
        }
    }
}

private struct BrowserView: View {
    let session: AppSession
    let addFolders: () -> Void
    private var albums: [LibraryAlbum] { session.model.albums }

    var body: some View {
        @Bindable var session = session
        NavigationSplitView {
            List(selection: $session.sidebarRow) {
                item(.home)
                item(.search)
                Section("Library") { ForEach(BrowserSection.library) { item($0) } }
                if !session.model.savedSearches.isEmpty {
                    Section("Saved Searches") {
                        ForEach(session.model.savedSearches) { search in
                            Label(search.name, systemImage: "bookmark")
                                .contextMenu { SavedSearchCommands(search: search, session: session) }
                                .tag(SidebarRow.saved(search.id))
                        }
                    }
                }
                Section("Files") { ForEach(BrowserSection.files) { item($0) } }
            }
            .onChosenRowClick { session.showChosenRow() }
            .albumArtStatus(session.artFinder, session.queueNotice, session.artSaver)
            .navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } detail: {
            NavigationStack(path: $session.openPages) {
                root
                    .playbackBar(session)
                    .navigationTitle(session.browser.section?.title ?? "")
                    .navigationDestination(for: Route.self) { route in
                        destination(route).playbackBar(session)
                    }
            }
        }
        .modifier(ToolbarSearch(session: session))
        .task(id: session.sidebarRow) { await session.settleRow() }
    }

    private func item(_ section: BrowserSection) -> some View {
        Label(section.title, systemImage: section.symbol).tag(SidebarRow.section(section))
    }

    @ViewBuilder private var root: some View {
        switch session.browser.section {
        case .home: HomeView(session: session)
        case .search: SearchView(session: session)
        case .albums: grid(albums, empty: "No albums to show")
        case .artists:
            GroupsView(section: .artists, groups: session.model.artistGroups, session: session)
        case .genres:
            GroupsView(section: .genres, groups: AlbumGroup.genres(albums), session: session)
        case .recentlyPlayed:
            grid(
                albums.recentlyPlayed,
                empty: "Albums appear here once a track has played to its end")
        case .favorites:
            FavoritesView(session: session)
        case .folders: FolderBrowserView(session: session, addFolders: addFolders)
        case nil: ContentUnavailableView("Choose a section", systemImage: "opticaldisc")
        }
    }

    @ViewBuilder private func grid(_ albums: [LibraryAlbum], empty: LocalizedStringResource) -> some View {
        if albums.isEmpty {
            ContentUnavailableView(String(localized: empty), systemImage: "opticaldisc")
        } else {
            AlbumGrid(albums: albums, session: session)
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .playing: PlayingView(session: session)
        case .results: SearchView(session: session)
            .navigationTitle(session.openSavedSearch?.name ?? String(localized: "Search"))
        case .album(let id, let track):
            if let album = albums.first(where: { $0.id == id }) {
                AlbumView(album: album, session: session, highlighted: track).id(route)
            } else {
                ContentUnavailableView(
                    "This album is hidden or no longer in the library", systemImage: "opticaldisc")
            }
        case .artistID(let id): artist { $0.artist?.id == id }
        case .genre(let name):
            AlbumGrid(albums: albums.filter { $0.has(genre: name) }, session: session) {
                Text(name).font(.title.bold())
            }
            .navigationTitle(name)
        case .recentlyAdded:
            grid(albums.recentlyAdded, empty: "No albums to show").navigationTitle("Recently Added")
        case .artist(let name): artist { $0.name.lowercased() == name.lowercased() }
        }
    }

    @ViewBuilder private func artist(_ isWanted: (AlbumGroup) -> Bool) -> some View {
        if let group = session.model.artistGroups.first(where: isWanted) {
            AlbumGrid(albums: group.albums, session: session) {
                ArtistHeader(group: group, session: session)
            }
            .navigationTitle(group.name)
        } else {
            ContentUnavailableView(
                "This artist is hidden or no longer in the library", systemImage: "opticaldisc")
        }
    }
}

extension View {
    /// Every page has its own bar. macOS draws opened pages on top of anything that floats over the
    /// whole navigation stack, which would hide a shared one.
    fileprivate func playbackBar(_ session: AppSession) -> some View {
        fixedBar { PlaybackBar(session: session) }
    }

    /// Keeps a bar at the bottom of the window (UI-037). A page with only a message is no taller
    /// than the message, so the page has to fill the window first.
    func fixedBar(@ViewBuilder _ bar: () -> some View) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0, content: bar)
    }
}

/// Reports the window the view is in.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    final class View: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() { found?(window) }
    }
    func makeNSView(context: Context) -> View {
        let view = View()
        view.found = found
        return view
    }
    func updateNSView(_ view: View, context: Context) {}
}
