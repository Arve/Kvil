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
            List(BrowserSection.allCases, selection: $browser.section) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } detail: {
            NavigationStack(path: $browser.path) {
                root
                    .navigationTitle(browser.searchText.isEmpty ? browser.section?.title ?? "" : "Search")
                    .navigationDestination(for: Route.self) { route in destination(route) }
            }
        }
        .searchable(
            text: $browser.searchText, isPresented: $browser.isSearching, placement: .toolbar,
            prompt: session.model.usesRegexSearch ? "Regular expression" : "Search")
        .onChange(of: browser.searchText) { browser.path = [] }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar(session: session) }
    }

    @ViewBuilder private var root: some View {
        if !session.browser.searchText.isEmpty {
            SearchView(session: session)
        } else {
            switch session.browser.section {
            case .albums: grid(albums, empty: "No albums to show")
            case .artists:
                GroupsView(section: .artists, groups: AlbumGroup.artists(albums), session: session)
            case .genres:
                GroupsView(section: .genres, groups: AlbumGroup.genres(albums), session: session)
            case .recentlyPlayed:
                grid(
                    albums.filter { $0.lastPlayed != nil }.sorted { $0.lastPlayed! > $1.lastPlayed! },
                    empty: "Albums appear here once a track has played to its end")
            case .favorites:
                grid(albums.filter(\.isFavorite), empty: "Add an album to Favorites to see it here")
            case .library: LibraryStatusView(model: session.model, addFolders: addFolders)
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
