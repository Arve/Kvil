import AppKit
import KvilLibrary
import KvilNetwork
import KvilPlayback
import KvilVinyl
import Observation
import SwiftUI

/// UI-031
enum Appearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
    var native: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Everything that lives as long as the app: library, player, media keys and window state.
@MainActor
@Observable
public final class AppSession {
    let model: LibraryModel
    let player: Player
    let browser = Browser()
    /// Nil in tests that do not need it.
    let sharing: SharingModel?
    let artFinder: AlbumArtFinder
    let webArt: WebArtSearch
    let artSaver: AlbumArtSaver
    let queueNotice = QueueNotice()
    let searchHistory: SearchHistory
    /// The row of suggestions in Home (REC-006).
    let suggestions: HomeSuggestions

    @ObservationIgnored private let media: any MediaCenter
    @ObservationIgnored private let sleep: SleepGuard
    @ObservationIgnored private let macSleep = SleepGuard(
        .idleSystemSleepDisabled, reason: "Music is playing on a WiiM")
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private weak var settingsWindow: NSWindow?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var chosenSuggestion: ContinuousClock.Instant?
    /// Tracks of albums started or queued from the suggestions in Home, until they play.
    @ObservationIgnored private var suggestedTracks: Set<Int64> = []
    /// The listen going on, and whether it came from there.
    @ObservationIgnored private var listen: (id: UUID, isSuggested: Bool)?
    /// False while the window is closed or covered, or the display sleeps.
    private(set) var isWindowVisible = true
    private(set) var isFullScreen = false
    /// Full screen was turned on for the picture, not by the user.
    @ObservationIgnored private var openedFullScreen = false
    private var isWindowClosed = false
    /// The panel for music folders is open (LIB-001).
    var isChoosingFolders = false
    /// The open Edit Info sheet.
    var editor: InfoEditor?
    var searchEditor: SearchEditor?
    /// Waits for the user to confirm.
    var searchToDelete: SavedSearch?
    /// What the open sheet with every language is for (META-026).
    var languageTarget: LanguageTarget?
    /// AUD-012. On by default, and kept between launches.
    var keepsDisplayAwake: Bool {
        didSet { defaults?.set(!keepsDisplayAwake, forKey: Key.letsDisplaySleep) }
    }
    var appearance: Appearance {
        didSet {
            defaults?.set(appearance.rawValue, forKey: Key.appearance)
            applyAppearance()
        }
    }
    /// UI-010, VIN-013. Kept between launches.
    var picture: PlayerPicture {
        didSet { defaults?.set(picture.rawValue, forKey: Key.picture) }
    }
    /// VIN-012
    var recordLight: VinylLight {
        didSet { defaults?.set(try? JSONEncoder().encode(recordLight), forKey: Key.recordLight) }
    }
    @ObservationIgnored private let defaults: UserDefaults?
    /// How one kind of result is shown (SRCH-019).
    var listsSearchResults: Bool {
        didSet { defaults?.set(listsSearchResults, forKey: Key.listsSearchResults) }
    }
    /// How many results are copied at most (SRCH-022). Kept between searches and launches.
    var copiedResults: Int {
        didSet {
            let allowed = min(max(copiedResults, ResultsTable.counts.lowerBound), ResultsTable.counts.upperBound)
            if copiedResults != allowed { copiedResults = allowed }
            defaults?.set(allowed, forKey: Key.copiedResults)
        }
    }
    /// The latest results, and what was searched for.
    var shownResults: (text: String, results: SearchResults)?
    /// Counts up each time something is copied.
    private(set) var copies = 0
    private(set) var isCopyingAll = false
    @ObservationIgnored private let copy: @MainActor (String) -> Void
    private enum Key {
        static let copiedResults = "copiedResults"
        static let listsSearchResults = "listsSearchResults"
        static let letsDisplaySleep = "letsDisplaySleep"
        static let appearance = "appearance"
        static let place = "browserPlace"
        static let queue = "playbackQueue"
        static let picture = "playerPicture"
        /// Only read, for a choice that was made before there were three pictures.
        static let hidesRecord = "hidesRecord"
        static let recordLight = "recordLight"
    }

