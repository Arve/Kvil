import AppKit
import KvilLibrary
import KvilPlayback
import Observation

/// Connects the views to the library. Lives as long as the app, not a window.
@MainActor
@Observable
public final class LibraryModel {
    public private(set) var snapshot = LibrarySnapshot()
    public private(set) var albums: [LibraryAlbum] = []
    private(set) var artists: [LibraryArtist] = []
    /// Artists that must not be recommended (REC-014).
    private(set) var unwantedArtists: Set<Int64> = []
    /// The albums by artist.
    private(set) var artistGroups: [AlbumGroup] = []
    /// Albums that Home suggests less often (REC-011).
    private(set) var suggestedLess: Set<Int64> = []
    /// Languages in use, by name (META-026).
    private(set) var usedLanguages: [String] = []
    public private(set) var openError: String?
    /// False until the first state arrives, so an empty library is not shown by mistake.
    public private(set) var isLoaded = false
    /// Grows whenever the library may have changed, also when the counts stay the same.
    private(set) var revision = 0
    /// Raised when the user has chosen a tempo, so that the playing picture follows it.
    private(set) var tempoRevision = 0
    /// By name (SRCH-014).
    private(set) var savedSearches: [SavedSearch] = []

    /// LIB-010, LIB-011. Kept between launches.
    var filter: LibraryFilter {
        didSet {
            defaults.set(filter.hidesLossy, forKey: Key.hidesLossy)
            defaults.set(filter.hidesSingles, forKey: Key.hidesSingles)
            Task { await reloadAlbums() }
        }
    }
    var pausesMeasuring: Bool {
        didSet {
            defaults.set(pausesMeasuring, forKey: Key.pausesMeasuring)
            let isPaused = pausesMeasuring
            perform { await $0.setMeasuringPaused(isPaused) }
        }
    }
    /// SRCH-003. Off by default.
    /// What Kvil turns albums down to, for `attenuation` in a search.
    @ObservationIgnored var loudnessTarget: () -> Double = { Normalization().target }
    /// Grows when an album's cover changes, so that views load it again.
    private(set) var coverRevision: [Int64: Int] = [:]

    private enum Key {
        static let hidesLossy = "hidesLossy"
        static let hidesSingles = "hidesSingles"
        static let pausesMeasuring = "pausesMeasuring"
    }
    private let defaults: UserDefaults
    @ObservationIgnored private let images = NSCache<NSString, NSImage>()
    @ObservationIgnored private var checked: [String: Date] = [:]
    let databaseURL: URL
    private let measuresLoudness: Bool
    private let writesSidecars: Bool
    private var library: Library?
    @ObservationIgnored private var savingListens: Task<Void, Never>?
    private var isStarted = false

    public init(
        databaseURL: URL = Library.defaultDatabaseURL, defaults: UserDefaults = .standard,
        measuresLoudness: Bool = false, writesSidecars: Bool = false
    ) {
        self.databaseURL = databaseURL
        self.measuresLoudness = measuresLoudness
        self.writesSidecars = writesSidecars
        pausesMeasuring = defaults.bool(forKey: Key.pausesMeasuring)
        self.defaults = defaults
        filter = LibraryFilter(
            hidesLossy: defaults.bool(forKey: Key.hidesLossy),
            hidesSingles: defaults.bool(forKey: Key.hidesSingles))
        images.totalCostLimit = 200_000_000
    }

