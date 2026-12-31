import Foundation
import KvilLibrary
import Observation

enum BrowserSection: String, Identifiable, Codable {
    case home, search, recentlyPlayed, artists, albums, genres, favorites, folders
    var id: String { rawValue }

    /// The sidebar's groups.
    static let library: [BrowserSection] = [.recentlyPlayed, .artists, .albums, .genres, .favorites]
    static let files: [BrowserSection] = [.folders]

    var title: String {
        switch self {
        case .home: String(localized: "Home")
        case .search: String(localized: "Search")
        case .recentlyPlayed: String(localized: "Recently Played")
        case .artists: String(localized: "Artists")
        case .albums: String(localized: "Albums")
        case .genres: String(localized: "Genres")
        case .favorites: String(localized: "Favorites")
        case .folders: String(localized: "Music Folders")
        }
    }
    var symbol: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        case .recentlyPlayed: "clock"
        case .artists: "music.microphone"
        case .albums: "square.stack"
        case .genres: "guitars"
        case .favorites: "heart"
        case .folders: "folder"
        }
    }
}

enum SidebarRow: Hashable {
    case section(BrowserSection)
    case saved(Int64)
}

extension [LibraryAlbum] {
    /// Newest first (UI-032).
    var recentlyAdded: [LibraryAlbum] {
        filter { $0.addedAt != nil }.sorted { $0.addedAt! > $1.addedAt! }
    }
    /// Newest first (UI-003, UI-023).
    var recentlyPlayed: [LibraryAlbum] {
        filter { $0.lastPlayed != nil }.sorted { $0.lastPlayed! > $1.lastPlayed! }
    }
    var favorites: [LibraryAlbum] { filter(\.isFavorite) }
}

enum Route: Hashable, Codable {
    /// Optionally with a track to point out.
    case album(Int64, track: Int64? = nil)
    case artistID(Int64)
    /// For names that are not an artist, such as "Various Artists", and pages kept by older versions.
    case artist(String)
    case genre(String)
    /// All albums, the newest first (UI-048).
    case recentlyAdded
    /// What plays, and the queue.
    case playing
    /// What a search found (SRCH-008).
    case results(String)

    static func artist(of album: LibraryAlbum) -> Route? {
        album.artistID.map { .artistID($0) } ?? album.artist.map { .artist($0) }
    }
}

/// Albums under one heading, such as an artist or a genre.
struct AlbumGroup: Identifiable, Equatable {
    var name: String
    var albums: [LibraryAlbum]
    /// Nil for genres, "Various Artists" and "Unknown artist".
    var artist: LibraryArtist? = nil
    var id: String { artist.map { "artist:\($0.id)" } ?? name }

    /// By identity where there is one, because two artists can share a name (META-019).
    static func artists(_ albums: [LibraryAlbum], _ artists: [LibraryArtist] = []) -> [AlbumGroup] {
        let known = Dictionary(uniqueKeysWithValues: artists.map { ($0.id, $0) })
        var groups: [Int64: AlbumGroup] = [:]
        var others: [LibraryAlbum] = []
        for album in albums {
            if let artist = album.artistID.flatMap({ known[$0] }) {
                groups[artist.id, default: AlbumGroup(name: artist.name, albums: [], artist: artist)]
                    .albums.append(album)
            } else {
                others.append(album)
            }
        }
        let rest = group(others, unknown: PlaybackText.unknownArtist) {
            [$0.artist ?? ($0.isCompilation ? PlaybackText.variousArtists : nil)]
        }
        let unknown = rest.filter { $0.name == PlaybackText.unknownArtist }
        return (groups.values + rest.filter { $0.name != PlaybackText.unknownArtist }).sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        } + unknown
    }

    /// Albums without a genre get a group of their own, last (UI-024).
    static func genres(_ albums: [LibraryAlbum]) -> [AlbumGroup] {
        group(albums, unknown: String(localized: "No genre")) { $0.genres.isEmpty ? [nil] : $0.genres }
    }

    /// Spellings that differ only in case belong together.
    private static func group(
        _ albums: [LibraryAlbum], unknown: String, by names: (LibraryAlbum) -> [String?]
    ) -> [AlbumGroup] {
        var groups: [String: AlbumGroup] = [:]
        var without = AlbumGroup(name: unknown, albums: [])
        for album in albums {
            var seen: Set<String> = []
            for name in names(album) {
                guard let name else {
                    without.albums.append(album)
                    continue
                }
                let key = name.lowercased()
                guard seen.insert(key).inserted else { continue }
                groups[key, default: AlbumGroup(name: name, albums: [])].albums.append(album)
            }
        }
        let sorted = groups.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return without.albums.isEmpty ? sorted : sorted + [without]
    }
}

