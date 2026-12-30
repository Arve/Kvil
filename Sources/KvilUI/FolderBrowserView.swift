import KvilLibrary
import SwiftUI

/// The selected music folders as a tree, beside what is in them (UI-011).
struct FolderBrowserView: View {
    let session: AppSession

    private var browser: Browser { session.browser }
    private static let overview = Browser.overviewRow

    var body: some View {
        HStack(spacing: 0) {
            tree.frame(width: 280)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            Button("Add Folders", systemImage: "plus") { session.chooseFolders() }
                .help("Add Music Folders…")
        }
        .task(id: session.model.revision) {
            if let tree = await session.model.folderTree() { browser.setTree(tree) }
        }
        .confirmationDialog(
            browser.groupingRequest.map(FolderText.question) ?? "",
            isPresented: Binding { browser.groupingRequest != nil } set: {
                if !$0 { browser.groupingRequest = nil }
            },
            presenting: browser.groupingRequest
        ) { request in
            Button(FolderText.choice(request.kind)) { session.model.group(request) }
        } message: {
            Text(FolderText.explanation($0))
        }
    }

    /// The overview is a row, but not a folder.
    private var selection: Binding<Set<String>> {
        Binding {
            browser.selectedFolders.isEmpty ? [Self.overview] : browser.selectedFolders
        } set: {
            browser.choose(folderRows: $0)
        }
    }

    private var tree: some View {
        ScrollViewReader { scroll in
            List(selection: selection) {
                Label("Overview", systemImage: "info.circle").tag(Self.overview)
                    .listRowSeparator(.hidden)
                Section("Folders") {
                    ForEach(browser.tree.rows(expanded: browser.expandedFolders)) { node in
                        FolderTreeRow(
                            node: node, showsPath: browser.tree.needsPath(node),
                            isExpanded: browser.expandedFolders.contains(node.path)
                        ) { toggle(node.path) }
                        .listRowSeparator(.hidden)
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { picked in
                let folders = picked.subtracting([Self.overview])
                if !folders.isEmpty { FolderCommands(folders: folders, session: session) }
            } primaryAction: { picked in
                for path in picked { toggle(path) }
            }
            .onKeyPress(.rightArrow) { setExpanded(true) }
            .onKeyPress(.leftArrow) { setExpanded(false) }
            .onChange(of: browser.selectedFolders, initial: true) { _, folders in
                if folders.count == 1, let folder = folders.first { scroll.scrollTo(folder) }
            }
        }
    }

    private func toggle(_ path: String) {
        guard browser.tree.nodes[path]?.children.isEmpty == false else { return }
        browser.expandedFolders.formSymmetricDifference([path])
    }

    private func setExpanded(_ isExpanded: Bool) -> KeyPress.Result {
        guard !browser.selectedFolders.isEmpty else { return .ignored }
        if isExpanded {
            browser.expandedFolders.formUnion(browser.selectedFolders)
        } else {
            browser.expandedFolders.subtract(browser.selectedFolders)
        }
        return .handled
    }

    @ViewBuilder private var detail: some View {
        if browser.selectedFolders.isEmpty {
            LibraryStatusView(
                model: session.model, removedFromQueue: session.queueNotice.titles, addFolders: session.chooseFolders,
                saver: session.artSaver, showInFinder: session.showInFinder)
        } else {
            FolderDetailView(folders: browser.selectedFolders, session: session)
        }
    }
}

private struct FolderTreeRow: View {
    let node: FolderTree.Node
    let showsPath: Bool
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button("Show subfolders", systemImage: "chevron.right", action: toggle)
                .labelStyle(.iconOnly).buttonStyle(.plain).font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12)
                .opacity(node.children.isEmpty ? 0 : 1).disabled(node.children.isEmpty)
                .help("Show subfolders")
            // Not on the whole row, because it would replace the other tooltips.
            HStack(spacing: 6) {
                Image(systemName: node.isOffline && node.root != nil ? "externaldrive.badge.xmark" : "folder")
                    .foregroundStyle(node.isOffline ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.name).lineLimit(1)
                    if let caption = FolderText.caption(node, showsPath: showsPath) {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect).help(node.path)
            if let mark = node.mark {
                Image(systemName: FolderText.symbol(mark)).foregroundStyle(.secondary)
                    .help(FolderText.mark(mark)).accessibilityLabel(FolderText.mark(mark))
            }
        }
        .padding(.leading, CGFloat(node.depth) * 14)
    }
}

/// UI-012, UI-015
private struct FolderCommands: View {
    let folders: Set<String>
    let session: AppSession

    var body: some View {
        GroupingCommands(folders: folders, session: session)
        Divider()
        Button("Find Missing Album Art") { session.findAlbumArt(in: folders) }
        Button("Save Album Art in Folders…") { session.saveAlbumArt(in: folders) }
            .disabled(session.artSaver.isRunning)
        LanguageMenu(target: .folders(session.browser.tree.musicFolders(in: folders)), session: session)
        Divider()
        Button("Show in Finder") { session.showInFinder(folders.sorted()) }
            .disabled(!folders.allSatisfy(session.model.isAvailable))
    }
}

private struct GroupingCommands: View {
    let folders: Set<String>
    let session: AppSession