    /// Opens the library once. Safe to call from every window.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        do {
            let library = try await Self.open(databaseURL, measuresLoudness, writesSidecars)
            if pausesMeasuring { await library.setMeasuringPaused(true) }
            self.library = library
            Task { [weak self] in
                for await snapshot in await library.snapshots() {
                    // Albums first, so a finished scan is never shown without its albums.
                    let isChanged = snapshot.revision != self?.snapshot.revision
                    if isChanged { await self?.reloadAlbums() }
                    self?.snapshot = snapshot
                    if isChanged { self?.revision += 1 }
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

    /// Every track of the album, also those that the filters hide.
    func allTracks(_ album: Int64) async -> [LibraryTrack] {
        (try? await library?.tracks(album: album)) ?? []
    }

    /// The tracks that are still in the library, with their albums. Tracks of a folder that is
    /// offline are still there. Nil if the library does not answer.
    func albums(ofTracks ids: [Int64]) async -> [Int64: Int64?]? {
        try? await library?.albums(ofTracks: ids)
    }

    /// Also finds albums that the filters hide.
    func album(_ id: Int64) async -> LibraryAlbum? {
        try? await library?.albums().first { $0.id == id }
    }

    // MARK: - Similar albums

    func similarAlbums(to album: LibraryAlbum) async -> SimilarAlbums {
        await library?.similarAlbums(to: album.id) ?? SimilarAlbums()
    }

    /// REC-005. Returns what is similar afterwards.
    func setNotSimilar(
        _ album: LibraryAlbum, _ other: LibraryAlbum, _ isNotSimilar: Bool
    ) async -> SimilarAlbums {
        await library?.setNotSimilar(album.id, other.id, isNotSimilar)
        return await similarAlbums(to: album)
    }

    // MARK: - Suggestions

    /// For the row in Home, best first.
    func suggestions(now: Date, seed: UInt64) async -> [Int64] {
        await library?.suggestions(filter, now: now, seed: seed) ?? []
    }
    func suggestionsSeen(_ albums: Set<Int64>, at date: Date) {
        perform { await $0.suggestionsSeen(albums, at: date) }
    }
    /// REC-011
    func setSuggestedLess(_ album: LibraryAlbum, _ isLess: Bool) {
        change { await $0.setSuggestedLess(album.id, isLess) }
    }

    // MARK: - Loudness

    /// `isWanted` measures the album next, if it still has to be.
    func loudness(_ album: Int64, isWanted: Bool = false) async -> AlbumLoudness? {
        await library?.loudness(album, isWanted: isWanted)
    }
    func setPlaying(_ isPlaying: Bool) { perform { await $0.setPlaying(isPlaying) } }

    // MARK: - Folders and corrections

    /// False while the drive or share that holds the file is unavailable (UI-018).
    func isAvailable(_ path: String) -> Bool {
        !snapshot.roots.contains {
            !$0.isOnline && (path == $0.path || path.hasPrefix($0.path + "/"))
        }
    }

    /// Nil if the folders cannot be read now.
    func folderTree() async -> FolderTree? {
        guard let library, let folders = try? await library.folders() else { return nil }
        return await Self.tree(snapshot.roots, folders)
    }

    @concurrent
    private static func tree(_ roots: [LibraryRoot], _ folders: [LibraryFolder]) async -> FolderTree {
        FolderTree(roots: roots, folders: folders)
    }

    /// Tracks directly in the folders with their albums. The filters do not apply here, because
    /// the browser shows what is in a folder.
    func contents(_ folders: Set<String>) async -> [FolderAlbum] {
        guard let library, let tracks = try? await library.tracks(folders: folders),
            let albums = try? await library.albums()
        else { return [] }
        return FolderAlbum.group(tracks, albums)
    }

    func details(_ tracks: [Int64]) async -> [TrackDetails] {
        (try? await library?.details(tracks)) ?? []
    }

    func correct(_ tracks: [Int64], _ changes: [CorrectableField: Correction]) {
        change { await $0.correct(tracks, changes) }
    }

    func tempo(_ track: Int64) async -> TrackTempo? { try? await library?.tempo(track) }

    /// META-032. Nil goes back to the measured tempo.
    func setTempo(_ track: Int64, _ tempo: Double?) {
        guard let library else { return }
        Task {
            await library.setTempo(track, tempo)
            tempoRevision += 1
        }
    }

    func group(_ request: GroupingRequest) {
        change { library in
            if let kind = request.kind {
                await library.overrideGrouping(of: request.folders, as: kind)
            } else {
                await library.resetGrouping(of: request.folders)
            }
        }
    }

    private func reloadAlbums() async {
        guard let library else { return }
        await reloadSavedSearches()
        if let less = try? await library.suggestedLess(), less != suggestedLess { suggestedLess = less }
        let filter = filter
        guard let new = try? await library.albums(filter), let newArtists = try? await library.artists(),
            filter == self.filter, new != albums || newArtists != artists
        else { return }
        (albums, artists) = (new, newArtists)
        artistGroups = AlbumGroup.artists(new, newArtists)
        let unwanted = Set(newArtists.filter(\.isNeverRecommended).map(\.id))
        if unwanted != unwantedArtists { unwantedArtists = unwanted }
        let used = LanguageText.sorted(Set(new.flatMap(\.allLanguages)).subtracting([AlbumLanguages.instrumental]))
        if used != usedLanguages { usedLanguages = used }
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

    /// Looks whether the files are still there. Does nothing for folders that are offline.
    func check(_ tracks: [PlayableTrack]) {
        let folders = Set(tracks.map { $0.url.deletingLastPathComponent().path })
        perform { library in for folder in folders { await library.checkFolder(folder) } }
    }

    // MARK: - Listening

    func recordPlay(_ track: Int64) { change { await $0.recordPlay(track) } }

    /// One after another, so that the last state is the one that is kept. Nothing on the screen
    /// depends on it.
    func saveListen(_ listen: AlbumListen) {
        guard let library else { return }
        savingListens = Task { [savingListens] in
            await savingListens?.value
            await library.saveListen(listen)
        }
    }
    func setFavorite(_ album: LibraryAlbum, _ isFavorite: Bool) {
        change { await $0.setFavorite(album.id, isFavorite) }
    }

    /// UI-044
    func toggleRating(_ album: LibraryAlbum, _ stars: Int) {
        change { await $0.toggleRating(album.id, stars) }
    }

    /// META-026
    func setLanguage(_ change: LanguageChange, of target: LanguageTarget) {
        self.change { library in
            switch target {
            case .album(let album): await library.setLanguage(change, of: [album.id], isOwn: true)
            case .tracks(let tracks): await library.setLanguage(change, ofTracks: Set(tracks.map(\.id)))
            case .artist(let artist):
                // Also albums that the filters hide.
                let albums = (try? await library.albums()) ?? []
                await library.setLanguage(
                    change, of: Set(albums.filter { $0.artistID == artist.id }.map(\.id)), isOwn: false)
            case .folders(let folders):
                let tracks = (try? await library.tracks(folders: folders)) ?? []
                await library.setLanguage(change, of: Set(tracks.compactMap(\.albumID)), isOwn: false)
            }
        }
    }

    func setFavorite(_ artist: LibraryArtist, _ isFavorite: Bool) {
        change { await $0.setFavorite(artist: artist.id, isFavorite) }
    }

    /// REC-014
    func setNeverRecommended(artist: Int64, _ isNeverRecommended: Bool) {
        change { await $0.setNeverRecommended(artist: artist, isNeverRecommended) }
    }

    private func change(_ action: @escaping @Sendable (Library) async -> Void) {
        guard let library else { return }
        Task {
            await action(library)
            await reloadAlbums()
        }
    }

    // MARK: - Search

    func search(_ text: String, isLimited: Bool = true) async throws -> SearchResults {
        try await library?.search(text, filter, target: loudnessTarget(), isLimited: isLimited) ?? SearchResults()
    }

    private func reloadSavedSearches() async {
        guard let new = try? await library?.savedSearches(), new != savedSearches else { return }
        savedSearches = new
        // Open results may include one of them.
        revision += 1
    }

    /// Throws `SearchError` for what cannot be saved.
    func save(_ id: Int64?, name: String, text: String) async throws {
        _ = try await library?.saveSearch(id, name: name, text: text)
        await reloadSavedSearches()
    }

    func deleteSavedSearch(_ search: SavedSearch) {
        Task {
            await library?.deleteSavedSearch(search.id)
            await reloadSavedSearches()
        }
    }

    func rememberChoice(_ hit: SearchHit, for text: String) {
        perform { await $0.rememberChoice(hit, for: text) }
    }

    // MARK: - Covers

    /// How loud each track is over time, for the vinyl record (VIN-011).
    func grooves(_ tracks: [Int64]) async -> [Int64: Data] { await library?.grooves(tracks) ?? [:] }
    /// How loud the album is as a whole, for the vinyl record (VIN-017).
    func albumLevel(_ album: Int64) async -> (loudness: Double, peak: Double)? { await library?.albumLevel(album) }
    func characters(_ tracks: [Int64]) async -> [Int64: SoundCharacter] { await library?.characters(tracks) ?? [:] }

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

    /// An image without a file, such as one from a browser.
    func chooseCover(_ image: Data, for album: Int64) async -> Bool {
        guard let library, await library.covers.choose(image, for: album) else { return false }
        coverChanged(album)
        return true
    }

    func hasChosenCover(_ album: Int64) async -> Bool {
        await library?.covers.hasChoice(album) ?? false
    }

    func isMissingArt(_ album: Int64) async -> Bool {
        await library?.covers.isMissing(album) ?? false
    }

    /// Leaves out singles that cannot be searched for, and albums where the user removed what was found (META-025).
    func albumsWithoutArt(
        in folders: Set<String>, progress: (_ done: Int, _ total: Int) -> Void
    ) async -> [LibraryAlbum] {
        guard let library else { return [] }
        var missing: [LibraryAlbum] = []
        let albums = await contents(folders).compactMap(\.album).filter { !$0.isSingle || AlbumArtFinder.query($0) != nil }
        for (index, album) in albums.enumerated() {
            if Task.isCancelled { break }
            progress(index, albums.count)
            if await library.covers.wasFoundRemoved(album.id) { continue }
            if await library.covers.isMissing(album.id) { missing.append(album) }
        }
        return missing
    }

    /// Returns false if the data is not an image.
    func keepFoundArt(_ image: Data, for album: Int64) async -> Bool {
        guard await library?.covers.keepFound(image, for: album) == true else { return false }
        coverChanged(album)
        return true
    }

    /// META-029
    func identifiers(_ album: Int64) async -> AlbumIdentifiers {
        await library?.covers.identifiers(album) ?? AlbumIdentifiers()
    }

    func remember(_ disc: String, _ releases: [DiscRelease]) async {
        await library?.covers.remember(disc, releases)
    }

    /// Also what the filters hide. Everywhere if `folders` is nil.
    func everyAlbum(in folders: Set<String>?) async -> [LibraryAlbum] {
        if let folders { return await contents(folders).compactMap(\.album) }
        return (try? await library?.albums()) ?? []
    }

    func albumsWithKeptArt() async -> Set<Int64> { await library?.covers.kept() ?? [] }

    func saveArtInFolder(_ album: Int64, isTrial: Bool = false) async -> FolderArtResult {
        await library?.covers.saveInFolder(album, isTrial: isTrial) ?? .failed(.unavailable)
    }

    func wasFoundArtRemoved(_ album: Int64) async -> Bool {
        await library?.covers.wasFoundRemoved(album) ?? false
    }

    func removeFoundArt(_ album: Int64) async {
        await library?.covers.removeFound(album)
        coverChanged(album)
    }

    func hasFoundArt(_ album: Int64) async -> Bool {
        await library?.covers.hasFound(album) ?? false
    }

    private func coverChanged(_ album: Int64) {
        for size in [CoverStore.Size.grid, .large] {
            images.removeObject(forKey: "\(album)-\(size.rawValue)" as NSString)
        }
        coverRevision[album, default: 0] += 1
    }

    func addFolders(_ urls: [URL]) {
        perform { await $0.addRoots(urls) }
    }

    func removeFolder(_ root: LibraryRoot) { perform { await $0.removeRoot(root.id) } }
    func rescan() { perform { await $0.rescan() } }
    func scanEverythingAgain() { perform { await $0.scanEverythingAgain() } }

    func answer(_ suggestion: GroupingSuggestion, accept: Bool) {
        perform { await $0.answer(suggestion, accept: accept) }
    }

    private func perform(_ action: @escaping @Sendable (Library) async -> Void) {
        guard let library else { return }
        Task { await action(library) }
    }

    @concurrent
    private static func open(
        _ url: URL, _ measuresLoudness: Bool, _ writesSidecars: Bool
    ) async throws -> Library {
        // macOS may empty the caches folder, which is fine for scaled covers.
        let isDefault = url == Library.defaultDatabaseURL
        return try Library(
            databaseURL: url,
            coverCacheURL: isDefault ? URL.cachesDirectory.appending(path: "Kvil/Covers") : nil,
            measuresLoudness: measuresLoudness, writesSidecars: writesSidecars)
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

/// The tracks of one album that are in the shown folders.
struct FolderAlbum: Identifiable, Equatable, Sendable {
    /// Nil for tracks that belong to no album.
    var album: LibraryAlbum?
    var tracks: [LibraryTrack]
    var id: Int64 { album?.id ?? -1 }

    static func group(_ tracks: [LibraryTrack], _ albums: [LibraryAlbum]) -> [FolderAlbum] {
        let byID = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [FolderAlbum] = []
        var loose: [LibraryTrack] = []
        for track in tracks {
            guard let album = track.albumID.flatMap({ byID[$0] }), album.title != nil else {
                loose.append(track)
                continue
            }
            if result.last?.album?.id != album.id {
                result.append(FolderAlbum(album: album, tracks: []))
            }
            result[result.count - 1].tracks.append(track)
        }
        result.sort {
            PlaybackText.title($0.album!).localizedStandardCompare(PlaybackText.title($1.album!))
                == .orderedAscending
        }
        loose.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return loose.isEmpty ? result : result + [FolderAlbum(album: nil, tracks: loose)]
    }
}