    public convenience init() {
        let player = Player()
        let art = AlbumArtSearch(
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")
        let model = LibraryModel(measuresLoudness: true, writesSidecars: true)
        self.init(
            model: model, player: player,
            media: SystemMediaCenter(), sleep: SleepGuard(), defaults: .standard,
            sharing: SharingModel(
                server: LibraryServer(library: LibraryShelf(model)), defaults: .standard,
                prompt: SharingPrompt(notices: SystemNotices())),
            findArt: { query in
                try await art.find(query) { disc, releases in
                    await model.remember(disc, releases.map { DiscRelease(id: $0.id, group: $0.group) })
                }
            },
            openPage: { NSWorkspace.shared.open($0) },
            copy: {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString($0, forType: .string)
            })
        AppDelegate.beforeQuitting = { [player] in
            if player.isOnNetwork { await player.shutDown() }
        }
    }

    /// Without `defaults`, nothing is kept between launches. Without `openPage`, the browser is left alone,
    /// and without `copy`, the clipboard is.
    init(
        model: LibraryModel, player: Player, media: any MediaCenter, sleep: SleepGuard,
        defaults: UserDefaults? = nil, sharing: SharingModel? = nil,
        findArt: AlbumArtFinder.Search? = nil, openPage: @escaping @MainActor (URL) -> Void = { _ in },
        copy: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        webArt = WebArtSearch(defaults: defaults, open: openPage)
        let folder = model.databaseURL.deletingLastPathComponent()
        artFinder = AlbumArtFinder(
            model: model, search: findArt, defaults: defaults, file: folder.appending(path: "AlbumArtQueue.json"))
        let saver = AlbumArtSaver(model: model, file: folder.appending(path: "AlbumArt.json"))
        artSaver = saver
        artFinder.note = { saver.note($0, $1) }
        searchHistory = SearchHistory(defaults: defaults)
        suggestions = HomeSuggestions(model: model)
        self.defaults = defaults
        self.sharing = sharing
        self.copy = copy
        let count = defaults?.integer(forKey: Key.copiedResults) ?? 0
        copiedResults = ResultsTable.counts.contains(count) ? count : ResultsTable.usualCount
        keepsDisplayAwake = defaults?.bool(forKey: Key.letsDisplaySleep) != true
        picture =
            defaults?.string(forKey: Key.picture).flatMap(PlayerPicture.init)
            ?? (defaults?.bool(forKey: Key.hidesRecord) == true ? .art : .vinyl)
        listsSearchResults = defaults?.bool(forKey: Key.listsSearchResults) == true
        recordLight =
            defaults?.data(forKey: Key.recordLight)
            .flatMap { try? JSONDecoder().decode(VinylLight.self, from: $0) } ?? .standard
        appearance =
            defaults?.string(forKey: Key.appearance).flatMap(Appearance.init) ?? .system
        self.model = model
        self.player = player
        self.media = media
        self.sleep = sleep
        model.loudnessTarget = { [weak player] in (player?.normalization ?? Normalization()).target }
        player.onTrackPlayed = { [weak model] track in model?.recordPlay(track.id) }
        player.onListen = { [weak self] in self?.save($0) }
        media.connect { [weak player] in player?.perform($0) }
        media.connectSeeking { [weak player] in player?.seek(to: $0) }
        player.sideEnds = RecordView.sideEnds
        player.setCovers { [weak model] in await model?.coverData($0, .grid) }
        followPlayer()
        followFullScreen()
        browser.fillingChanged = { [weak self] in self?.setFilling($0) }
        followNetworkPlayback()
        followHome()
        let playing = Observations { [player] in player.state == .playing }
        Task { [weak model] in for await value in playing { model?.setPlaying(value) } }
        restorePlace()
        followQueue()
    }

    // MARK: - Between launches

    private func restorePlace() {
        guard let defaults else { return }
        if let data = defaults.data(forKey: Key.place),
            let place = try? JSONDecoder().decode(Browser.Place.self, from: data)
        {
            browser.place = place
        }
        // Saved at every change, so that nothing depends on how the app quits.
        let places = Observations { [browser] in browser.place }
        Task {
            for await place in places {
                defaults.set(try? JSONEncoder().encode(place), forKey: Key.place)
            }
        }
        let loaded = Observations { [model] in model.isLoaded }
        Task { [weak self] in
            for await isLoaded in loaded where isLoaded {
                guard let self else { return }
                browser.closeMissing(model.albums)
                artFinder.resume()
                return
            }
        }
    }

    /// Puts the queue back when the library is there, and then saves it at every change, so that it
    /// also survives a crash (QUE-003).
    private func followQueue() {
        guard let defaults else { return removeGoneAlbums() }
        let loaded = Observations { [model] in model.isLoaded }
        Task { [weak self] in
            for await isLoaded in loaded where isLoaded { break }
            if let data = defaults.data(forKey: Key.queue),
                let saved = try? JSONDecoder().decode(SavedQueue.self, from: data)
            {
                await self?.restore(saved)
            }
            guard let player = self?.player else { return }
            self?.removeGoneAlbums()
            for await queue in Observations({ SavedQueue(player.queue) }) {
                defaults.set(try? JSONEncoder().encode(queue), forKey: Key.queue)
            }
        }
    }

    private func restore(_ saved: SavedQueue) async {
        var current: PlayableAlbum?
        if let album = saved.current { current = await playable(album, from: saved.track) }
        var (upcoming, missing): ([PlayableAlbum], [String]) = ([], [])
        for album in saved.upcoming {
            if let found = await playable(album) { upcoming.append(found) } else { missing.append(album.title) }
        }
        var gone: [String] = []
        if let album = saved.current, current == nil { gone.append(album.title) }
        gone += missing
        queueNotice.add(gone)
        let index = saved.index(in: current?.tracks.map(\.id) ?? [])
        player.restore(current: current, at: index, upcoming: upcoming)
        // The files may have gone while Kvil was closed.
        model.check(player.queue.entries.flatMap(\.album.tracks))
    }

    private struct QueueState: Equatable, Sendable {
        var revision: Int
        var entries: [Int]
        var isStopped: Bool
        var isScanning: Bool
    }

    /// Albums leave the queue when none of their files is in the library any more (QUE-003). While
    /// a scan runs, files that were moved can seem to be gone.
    private func removeGoneAlbums() {
        let states = Observations { [model, player] in
            QueueState(
                revision: model.revision, entries: player.queue.entries.map(\.id),
                isStopped: player.state == .stopped, isScanning: model.snapshot.scan != nil)
        }
        Task { [weak self] in
            var (wasStopped, last) = (true, nil as QueueState?)
            for await state in states {
                guard let self else { return }
                // The library also has news about each track that is analysed.
                if state == last { continue }
                last = state
                // It may have stopped because the files are gone.
                if state.isStopped, !wasStopped, let current = player.queue.current {
                    model.check(current.album.tracks)
                }
                wasStopped = state.isStopped
                guard !state.isScanning, !state.entries.isEmpty else { continue }
                let entries = player.queue.entries
                guard let found = await model.albums(ofTracks: entries.flatMap { $0.album.tracks.map(\.id) })
                else { continue }
                let gone = entries.filter { entry in !entry.album.tracks.contains { found[$0.id] != nil } }
                // A new list makes the output open the playing file again. If that is gone too, it
                // would cut off the music, so all of them wait until it stops.
                if player.state != .stopped, gone.contains(where: { $0.id == player.queue.current?.id }) {
                    continue
                }
                queueNotice.add(player.remove(Set(gone.map(\.id))).map(\.title))
            }
        }
    }

    /// The album as the library knows it now. Nil if all of its tracks are gone.
    private func playable(_ saved: SavedQueue.Album, from track: Int64? = nil) async -> PlayableAlbum? {
        guard let found = await model.albums(ofTracks: saved.tracks), !found.isEmpty else { return nil }
        // The album has another number if it was grouped anew.
        let id = saved.tracks.lazy.compactMap { found[$0] ?? nil }.first ?? saved.id
        guard let album = await model.album(id) else { return nil }
        let tracks = await model.allTracks(id).filter { saved.tracks.contains($0.id) }
        let playable = PlaybackText.playable(
            album, tracks, picked: track, loudness: await model.loudness(id, isWanted: true))
        return playable.tracks.isEmpty ? nil : playable
    }

    private func applyAppearance() { NSApp?.appearance = appearance.native }

    // MARK: - Playing

    /// PLAY-003: playing from anywhere switches to the album. `isSuggested` is for the row in Home.
    func play(
        _ album: LibraryAlbum, from track: Int64? = nil, opensAlbum: Bool = true, isSuggested: Bool = false
    ) async {
        if isSuggested { suggestions.open(album) }
        // Also from the page that was opened from the row.
        let isSuggested = isSuggested || (browser.section == .home && suggestions.opened == album.id)
        var tracks = await model.tracks(album)
        // The file browser also shows tracks that the filters hide.
        if let track, !tracks.contains(where: { $0.id == track }) {
            tracks = await model.allTracks(album.id)
        }
        let playable = PlaybackText.playable(
            album, tracks, picked: track, loudness: await model.loudness(album.id, isWanted: true))
        guard !playable.tracks.isEmpty else { return }
        note(playable, isSuggested)
        player.play(playable, at: playable.tracks.firstIndex { $0.id == track } ?? 0)
        if opensAlbum { browser.showAlbum(album.id) }
    }

    func addToQueue(_ album: LibraryAlbum, isSuggested: Bool = false) async {
        let playable = PlaybackText.playable(
            album, await model.tracks(album), loudness: await model.loudness(album.id, isWanted: true))
        note(playable, isSuggested)
        player.addToQueue(playable)
    }

    /// What Home suggested says less about the user than what was found without it. Otherwise Home would
    /// learn from itself (`Specs/RECOMMENDATIONS.md`).
    private func note(_ album: PlayableAlbum, _ isSuggested: Bool) {
        let tracks = album.tracks.map(\.id)
        if isSuggested { suggestedTracks.formUnion(tracks) } else { suggestedTracks.subtract(tracks) }
    }

    private func save(_ new: Listen) {
        if listen?.id != new.id {
            listen = (new.id, new.start != .continued && suggestedTracks.contains(new.track))
            suggestedTracks.subtract(player.queue.current?.album.tracks.map(\.id) ?? [])
        }
        model.saveListen(AlbumListen(new, isSuggested: listen?.isSuggested == true))
    }

    // MARK: - Organising

    func editInfo(_ tracks: [Int64]) async {
        // Tempos differ within an album, so only one track at a time has a field for it.
        let tempo = tracks.count == 1 ? await model.tempo(tracks[0]) : nil
        editor = InfoEditor(await model.details(tracks), tempo: tempo)
    }

    func editInfo(_ album: LibraryAlbum) async {
        await editInfo(await model.allTracks(album.id).map(\.id))
    }

    func saveEditor() {
        guard let editor, editor.canSave else { return }
        if !editor.changes.isEmpty { model.correct(editor.tracks, editor.changes) }
        if let tempo = editor.tempo, tempo.isChanged { model.setTempo(editor.tracks[0], tempo.result) }
        self.editor = nil
    }

    /// Asks first if folders below the selected ones are included.
    func group(_ folders: Set<String>, as kind: FolderRule.Kind?) {
        guard let request = GroupingRequest(kind, folders, in: browser.tree) else { return }
        if request.included.isEmpty {
            model.group(request)
        } else {
            browser.groupingRequest = request
        }
    }

    func showFolder(of tracks: [LibraryTrack]) {
        browser.showFolders(Set(tracks.map { ($0.path as NSString).deletingLastPathComponent }))
    }

    /// META-024
    func findAlbumArt(in folders: Set<String>) {
        artFinder.find(in: browser.tree.musicFolders(in: folders))
    }

    /// META-009
    func saveAlbumArt(in folders: Set<String>) {
        artSaver.save(in: browser.tree.musicFolders(in: folders))
    }

    /// UI-015
    func showInFinder(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0, isDirectory: false) })
    }

    /// Opens what was found and remembers the choice (SRCH-002, SRCH-004).
    func choose(_ hit: SearchHit) {
        remember(hit)
        switch hit {
        case .artist(let id, let name): browser.open(id.map { .artistID($0) } ?? .artist(name))
        case .album(let album): browser.open(.album(album.id))
        case .track(let track):
            if let album = track.albumID { browser.open(.album(album, track: track.id)) }
        case .genre(let name): browser.open(.genre(name))
        }
    }

    /// For a result that opens by itself.
    func remember(_ hit: SearchHit) {
        model.rememberChoice(hit, for: browser.searchText)
        searchHistory.add(browser.searchText)
    }

    /// Return in a search field, or a click on an earlier search.
    func search(_ text: String) {
        // macOS also sends this right after a suggestion was chosen.
        guard !text.allSatisfy(\.isWhitespace), chosenSuggestion.map({ $0.duration(to: .now) > .milliseconds(300) }) ?? true
        else { return }
        searchHistory.add(text)
        browser.showResults(for: text)
        leaveSearchField()
    }

    /// Goes to Search, with the results below what is opened (SRCH-008, SRCH-009).
    func chooseSuggestion(_ hit: SearchHit) {
        chosenSuggestion = .now
        browser.showResults(for: browser.searchText)
        choose(hit)
        leaveSearchField()
    }

    /// Only what is on the page now.
    var canCopyResults: Bool {
        guard let shownResults, !shownResults.results.isEmpty, browser.section == .search, !browser.isNowPlaying,
            shownResults.text == browser.searchText
        else { return false }
        if case .results? = browser.path.last { return true }
        return browser.path.isEmpty
    }

    /// SRCH-022
    func copyResults() {
        guard canCopyResults, let results = shownResults?.results else { return }
        copy(ResultsTable.text(results, top: copiedResults) { [model] in model.albums(of: $0).count })
        copies += 1
    }

    /// Also what is not shown (SRCH-022).
    func copyAllResults() async {
        guard canCopyResults, !isCopyingAll else { return }
        isCopyingAll = true
        defer { isCopyingAll = false }
        guard let results = try? await model.search(browser.searchText, isLimited: false), !results.isEmpty
        else { return }
        var albums: [String: Int] = [:]
        for hit in results.artists + results.genres { albums[hit.id] = model.albums(of: hit).count }
        copy(await ResultsTable.all(results, albums: albums))
        copies += 1
    }

    // MARK: Saved searches

    /// The saved search whose results are open, however the user got to it. It stays open while its text
    /// is being changed, until Return is pressed.
    var openSavedSearch: SavedSearch? {
        browser.section == .search ? browser.openSearch.flatMap(savedSearch) : nil
    }

    func savedSearch(_ text: String) -> SavedSearch? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.savedSearches.first { $0.text == text }
    }

    /// The rows of the sidebar are the sections and the saved searches.
    var sidebarRow: SidebarRow? {
        get { openSavedSearch.map { .saved($0.id) } ?? browser.section.map { .section($0) } }
        set {
            // The list may also report a row that Kvil chose itself.
            guard newValue != sidebarRow else { return }
            switch newValue {
            case .section(.search) where browser.section == .search: browser.showSectionPage()
            case .section(let section): browser.section = section
            case .saved(let id): model.savedSearches.first { $0.id == id }.map(open)
            case nil: break
            }
        }
    }

    /// The open pages, as the window sees them. macOS closes them all when another row of the sidebar is
    /// highlighted, also when that is only because the open search was saved or deleted. Kvil opens them
    /// again then.
    var openPages: [Route] {
        get { arePagesClosed ? [] : browser.path }
        set {
            guard newValue.isEmpty, !browser.path.isEmpty, settledRow != sidebarRow else {
                browser.path = newValue
                return
            }
            arePagesClosed = true
            Task { withTransaction(\.disablesAnimations, true) { arePagesClosed = false } }
        }
    }
    private var arePagesClosed = false
    /// The highlighted row, a moment after it was highlighted.
    @ObservationIgnored private var settledRow: SidebarRow?

    /// Called when another row is highlighted.
    func settleRow() async {
        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        settledRow = sidebarRow
    }

    /// For a click on the row that is already chosen (UI-047).
    func showChosenRow() {
        if let openSavedSearch { open(openSavedSearch) } else { browser.showSectionPage() }
    }

    func open(_ search: SavedSearch) { browser.showResults(for: search.text) }

    func save(_ editor: SearchEditor) async throws {
        try await model.save(editor.saved?.id, name: editor.name, text: editor.text)
        browser.replaceSearch(editor.saved?.text ?? browser.searchText, with: editor.text)
    }

    /// So that Space plays and pauses again.
    private func leaveSearchField() {
        browser.leaveSearchField()
        window?.makeFirstResponder(nil)
        // A page that opens gives the focus to the first field on it.
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if !browser.isSearching, !browser.path.isEmpty { window?.makeFirstResponder(nil) }
        }
    }

    // MARK: - Media keys

    private func followPlayer() {
        let changes = Observations { [player] in
            Changes(
                info: player.mediaInfo, album: player.queue.current?.album.id,
                canSeek: player.canSeek, jumps: player.positionJumps)
        }
        Task { [weak self] in
            var cover: (album: Int64, data: Data?)?
            for await change in changes {
                guard let self else { return }
                guard var info = change.info, let album = change.album else {
                    media.show(nil)
                    media.showPosition(nil)
                    continue
                }
                if cover?.album != album {
                    media.show(info)  // The cover can take a moment.
                    media.showPosition(player.mediaPosition)
                    cover = (album, await model.coverData(album, .grid))
                    if player.queue.current?.album.id != album { continue }
                    info = player.mediaInfo ?? info
                }
                info.cover = cover?.data
                media.show(info)
                media.showPosition(player.mediaPosition)
            }
        }
    }

    private struct Changes: Equatable, Sendable {
        var info: MediaInfo?
        var album: Int64?
        var canSeek: Bool
        var jumps: Int
    }

    // MARK: - Window

    func attach(_ window: NSWindow?) {
        guard let window, window !== self.window else { return }
        self.window = window
        setWindowClosed(false)
        applyAppearance()
        isFullScreen = window.styleMask.contains(.fullScreen)
        sharing?.attach(window)
        artFinder.window = window
        webArt.window = window
        artSaver.window = window
        for (name, isOpen) in [
            (NSWindow.didBecomeKeyNotification, true), (NSWindow.willCloseNotification, false),
        ] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    self?.sharing?.attach(isOpen ? window : nil)
                    self?.setWindowClosed(!isOpen)
                }
            }
        }
        for (name, value) in [
            (NSWindow.didEnterFullScreenNotification, true),
            (NSWindow.didExitFullScreenNotification, false),
            (NSWindow.willCloseNotification, false),
        ] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.setFullScreen(value) }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                self?.isWindowVisible = window?.occlusionState.contains(.visible) == true
            }
        }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
            }
        }
    }

    func attachSettings(_ window: NSWindow?) {
        guard let window, window !== settingsWindow else { return }
        settingsWindow = window
        sharing?.attach(window, as: .settings)
        for (name, isOpen) in [
            (NSWindow.didBecomeKeyNotification, true), (NSWindow.willCloseNotification, false),
        ] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak self, weak window] _ in
                MainActor.assumeIsolated { self?.sharing?.attach(isOpen ? window : nil, as: .settings) }
            }
        }
    }

    /// The panel belongs to the main window, which shows one sheet at a time.
    var canChooseFolders: Bool {
        model.isLoaded && model.openError == nil && !isWindowClosed
            && editor == nil && searchEditor == nil && languageTarget == nil
    }

    /// Asks for music folders, from anywhere in Kvil (LIB-001).
    func chooseFolders() {
        guard canChooseFolders else { return }
        // Settings can be in front.
        window?.makeKeyAndOrderFront(nil)
        isChoosingFolders = true
    }

    func setWindowClosed(_ value: Bool) {
        isWindowClosed = value
        if value { isChoosingFolders = false }
    }

    /// Lets the backdrop of Now Playing reach the top of the window.
    func setTitleBar(isClear: Bool) {
        window?.titlebarAppearsTransparent = isClear
        window?.titlebarSeparatorStyle = isClear ? .none : .automatic
    }

    func toggleFullScreen() {
        if let window { switchFullScreen(window) }
    }
    /// Tests have no window on the screen.
    @ObservationIgnored var switchFullScreen: (NSWindow) -> Void = { if $0.isVisible { $0.toggleFullScreen(nil) } }

    func setFullScreen(_ value: Bool) {
        isFullScreen = value
        if !value {
            browser.isFilling = false
        } else if openedFullScreen, !browser.isFilling {
            // The user went back while macOS was still on its way.
            setFilling(false)
        }
    }

    /// The picture alone needs the whole display, and leaves full screen again if it was not on before (VIN-016).
    private func setFilling(_ isFilling: Bool) {
        if isFilling {
            openedFullScreen = !isFullScreen
            if openedFullScreen { toggleFullScreen() }
            if window?.isVisible == true { NSCursor.setHiddenUntilMouseMoves(true) }
        } else if openedFullScreen, isFullScreen {
            openedFullScreen = false
            toggleFullScreen()
        }
    }

    /// AUD-012
    private func followFullScreen() {
        let active = Observations { [weak self] in
            guard let self else { return false }
            return keepsDisplayAwake && isFullScreen && browser.isNowPlaying
        }
        Task { [weak sleep] in for await value in active { sleep?.set(value) } }
    }

    private struct HomeState: Equatable, Sendable {
        var isOpen: Bool
        var library: HomeSuggestions.Library
    }

    private func followHome() {
        let states = Observations { [weak self] in
            guard let self else { return nil as HomeState? }
            return HomeState(
                isOpen: model.isLoaded && isWindowVisible && browser.section == .home && browser.path.isEmpty
                    && !browser.isNowPlaying,
                library: .init(count: model.albums.count, filter: model.filter))
        }
        Task { [weak suggestions] in
            for await state in states {
                guard let state else { return }
                await suggestions?.follow(isOpen: state.isOpen, state.library)
            }
        }
    }

    /// WIIM-028. For outputs of this Mac, macOS sees to it.
    private func followNetworkPlayback() {
        let active = Observations { [player] in player.isOnNetwork && player.state == .playing }
        Task { [macSleep] in for await value in active { macSleep.set(value) } }
    }

    // MARK: - Keys

    /// Returns true if the key was used, and nobody else gets it.
    func handle(_ event: NSEvent) -> Bool {
        if let text = event.window?.firstResponder as? NSText,
            KeyAction.belongsToText(
                event.charactersIgnoringModifiers ?? "",
                isCommand: event.modifierFlags.contains(.command), isEditing: true)
        {
            text.interpretKeyEvents([event])
            return true
        }
        guard let window, event.window === window, window.attachedSheet == nil else { return false }
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        if browser.isNowPlaying, !event.isARepeat,
            browser.hiddenKeys.take(isPlain ? event.characters ?? "" : ""), player.queue.current != nil
        {
            browser.isFilling = true
        }
        guard isPlain, let characters = event.characters else { return false }
        if handle(characters, isEditing: window.firstResponder is NSText) { return true }
        guard browser.isNowPlaying else { return false }
        let responder = window.firstResponder
        switch PlayerKey.action(
            for: characters, isGlobe: event.modifierFlags.contains(.function),
            // Other views only have the focus if the user moves between controls with the keyboard.
            isOnControl: responder is NSControl || responder !== window && NSApp.isFullKeyboardAccessEnabled)
        {
        case .close:
            // Back the same way: first to the controls.
            if browser.isFilling { browser.isFilling = false } else { browser.isNowPlaying = false }
        case .ignored: break
        case .passed: return false
        }
        return true
    }

    /// Returns true if the key was used.
    func handle(_ characters: String, isEditing: Bool) -> Bool {
        let context = KeyAction.Context(
            isEditing: isEditing,
            acceptsTyping: browser.acceptsTyping, isTyping: browser.isTyping())
        switch KeyAction.action(for: characters, in: context) {
        case .togglePlay:
            guard player.canPlay else { return false }
            player.togglePlay()
        case .type(let text): browser.type(text)
        case nil: return false
        }
        return true
    }
}

/// Keeps the display awake while asked to, or only the Mac.
@MainActor
final class SleepGuard {
    private let options: ProcessInfo.ActivityOptions
    private let reason: String
    init(
        _ options: ProcessInfo.ActivityOptions = .idleDisplaySleepDisabled,
        reason: String = "Now Playing is shown in full screen"
    ) {
        self.options = options
        self.reason = reason
    }

    private var activity: (any NSObjectProtocol)?
    var isActive: Bool { activity != nil }

    func set(_ isActive: Bool) {
        if isActive, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [options, .userInitiated], reason: reason)
        } else if !isActive, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}

extension AlbumListen {
    init(_ listen: Listen, isSuggested: Bool = false) {
        self.init(
            id: listen.id, track: listen.track, startedAt: listen.startedAt,
            start: isSuggested ? "home" : listen.start.rawValue,
            firstIndex: listen.firstIndex, trackCount: listen.trackCount, lastIndex: listen.lastIndex,
            finishedTracks: listen.finishedTracks, ending: listen.end?.rawValue)
    }
}
