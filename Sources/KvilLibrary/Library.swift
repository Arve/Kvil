import Foundation
import os

/// The music library: roots, background scanning, monitoring and grouping decisions.
///
/// One worker runs scans in order, so the database has a single writer. Reads stay responsive
/// because writes are short batches (PERF-002).
public actor Library {
    private struct ScanRequest: Equatable {
        var folder: String
        var isRecursive: Bool
    }

    let store: LibraryStore
    private let monitorsFolders: Bool
    private let batchSize: Int
    private let monitorLatency: Double
    public nonisolated let covers: CoverStore
    private let logger = Logger(subsystem: "io.github.arve.kvil", category: "library")

    private var queue: [ScanRequest] = []
    var isScanning: Bool { worker != nil }
    private var worker: Task<Void, Never>?
    private var grouping: Task<Void, Never>?
    let measuresLoudness: Bool
    var measuring: Task<Void, Never>?
    var isMeasuringPaused = false
    /// Something to measure may have turned up while the pass was ending.
    var measuresAgain = false
    /// Since opening. Lets tests check that no file is read more often than needed.
    var filesMeasured = 0
    /// While music plays, the full pass leaves most of the disk or network to it.
    var isPlaying = false
    /// Albums the user played before they were measured. The newest is measured first.
    var wantedAlbums: [Int64] = []
    /// Off unless the app asks for it, because it writes beside the user's music.
    let writesSidecars: Bool
    var sidecarTask: Task<Void, Never>?
    var staleSidecars: Set<String> = []
    var checksAllSidecars = false
    private var monitor: FolderMonitor?
    /// Files were saved, but the albums do not reflect them yet.
    private var needsGrouping = false
    private var lastGrouping = ContinuousClock.now
    /// Marked as unfinished until the albums reflect what was found in them.
    private var rootsToFinish: Set<Int64> = []
    /// Tracks, albums or folders have changed since `publish`.
    var hasNews = false
    /// Since opening. Lets tests check that nothing is done more often than needed.
    private(set) var groupings = 0
    var sidecarsChecked = 0
    private var progress: ScanProgress?
    /// Dropped whenever the library may have changed.
    private var searchIndex: (filter: LibraryFilter, index: SearchIndex)?
    var hasSearchIndex: Bool { searchIndex != nil }
    private var measuredForSearch: (state: [Double], values: [Int64: TrackMeasurements])?
    private(set) var revision = 0
    /// How the albums sound, compared, and what it was built from.
    var similarity: (state: [String], index: Task<SimilarityIndex, Never>)?
    private var failure: String?
    private var observers: [UUID: AsyncStream<LibrarySnapshot>.Continuation] = [:]

    public static var defaultDatabaseURL: URL {
        URL.applicationSupportDirectory.appending(path: "Kvil/Library.sqlite")
    }

    public init(
        databaseURL: URL, monitorsFolders: Bool = true, batchSize: Int = 40,
        monitorLatency: Double = 2, coverCacheURL: URL? = nil,
        measuresLoudness: Bool = false, writesSidecars: Bool = false
    ) throws {
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        store = try LibraryStore(path: databaseURL.path)
        covers = CoverStore(
            store: store, chosen: databaseURL.deletingLastPathComponent().appending(path: "Covers"),
            found: databaseURL.deletingLastPathComponent().appending(path: "FoundArt"),
            cache: coverCacheURL ?? databaseURL.deletingLastPathComponent().appending(path: "CoverCache"))
        self.monitorsFolders = monitorsFolders
        self.measuresLoudness = measuresLoudness
        self.writesSidecars = writesSidecars
        self.batchSize = batchSize
        self.monitorLatency = monitorLatency
    }

    // MARK: - Public interface

    /// Resumes interrupted scans and checks local folders for changes made while closed.
    /// Network folders wait until they are accessed or rescanned (LIB-008).
    public func start() async {
        await attempt {
            for root in try await refreshOnlineState() where root.isOnline {
                if root.isLocal || root.isScanPending { enqueue(root.path) }
                // Kvil may have been closed between saving files and grouping them.
                if root.isScanPending { needsGrouping = true }
            }
        }
        // After an update with new rules, also when no files have changed.
        await attempt { if try await store.isGroupingOutdated() { await regroup() } }
        await restartMonitor()
        measureLoudness()
        updateSidecars()
    }

    public func addRoot(_ url: URL) async { await addRoots([url]) }

    public func addRoots(_ urls: [URL]) async {
        var problems: [any Error] = []
        for url in urls {
            do {
                guard let path = Volume.canonicalPath(url.path) else {
                    throw DatabaseError(description: "The folder \(url.lastPathComponent) cannot be opened.")
                }
                let volume = Volume.describe(path)
                try await store.addRoot(path: path, volumeID: volume.id, isLocal: volume.isLocal)
                enqueue(path)
            } catch { problems.append(error) }
        }
        // Last, because `enqueue` clears what was reported before.
        for problem in problems { report(problem) }
        await restartMonitor()
        await publish()
    }

    public func removeRoot(_ id: Int64) async {
        let interrupted = queue
        await stopScanning()
        await attempt {
            try await store.removeRoot(id)
            let remaining = try await store.roots()
            for request in interrupted
            where remaining.contains(where: { isInside(request.folder, $0.path) }) {
                enqueue(request.folder, recursive: request.isRecursive)
            }
            for root in remaining where root.isOnline && root.isScanPending { enqueue(root.path) }
        }
        await regroup()
        await restartMonitor()
    }

    /// LIB-003
    public func rescan() async {
        await attempt {
            for root in try await refreshOnlineState() where root.isOnline { enqueue(root.path) }
        }
        await publish()
    }

    /// LIB-014: reads the tags of every file and measures every track again. Folders that are offline wait
    /// until they are back.
    public func scanEverythingAgain() async {
        // Results from before must not be saved as new ones.
        while let measuring {
            measuring.cancel()
            await measuring.value
        }
        await attempt { try await store.scanEverythingAgain() }
        await rescan()
        measureLoudness()
    }

    /// A cheap check of one folder when it is opened (LIB-008).
    public func checkFolder(_ path: String) { enqueue(path, recursive: false) }

    /// Call when volumes are mounted or unmounted (UI-018).
    public func refreshRoots() async {
        await attempt {
            let before = try await store.roots()
            for root in try await refreshOnlineState() where root.isOnline {
                if before.first(where: { $0.id == root.id })?.isOnline == false {
                    enqueue(root.path)
                }
            }
        }
        await restartMonitor()
        await publish()
        measureLoudness()
    }

    public func answer(_ suggestion: GroupingSuggestion, accept: Bool) async {
        await addRule(FolderRule(suggestion: suggestion, accepted: accept))
    }

    /// UI-012: marks folders as one album, separate albums or a compilation.
    public func overrideGrouping(of folders: Set<String>, as kind: FolderRule.Kind) async {
        await addRule(FolderRule(id: 0, kind: kind, folders: folders, scope: .allTracks))
    }

    /// Undoes the user's decisions about these folders, so that they are grouped by their tags.
    public func resetGrouping(of folders: Set<String>) async {
        await attempt { try await store.removeRules(of: folders) }
        await regroup()
    }

    /// META-002, LIB-005. Changes all of the tracks, or none if a value cannot be used.
    public func correct(_ tracks: [Int64], _ changes: [CorrectableField: Correction]) async {
        await attempt { try await store.correct(tracks, changes) }
        await regroup()
    }

    /// A nil value marks the field as unknown.
    public func correct(_ track: Int64, _ field: CorrectableField, to value: String?) async {
        await correct([track], [field: value.map(Correction.value) ?? .unknown])
    }

    public func removeCorrection(_ track: Int64, _ field: CorrectableField) async {
        await correct([track], [field: .original])
    }

    /// The tags and corrections of tracks, for editing.
    public func details(_ tracks: [Int64]) async throws -> [TrackDetails] {
        try await store.details(tracks)
    }

    public func tempo(_ track: Int64) async throws -> TrackTempo { try await store.tempo(track) }

    /// META-032. Nil goes back to the measured tempo.
    public func setTempo(_ track: Int64, _ tempo: Double?) async {
        await attempt { try await store.setTempo(track, tempo) }
        await publish()
    }

    /// The folders that directly hold tracks (UI-011).
    public func folders() async throws -> [LibraryFolder] { try await store.folders() }

    /// Every track directly in these folders.
    public func tracks(folders: Set<String>) async throws -> [LibraryTrack] {
        try await store.tracks(folders: folders)
    }

    public func albums(ofTracks ids: [Int64]) async throws -> [Int64: Int64?] {
        try await store.albums(ofTracks: ids)
    }

    public func albums(_ filter: LibraryFilter = LibraryFilter()) async throws -> [LibraryAlbum] {
        try await store.albums(filter)
    }

    public func tracks(
        album: Int64? = nil, _ filter: LibraryFilter = LibraryFilter()
    ) async throws -> [LibraryTrack] {
        try await store.tracks(album: album, filter)
    }

    // MARK: Listening

    /// Records a track that played to its end (UI-023). Stays on this Mac.
    public func recordPlay(_ track: Int64, at date: Date = .now) async {
        await attempt { try await store.addPlay(track, at: date) }
    }

    /// Keeps how an album is listened to, for Home (REC-015). Stays on this Mac.
    public func saveListen(_ listen: AlbumListen) async {
        await attempt { try await store.saveListen(listen) }
    }
    public func listens() async throws -> [AlbumListen] { try await store.listens() }

    /// UI-019
    public func setFavorite(_ album: Int64, _ isFavorite: Bool) async {
        await attempt { try await store.setFavorite(album, isFavorite) }
        searchIndex = nil
        revision += 1
    }

    /// Rates an album from one to five stars. Its current rating again removes it (UI-044).
    public func toggleRating(_ album: Int64, _ stars: Int) async {
        guard (1...5).contains(stars) else { return }
        await attempt { try await store.toggleRating(album, stars) }
        searchIndex = nil
        revision += 1
    }

    /// META-026. `isOwn` is for one album by itself. Otherwise such albums are left alone.
    public func setLanguage(_ change: LanguageChange, of albums: Set<Int64>, isOwn: Bool) async {
        await attempt { try await store.setLanguage(change, of: albums, isOwn: isOwn) }
        searchIndex = nil
        revision += 1
    }

    /// META-027
    public func setLanguage(_ change: LanguageChange, ofTracks tracks: Set<Int64>) async {
        await attempt { try await store.setLanguage(change, ofTracks: tracks) }
        searchIndex = nil
        revision += 1
    }

    public func artists() async throws -> [LibraryArtist] { try await store.artists() }

    /// UI-019
    public func setFavorite(artist: Int64, _ isFavorite: Bool) async {
        await attempt { try await store.setFavorite(artist: artist, isFavorite) }
        revision += 1
    }

    /// REC-014
    public func setNeverRecommended(artist: Int64, _ isNeverRecommended: Bool) async {
        await attempt { try await store.setNeverRecommended(artist: artist, isNeverRecommended) }
        revision += 1
    }

    // MARK: Search

    /// Throws `SearchError` for what cannot be understood. `target` is for `attenuation`.
    /// `isLimited` is false for everything that is found, and not only what is shown.
    public func search(
        _ text: String, _ filter: LibraryFilter = LibraryFilter(), target: Double = -16, isLimited: Bool = true
    ) async throws -> SearchResults {
        let saved = text.lowercased().contains("saved:") ? try await store.savedSearches() : []
        let query = try SearchQuery(text, saved: saved)
        let index: SearchIndex
        if let searchIndex, searchIndex.filter == filter {
            index = searchIndex.index
        } else {
            let revision = revision
            index = await SearchIndex.build(
                try await store.albums(filter), try await store.tracks(filter), try await store.artists())
            if revision == self.revision { searchIndex = (filter, index) }
        }
        var suggested: SuggestedOrder?
        if query.sort?.field == .suggested {
            var order = SuggestedOrder(now: .now)
            order.heard = try await store.lastHeard(before: order.start)
            suggested = order
        }
        return try await Search.run(
            text, in: index, choices: try await store.searchChoices(),
            measurements: query.needsMeasurements ? try await searchMeasurements() : [:], target: target,
            saved: saved, suggested: suggested, isLimited: isLimited)
    }

    public func savedSearches() async throws -> [SavedSearch] { try await store.savedSearches() }

    /// SRCH-014. Throws `SearchError` if the name is taken or the search does not work. Without an ID,
    /// it is a new one.
    public func saveSearch(_ id: Int64?, name: String, text: String) async throws -> SavedSearch {
        try await store.saveSearch(id, name: name, text: text)
    }

    public func deleteSavedSearch(_ id: Int64) async { await attempt { try await store.deleteSavedSearch(id) } }

    /// Read when a search first needs them, and again when something has been measured.
    private func searchMeasurements() async throws -> [Int64: TrackMeasurements] {
        let state = try await store.measurementState()
        if let measuredForSearch, measuredForSearch.state == state { return measuredForSearch.values }
        let values = await TrackMeasurements.all(try await store.storedMeasurements())
        measuredForSearch = (state, values)
        return values
    }

    /// Remembers what the user picked for a search (SRCH-002).
    public func rememberChoice(_ hit: SearchHit, for text: String) async {
        let query = Search.fold(text)
        guard !query.isEmpty else { return }
        await attempt { try await store.addSearchChoice(query, hit.key) }
    }

    /// The current state, then every change. Slow readers only get the newest.
    public func snapshots() -> AsyncStream<LibrarySnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: LibrarySnapshot.self, bufferingPolicy: .bufferingNewest(1))
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        Task { await publish() }
        return stream
    }

    public func waitUntilIdle() async {
        while let worker { await worker.value }
        await grouping?.value
        while let measuring { await measuring.value }
        while let sidecarTask { await sidecarTask.value }
    }

    /// Cancels the running scan. Finished batches are kept, and `start` resumes the rest.
    public func stopScanning() async {
        queue = []
        worker?.cancel()
        await worker?.value
    }

    // MARK: - Scanning

    private func enqueue(_ folder: String, recursive: Bool = true) {
        let request = ScanRequest(folder: folder, isRecursive: recursive)
        guard !queue.contains(where: {
            $0 == request || ($0.isRecursive && isInside(folder, $0.folder))
        }) else { return }
        if recursive { queue.removeAll { isInside($0.folder, folder) } }
        queue.append(request)
        if worker == nil {
            // Here and not in the task, which may start after something new is reported.
            failure = nil
            worker = Task(priority: .utility) { await self.runQueue() }
        }
    }

    private func runQueue() async {
        lastGrouping = .now
        while !queue.isEmpty, !Task.isCancelled {
            let request = queue.removeFirst()
            await attempt { try await scan(request) }
            // Many folders can change at once, and grouping takes the whole library each time.
            if queue.isEmpty || lastGrouping.duration(to: .now) > .seconds(10) { await groupScanned() }
        }
        await groupScanned()
        progress = nil
        worker = nil
        await announce()
        measureLoudness()
        updateSidecars([])  // Those that had to wait.
    }

    private func groupScanned() async {
        guard needsGrouping else { return }
        needsGrouping = false
        let finished = rootsToFinish
        rootsToFinish = []
        await regroup()
        lastGrouping = .now
        await attempt { for root in finished { try await store.setScanPending(root, false) } }
    }

    private func scan(_ request: ScanRequest) async throws {
        let roots = try await refreshOnlineState()
        guard roots.contains(where: { $0.isOnline && isInside(request.folder, $0.path) }) else {
            return
        }
        let covered = roots.filter { request.isRecursive && isInside($0.path, request.folder) }
        for root in covered { try await store.setScanPending(root.id, true) }
        rootsToFinish.subtract(covered.map(\.id))
        progress = ScanProgress(folder: request.folder, processed: 0, total: nil)
        await announce()

        let known = try await store.knownFiles(under: request.folder)
        let walk = await Self.walk(request.folder, known: request.isRecursive ? nil : known)
        try Task.checkCancellation()

        let changed = walk.files.filter { path, stamp in
            guard let file = known[path] else { return true }
            return file.stamp != stamp || file.hasError || file.isOutdated
        }.sorted { $0.key < $1.key }
        let returned = walk.files.compactMap { path, stamp -> Int64? in
            guard let file = known[path], file.isMissing, file.stamp == stamp else { return nil }
            return file.id
        }
        try await store.markPresent(returned)

        // Move detection has to know which old paths are really gone (LIB-006).
        let isGone: @Sendable (String) -> Bool = { path in
            guard !FileManager.default.fileExists(atPath: path) else { return false }
            return !roots.contains { isInside(path, $0.path) && !Volume.isOnline($0) }
        }
        var moves: [FileMove] = []
        var processed = 0
        var lastUpdate: ContinuousClock.Instant?
        for start in stride(from: 0, to: changed.count, by: batchSize) {
            try Task.checkCancellation()
            progress = ScanProgress(
                folder: request.folder, processed: processed, total: changed.count)
            if lastUpdate.map({ $0.duration(to: .now) > .milliseconds(500) }) ?? true {
                // What was saved is announced when it has been grouped.
                await publishProgress()
                lastUpdate = .now
            }
            let batch = changed[start..<min(start + batchSize, changed.count)]
            let files = await Self.read(batch.map { ($0.key, $0.value) })
            try Task.checkCancellation()
            moves += try await store.save(files, isGone: isGone)
            processed += files.count
            needsGrouping = true
            // Show albums while a long scan is still running.
            if lastGrouping.duration(to: .now) > .seconds(10) { await groupScanned() }
        }

        // A volume can disappear during the scan, so check again before marking files missing.
        let current = try await refreshOnlineState()
        var missing: [Int64] = []
        if current.contains(where: { $0.isOnline && isInside(request.folder, $0.path) }) {
            let protected =
                walk.unreadable.filter { FileManager.default.fileExists(atPath: $0) }
                + walk.skipped + current.filter { !$0.isOnline }.map(\.path)
            let movedFrom = Set(moves.map(\.from))
            missing = known.compactMap { path, file in
                guard !file.isMissing, walk.files[path] == nil, !movedFrom.contains(path),
                    !protected.contains(where: { isInside(path, $0) })
                else { return nil }
                return file.id
            }
            try await store.markMissing(missing)
        }
        if !moves.isEmpty {
            logger.info("Found \(moves.count) moved files")  // LIB-007
            try await store.moveFolderRules(moves)
        }
        await importLogs(
            walk.logs, under: request.folder, changed: Set(changed.map { parentFolder($0.key) }))
        await importSidecars(
            walk, under: request.folder, changed: Set(changed.map { parentFolder($0.key) }))
        // Everything can have changed after a whole scan. Otherwise only what was looked at.
        updateSidecars(request.isRecursive ? nil : walk.listed)
        let finished = covered.filter(\.isOnline).map(\.id)
        if changed.isEmpty, returned.isEmpty, missing.isEmpty, !needsGrouping {
            for root in finished { try await store.setScanPending(root, false) }
            return
        }
        needsGrouping = true
        rootsToFinish.formUnion(finished)
        for root in roots where isInside(request.folder, root.path) && !root.isScanPending && !finished.contains(root.id) {
            try await store.setScanPending(root.id, true)
            rootsToFinish.insert(root.id)
        }
    }

    /// Lists files off the actor, so the library stays responsive.
    @concurrent
    private static func walk(_ folder: String, known: [String: KnownFile]?) async -> FolderWalk {
        guard let known else { return await FolderWalk(folder) }
        var folders: Set<String> = []
        for (path, file) in known where !file.isMissing {
            var parent = parentFolder(path)
            while parent != folder, parent.count > folder.count, folders.insert(parent).inserted {
                parent = parentFolder(parent)
            }
        }
        return await FolderWalk(folder, knownFolders: folders)
    }

    /// Reads at most four files at once, which suits both SSDs and network shares.
    @concurrent
    private static func read(_ files: [(String, FileStamp)]) async -> [ScannedFile] {
        await withTaskGroup(of: ScannedFile.self) { group in
            var remaining = files.makeIterator()
            func addNext() {
                guard !Task.isCancelled, let (path, stamp) = remaining.next() else { return }
                group.addTask {
                    do {
                        return ScannedFile(
                            path: path, stamp: stamp,
                            result: .success(try await AudioFileReader.read(path)))
                    } catch {
                        let reason = (error as? AudioFileError)
                            ?? AudioFileError(description: error.localizedDescription)
                        return ScannedFile(path: path, stamp: stamp, result: .failure(reason))
                    }
                }
            }
            for _ in 0..<4 { addNext() }
            var result: [ScannedFile] = []
            for await file in group {
                result.append(file)
                addNext()
            }
            return result.sorted { $0.path < $1.path }
        }
    }

    func refreshOnlineState() async throws -> [LibraryRoot] {
        var roots = try await store.roots()
        for index in roots.indices {
            let isOnline = Volume.isOnline(roots[index])
            guard roots[index].isOnline != isOnline else { continue }
            roots[index].isOnline = isOnline
            try await store.setOnline(roots[index].id, isOnline)
            hasNews = true
        }
        return roots
    }

    // MARK: - Monitoring

    private func restartMonitor() async {
        guard monitorsFolders else { return }
        let roots = (try? await store.roots()) ?? []
        monitor = FolderMonitor(
            folders: roots.map(\.path), latency: monitorLatency, ignoresOwn: writesSidecars
        ) { [weak self] changes in
            Task { await self?.foldersChanged(changes) }
        }
    }

    private func foldersChanged(_ changes: [FolderMonitor.Change]) async {
        for change in changes {
            enqueue(change.folder, recursive: change.includesSubfolders)
        }
    }

    // MARK: - Grouping

    private func addRule(_ rule: FolderRule) async {
        await attempt { try await store.addRule(rule) }
        await regroup()
    }

    /// Regroups after any earlier regrouping, off the actor.
    private func regroup() async {
        groupings += 1
        let previous = grouping
        let store = store
        let task = Task { [weak self] in
            await previous?.value
            do {
                let (tracks, roots, rules) = try await store.groupingInput()
                try await store.apply(await Self.group(tracks, roots, rules))
                try await store.updateAlbumGains()
            } catch {
                await self?.report(error)
            }
        }
        grouping = task
        await task.value
        await publish()
        updateSidecars()
    }

    @concurrent
    private static func group(
        _ tracks: [GroupingTrack], _ roots: Set<String>, _ rules: [FolderRule]
    ) async -> GroupingResult {
        AlbumGrouper.group(tracks, roots: roots, rules: rules)
    }

    // MARK: - Reporting

    private func removeObserver(_ id: UUID) { observers[id] = nil }

    /// Only real news makes the pages load again and the next search slower.
    private func announce() async {
        if hasNews { await publish() } else { await publishProgress() }
    }

    private func publish() async {
        hasNews = false
        searchIndex = nil
        revision += 1
        await publishProgress()
    }

    /// For news that leaves tracks, albums and folders as they are.
    func publishProgress() async {
        guard !observers.isEmpty, var snapshot = try? await store.snapshot() else { return }
        snapshot.scan = progress
        snapshot.failure = failure
        snapshot.revision = revision
        snapshot.loudness.isPaused = isMeasuringPaused
        snapshot.loudness.isRunning = measuring != nil
        for observer in observers.values { observer.yield(snapshot) }
    }

    private func report(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        failure = (error as? DatabaseError)?.description ?? error.localizedDescription
        logger.error("Library error: \(String(describing: error), privacy: .private)")
    }

    func attempt(_ body: () async throws -> Void) async {
        do { try await body() } catch { report(error) }
    }
}
