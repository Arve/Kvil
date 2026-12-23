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

    /// LIB-010, LIB-011. Kept between launches.
    var filter: LibraryFilter {
        didSet {
            defaults.set(filter.hidesLossy, forKey: Key.hidesLossy)
            defaults.set(filter.hidesSingles, forKey: Key.hidesSingles)
            Task { await reloadAlbums() }
        }
    }
    /// SRCH-003. Off by default.
    var usesRegexSearch: Bool { didSet { defaults.set(usesRegexSearch, forKey: Key.usesRegex) } }
    /// Grows when an album's cover changes, so that views load it again.
    private(set) var coverRevision: [Int64: Int] = [:]

    private enum Key {
        static let hidesLossy = "hidesLossy"
        static let hidesSingles = "hidesSingles"
        static let usesRegex = "usesRegexSearch"
    }
    private let defaults: UserDefaults
    @ObservationIgnored private let images = NSCache<NSString, NSImage>()
    @ObservationIgnored private var checked: [String: Date] = [:]
    private let databaseURL: URL
    private var library: Library?
    private var isStarted = false

    public init(
        databaseURL: URL = Library.defaultDatabaseURL, defaults: UserDefaults = .standard
    ) {
        self.databaseURL = databaseURL
        self.defaults = defaults
        filter = LibraryFilter(
            hidesLossy: defaults.bool(forKey: Key.hidesLossy),
            hidesSingles: defaults.bool(forKey: Key.hidesSingles))
        usesRegexSearch = defaults.bool(forKey: Key.usesRegex)
        images.totalCostLimit = 200_000_000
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
                    // Albums first, so a finished scan is never shown without its albums.
                    await self?.reloadAlbums()
                    self?.snapshot = snapshot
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
        (try? await library?.tracks(album: album.id, filter)) ?? []
    }

    private func reloadAlbums() async {
        guard let library else { return }
        let filter = filter
        guard let new = try? await library.albums(filter), filter == self.filter, new != albums
        else { return }
        albums = new
    }

    /// On network folders, looks for changes when an album is opened, but not too often (LIB-008).
    func opened(_ tracks: [LibraryTrack]) {
        let remote = snapshot.roots.filter { !$0.isLocal && $0.isOnline }
        let folders = Set(tracks.map { ($0.path as NSString).deletingLastPathComponent })
        for folder in folders where remote.contains(where: { (folder + "/").hasPrefix($0.path + "/") }) {
            guard checked[folder].map({ $0.timeIntervalSinceNow < -300 }) ?? true else { continue }
            checked[folder] = .now
            perform { await $0.checkFolder(folder) }
        }
    }

    // MARK: - Listening

    func recordPlay(_ track: Int64) { change { await $0.recordPlay(track) } }
    func setFavorite(_ album: LibraryAlbum, _ isFavorite: Bool) {
        change { await $0.setFavorite(album.id, isFavorite) }
    }

    private func change(_ action: @escaping @Sendable (Library) async -> Void) {
        guard let library else { return }
        Task {
            await action(library)
            await reloadAlbums()
        }
    }

    // MARK: - Search

    func search(_ text: String) async throws -> SearchResults {
        try await library?.search(text, usesRegex: usesRegexSearch, filter) ?? SearchResults()
    }

    func rememberChoice(_ hit: SearchHit, for text: String) {
        perform { await $0.rememberChoice(hit, for: text) }
    }

    // MARK: - Covers

    func coverData(_ album: Int64, _ size: CoverStore.Size) async -> Data? {
        await library?.covers.cover(album, size)
    }

    func cachedCover(_ album: Int64, _ size: CoverStore.Size) -> NSImage? {
        images.object(forKey: "\(album)-\(size.rawValue)" as NSString)
    }

    func cover(_ album: Int64, _ size: CoverStore.Size) async -> NSImage? {
        if let image = cachedCover(album, size) { return image }
        guard let data = await coverData(album, size), let image = NSImage(data: data) else {
            return nil
        }
        let pixels = size.rawValue
        images.setObject(
            image, forKey: "\(album)-\(pixels)" as NSString, cost: pixels * pixels * 4)
        return image
    }

    /// Looks at the files again, so an image added to the folder appears.
    func refreshCover(_ album: Int64) async {
        guard let library else { return }
        let old = await library.covers.cover(album, .grid)
        if await library.covers.cover(album, .grid, refresh: true) != old {
            _ = await library.covers.cover(album, .large, refresh: true)
            coverChanged(album)
        }
    }

    /// UI-022. A nil image removes the choice. Returns false if the file is not an image.
    func chooseCover(_ image: URL?, for album: Int64) async -> Bool {
        guard let library else { return false }
        if let image {
            guard await library.covers.choose(image, for: album) else { return false }
        } else {
            await library.covers.removeChoice(album)
        }
        coverChanged(album)
        return true
    }

    func hasChosenCover(_ album: Int64) async -> Bool {
        await library?.covers.hasChoice(album) ?? false
    }

    private func coverChanged(_ album: Int64) {
        for size in [CoverStore.Size.grid, .large] {
            images.removeObject(forKey: "\(album)-\(size.rawValue)" as NSString)
        }
        coverRevision[album, default: 0] += 1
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
    private static func open(_ url: URL) async throws -> Library {
        // macOS may empty the caches folder, which is fine for scaled covers.
        let isDefault = url == Library.defaultDatabaseURL
        return try Library(
            databaseURL: url,
            coverCacheURL: isDefault ? URL.cachesDirectory.appending(path: "Musica/Covers") : nil)
    }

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
