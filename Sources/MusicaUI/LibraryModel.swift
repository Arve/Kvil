import AppKit
import MusicaLibrary
import Observation

/// Connects the views to the library. Lives as long as the app, not a window.
@MainActor
@Observable
public final class LibraryModel {
    public private(set) var snapshot = LibrarySnapshot()
    public private(set) var albums: [LibraryAlbum] = []
    public private(set) var openError: String?
    /// False until the first state arrives, so an empty library is not shown by mistake.
    public private(set) var isLoaded = false

    private let databaseURL: URL
    private var library: Library?
    private var isStarted = false

    public init(databaseURL: URL = Library.defaultDatabaseURL) {
        self.databaseURL = databaseURL
    }

    /// Opens the library once. Safe to call from every window.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        do {
            let library = try await Self.open(databaseURL)
            self.library = library
            Task { [weak self] in
                for await snapshot in await library.snapshots() {
                    self?.snapshot = snapshot
                    if let albums = try? await library.albums(), albums != self?.albums {
                        self?.albums = albums
                    }
                    self?.isLoaded = true
                }
            }
            observeVolumes(library)
            await library.start()
        } catch {
            openError = String(describing: error)
        }
    }

    func tracks(_ album: LibraryAlbum) async -> [LibraryTrack] {
        (try? await library?.tracks(album: album.id)) ?? []
    }

    func addFolders(_ urls: [URL]) {
        perform { library in for url in urls { await library.addRoot(url) } }
    }

    func removeFolder(_ root: LibraryRoot) { perform { await $0.removeRoot(root.id) } }
    func rescan() { perform { await $0.rescan() } }

    func answer(_ suggestion: GroupingSuggestion, accept: Bool) {
        perform { await $0.answer(suggestion, accept: accept) }
    }

    private func perform(_ action: @escaping @Sendable (Library) async -> Void) {
        guard let library else { return }
        Task { await action(library) }
    }

    @concurrent
    private static func open(_ url: URL) async throws -> Library { try Library(databaseURL: url) }

    private func observeVolumes(_ library: Library) {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            Task {
                for await _ in center.notifications(named: name).map({ _ in () }) {
                    await library.refreshRoots()
                }
            }
        }
    }
}
