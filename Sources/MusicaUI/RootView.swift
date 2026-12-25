import AppKit
import MusicaLibrary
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
        @Bindable var browser = session.browser
        NavigationSplitView {
            List(selection: $browser.section) {
                item(.home)
                Section("Library") { ForEach(BrowserSection.library) { item($0) } }
                Section("Files") { ForEach(BrowserSection.files) { item($0) } }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } detail: {
            NavigationStack(path: $browser.path) {
                root
                    .playbackBar(session)
                    .navigationTitle(browser.searchText.isEmpty ? browser.section?.title ?? "" : "Search")
                    .navigationDestination(for: Route.self) { route in
                        destination(route).playbackBar(session)
                    }
            }
        }
        .searchable(
            text: $browser.searchText, isPresented: $browser.isSearching, placement: .toolbar,
            prompt: session.model.usesRegexSearch ? "Regular expression" : "Search")
        .onChange(of: browser.searchText) { browser.path = [] }
    }

    private func item(_ section: BrowserSection) -> some View {
        Label(section.title, systemImage: section.symbol).tag(section)
    }

    @ViewBuilder private var root: some View {
        if !session.browser.searchText.isEmpty {
            SearchView(session: session)
        } else {
            switch session.browser.section {
            case .home: HomeView(session: session)
            case .albums: grid(albums, empty: "No albums to show")
            case .artists:
                GroupsView(section: .artists, groups: AlbumGroup.artists(albums), session: session)
            case .genres:
                GroupsView(section: .genres, groups: AlbumGroup.genres(albums), session: session)
            case .recentlyPlayed:
                grid(
                    albums.recentlyPlayed,
                    empty: "Albums appear here once a track has played to its end")
            case .favorites:
                grid(albums.favorites, empty: "Add an album to Favorites to see it here")
            case .folders: FolderBrowserView(session: session, addFolders: addFolders)
            case nil: ContentUnavailableView("Choose a section", systemImage: "opticaldisc")
            }
        }
    }

    @ViewBuilder private func grid(_ albums: [LibraryAlbum], empty: String) -> some View {
        if albums.isEmpty {
            ContentUnavailableView(empty, systemImage: "opticaldisc")
        } else {
            AlbumGrid(albums: albums, session: session)
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .playing: PlayingView(session: session)
        case .album(let id, let track):
            if let album = albums.first(where: { $0.id == id }) {
                AlbumView(album: album, session: session, highlighted: track).id(route)
            } else {
                ContentUnavailableView(
                    "This album is hidden or no longer in the library", systemImage: "opticaldisc")
            }
        case .artist(let name):
            AlbumGrid(
                albums: AlbumGroup.artists(albums)
                    .first { $0.name.lowercased() == name.lowercased() }?.albums ?? [],
                session: session
            )
            .navigationTitle(name)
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