extension LibraryAlbum {
    /// Spellings that differ only in case belong together.
    func has(genre: String) -> Bool { genres.contains { $0.lowercased() == genre.lowercased() } }
}

extension [AlbumGroup] {
    var favorites: [AlbumGroup] { filter { $0.artist?.isFavorite == true } }
}

/// Where the user is in the window.
@MainActor
@Observable
final class Browser {
    var section: BrowserSection? = .home {
        didSet {
            guard section != oldValue else { return }
            keptText = nil
            path = []
            searchText = ""  // SRCH-010
        }
    }
    var path: [Route] = [] {
        didSet {
            // Going back shows what each page was found with.
            if section == .search, path != oldValue {
                keptText = nil
                searchText = openSearch ?? ""
            }
        }
    }
    /// Shared by the search field at the top of the window and the one in Search.
    var searchText = "" {
        didSet {
            if let keptText, searchText.isEmpty {
                searchText = keptText
            } else if section == .search, searchText.isEmpty, case .results = path.last {
                path = []
            }
        }
    }
    /// The field at the top of the window has the focus.
    var isSearching = false
    /// macOS empties the field at the top when it loses the focus.
    @ObservationIgnored private var keptText: String?
    /// Raised to put the cursor in the field in Search.
    private(set) var searchFocus = 0
    /// The search whose results are open, or lie below the open page.
    var openSearch: String? {
        path.lazy.compactMap { if case .results(let text) = $0 { text } else { nil } }.last
    }
    var isNowPlaying = false {
        didSet { if !isNowPlaying { (isFilling, hiddenKeys) = (false, HiddenKeys()) } }
    }
    /// Only the picture, on the whole display (VIN-016). It has to be found again each time.
    var isFilling = false {
        didSet { if isFilling != oldValue { fillingChanged(isFilling) } }
    }
    @ObservationIgnored var fillingChanged: (Bool) -> Void = { _ in }
    @ObservationIgnored var hiddenKeys = HiddenKeys()
    /// The chosen group, by section.
    var selectedGroup: [BrowserSection: String] = [:]
    /// Set by the group list, so that typing can find names.
    @ObservationIgnored var groupNames: [String] = []

    // The file browser. An empty selection shows the overview.
    private(set) var tree = FolderTree()
    var selectedFolders: Set<String> = []
    var expandedFolders: Set<String> = []
    /// Waits for the user to confirm folders that were not selected directly.
    var groupingRequest: GroupingRequest?

    @ObservationIgnored private var typed = ""
    @ObservationIgnored private var lastTyped = Date.distantPast

    /// What is kept between launches (UI-033). The queue is kept by `AppSession` (QUE-003).
    struct Place: Codable, Equatable {
        var section: BrowserSection?
        var path: [Route]
        var selectedGroup: [BrowserSection: String]
        var folders: [String]? = nil
    }
    var place: Place {
        get {
            Place(
                section: section, path: path.filter { $0 != .playing }, selectedGroup: selectedGroup,
                folders: selectedFolders.isEmpty ? nil : selectedFolders.sorted())
        }
        set {
            section = newValue.section ?? .home
            path = newValue.path
            selectedGroup = newValue.selectedGroup
            select(Set(newValue.folders ?? []))
        }
    }

    /// Leaves pages whose album or artist is gone.
    func closeMissing(_ albums: [LibraryAlbum]) {
        let valid = path.prefix { route in
            switch route {
            case .playing, .results, .recentlyAdded: true
            case .album(let id, _): albums.contains { $0.id == id }
            case .artistID(let id): albums.contains { $0.artistID == id }
            case .artist(let name):
                AlbumGroup.artists(albums).contains { $0.name.lowercased() == name.lowercased() }
            case .genre(let name): albums.contains { $0.has(genre: name) }
            }
        }
        if valid.count < path.count { path = Array(valid) }
    }