    /// The decision that all of the selected music folders have in common.
    private var current: FolderRule.Kind?? {
        let tree = session.browser.tree
        let kinds = Set(tree.musicFolders(in: folders).map { tree.nodes[$0]?.mark?.kind })
        return kinds.count == 1 ? .some(kinds.first!) : nil
    }

    var body: some View {
        let current = current
        ForEach(FolderText.choices, id: \.self) { kind in
            Toggle(
                FolderText.choice(kind),
                isOn: Binding { current == .some(kind) } set: { _ in session.group(folders, as: kind) })
        }
    }
}

/// The tracks in the selected folders by album, or the albums below them.
private struct FolderDetailView: View {
    let folders: Set<String>
    let session: AppSession
    @ViewState private var contents: [FolderAlbum] = []
    @ViewState private var loaded: Set<String>?
    @ViewState private var below: Set<Int64> = []
    @ViewState private var selection: Set<Int64> = []

    private struct Reload: Hashable {
        var folders: Set<String>
        /// Differs from `folders` once the tree is known.
        var musicFolders: Set<String>
        var revision: Int
    }
    private var reload: Reload {
        Reload(
            folders: folders, musicFolders: tree.musicFolders(in: folders),
            revision: session.model.revision)
    }
    private var tree: FolderTree { session.browser.tree }
    private var tracks: [LibraryTrack] { contents.flatMap(\.tracks) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            Divider()
            if loaded != folders || tree.roots.isEmpty {
                Color.clear
            } else if contents.isEmpty {
                albumsBelow
            } else {
                trackList
            }
        }
        .task(id: reload) {
            let direct = await session.model.contents(folders)
            var ids: Set<Int64> = []
            if direct.isEmpty {
                let all = await session.model.contents(reload.musicFolders)
                ids = Set(all.flatMap(\.tracks).compactMap(\.albumID))
            }
            guard !Task.isCancelled else { return }
            (contents, below, loaded) = (direct, ids, folders)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold()).lineLimit(2)
                if folders.count == 1, let path = folders.first {
                    Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text(LibraryText.count(tree.trackCount(in: folders), "track", "tracks"))
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(marks, id: \.self) { Text($0).font(.callout) }
            }
            Spacer()
            Menu("Grouping") { GroupingCommands(folders: folders, session: session) }
                .fixedSize()
                .help("How these folders are grouped into albums")
        }
    }

    private var title: String {
        folders.count == 1
            ? (folders.first! as NSString).lastPathComponent
            : LibraryText.count(folders.count, "folder", "folders")
    }

    private var marks: [String] {
        Set(folders.compactMap { tree.nodes[$0]?.mark }.map(FolderText.mark)).sorted()
    }

    private var trackList: some View {
        List(selection: $selection) {
            ForEach(contents) { group in
                Section {
                    ForEach(group.tracks) { track in
                        TrackRow(
                            track: track, albumArtist: group.album?.artist,
                            isCurrent: session.player.queue.currentTrack?.id == track.id,
                            showsFormat: false, session: session, showsFolderCommand: false)
                    }
                } header: {
                    AlbumHeading(album: group.album, session: session)
                }
            }
        }
        // Double-click plays the album from here, as on its own page (PLAY-004).
        .contextMenu(forSelectionType: Int64.self) { picked in
            TrackCommands(
                tracks: tracks.filter { picked.contains($0.id) }, session: session,
                showsFolderCommand: false)
        } primaryAction: { picked in
            if let id = picked.first { play(id) }
        }
    }

    private func play(_ id: Int64) {
        guard let album = tracks.first(where: { $0.id == id })?.albumID else { return }
        Task {
            guard let album = await session.model.album(album) else { return }
            await session.play(
                album, from: id, opensAlbum: session.model.albums.contains { $0.id == album.id })
        }
    }

    @ViewBuilder private var albumsBelow: some View {
        let albums = session.model.albums.filter { below.contains($0.id) }
        if !albums.isEmpty {
            AlbumGrid(albums: albums, session: session)
        } else {
            ContentUnavailableView(
                below.isEmpty ? "No music in this folder" : "The filters hide everything in this folder",
                systemImage: "folder")
        }
    }
}

private struct AlbumHeading: View {
    let album: LibraryAlbum?
    let session: AppSession

    var body: some View {
        if let album {
            Button { session.browser.open(.album(album.id)) } label: {
                HStack(spacing: 10) {
                    CoverView(album, .grid, model: session.model).frame(width: 36)
                    VStack(alignment: .leading) {
                        Text(PlaybackText.title(album)).font(.headline)
                        Text(PlaybackText.artist(album)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).help("Open the album")
            .contextMenu { AlbumCommands(album: album, session: session) }
        } else {
            Text("Not in an album").font(.headline)
        }
    }
}