    func open(_ route: Route) {
        isNowPlaying = false
        guard path.last != route else { return }
        // The way back from what was found goes by the results, also when Return was not pressed.
        if section == .search, path.isEmpty || path.last == openSearch.map(Route.results), !searchText.isEmpty {
            path = [.results(searchText), route]
        } else {
            path.append(route)
        }
    }

    /// Leaves the pages opened from the section, for a click on it in the sidebar (UI-047). The chosen
    /// artist, genre or folders stay.
    func showSectionPage() {
        path = []
        guard section == .search else { return }
        searchText = ""
        searchFocus += 1
    }

    /// Shows the results of a search, from anywhere (SRCH-009).
    func showResults(for text: String) {
        isNowPlaying = false
        section = .search
        path = [.results(text)]
        searchText = text  // It may have been changed since the same results were opened.
    }

    /// Follows a change of the search that is open. What was opened from it stays.
    func replaceSearch(_ old: String, with new: String) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard section == .search else { return }
        if openSearch == old {
            path = path.map { $0 == .results(old) ? .results(new) : $0 }
        } else if searchText == old {
            showResults(for: new)
        }
    }

    /// Leaves the field at the top of the window, without clearing the search.
    func leaveSearchField() {
        guard isSearching else { return }
        keptText = searchText
        isSearching = false
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            keptText = nil
        }
    }

    /// Shows an album from outside the browser, such as from the playback bar.
    func showAlbum(_ id: Int64) { open(.album(id)) }

    /// The page with the playing album and the queue (UI-038). Goes back to it if it is open.
    func showPlaying() {
        if let index = path.firstIndex(of: .playing) { path.removeSubrange((index + 1)...) }
        open(.playing)
    }

    /// A group is always chosen. A click on the back button makes the list report none.
    func choose(_ group: String?, in section: BrowserSection) {
        if let group { selectedGroup[section] = group }
    }

    // MARK: Folders

    /// Drops folders that are gone from the selection.
    func setTree(_ new: FolderTree) {
        if new != tree { tree = new }
        let existing = selectedFolders.filter { new.nodes[$0] != nil }
        if existing != selectedFolders { selectedFolders = existing }
    }

    /// The overview is a row in the list of folders.
    static let overviewRow = ""

    /// Clicking the overview selects only that; adding folders to it leaves it. A row is always
    /// chosen: a click on the back button makes the list report none.
    func choose(folderRows rows: Set<String>) {
        if !rows.isEmpty { selectedFolders = rows.subtracting([Self.overviewRow]) }
    }

    private func select(_ folders: Set<String>) {
        selectedFolders = folders
        for folder in folders { expandedFolders.formUnion(FolderTree.parents(of: folder)) }
    }

    /// Shows folders in the file browser, from anywhere (UI-013).
    func showFolders(_ folders: Set<String>) {
        isNowPlaying = false
        isSearching = false
        section = .folders
        path = []
        searchText = ""
        select(folders)
    }

    var acceptsTyping: Bool {
        !isNowPlaying && path.isEmpty && searchText.isEmpty
            && (section == .artists || section == .genres || section == .folders)
    }

    func isTyping(at date: Date = .now) -> Bool {
        acceptsTyping && !typed.isEmpty && date.timeIntervalSince(lastTyped) < 1
    }

    /// KEY-001. A pause of a second starts a new word.
    func type(_ text: String, at date: Date = .now) {
        guard acceptsTyping, let section else { return }
        typed = isTyping(at: date) ? typed + text : text
        lastTyped = date
        if section == .folders {
            let folders = tree.byDepth
            if let index = closestMatch(typed, in: folders.map { ($0 as NSString).lastPathComponent }) {
                select([folders[index]])
            }
            return
        }
        if let index = closestMatch(typed, in: groupNames) {
            selectedGroup[section] = groupNames[index]
        }
    }
}
