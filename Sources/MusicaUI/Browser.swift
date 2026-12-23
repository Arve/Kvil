import Foundation
import MusicaLibrary
import Observation

enum BrowserSection: String, Identifiable {
    case home, recentlyPlayed, artists, albums, genres, favorites, folders
    var id: String { rawValue }

    /// The sidebar's groups.
    static let library: [BrowserSection] = [.recentlyPlayed, .artists, .albums, .genres, .favorites]
    static let files: [BrowserSection] = [.folders]

    var title: String {
        switch self {
        case .home: "Home"
        case .recentlyPlayed: "Recently Played"
        case .artists: "Artists"
        case .albums: "Albums"
        case .genres: "Genres"
        case .favorites: "Favorites"
        case .folders: "Music Folders"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house"
        case .recentlyPlayed: "clock"
        case .artists: "music.microphone"
        case .albums: "square.stack"
        case .genres: "guitars"
        case .favorites: "star"
        case .folders: "folder"
        }
    }
}

extension [LibraryAlbum] {
    /// Newest first (UI-003, UI-023).
    var recentlyPlayed: [LibraryAlbum] {
        filter { $0.lastPlayed != nil }.sorted { $0.lastPlayed! > $1.lastPlayed! }
    }
    var favorites: [LibraryAlbum] { filter(\.isFavorite) }
}

enum Route: Hashable {
    /// Optionally with a track to point out.
    case album(Int64, track: Int64? = nil)
    case artist(String)
}

/// Albums under one heading, such as an artist or a genre.
struct AlbumGroup: Identifiable, Equatable {
    var name: String
    var albums: [LibraryAlbum]
    var id: String { name }

    static func artists(_ albums: [LibraryAlbum]) -> [AlbumGroup] {
        group(albums, unknown: "Unknown artist") {
            [$0.artist ?? ($0.isCompilation ? "Various Artists" : nil)]
        }
    }

    /// Albums without a genre get a group of their own, last (UI-024).
    static func genres(_ albums: [LibraryAlbum]) -> [AlbumGroup] {
        group(albums, unknown: "No genre") { $0.genres.isEmpty ? [nil] : $0.genres }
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

/// Where the user is in the window.
@MainActor
@Observable
final class Browser {
    var section: BrowserSection? = .albums { didSet { if section != oldValue { path = [] } } }
    var path: [Route] = []
    var searchText = ""
    var isSearching = false
    var isNowPlaying = false
    /// The chosen group, by section.
    var selectedGroup: [BrowserSection: String] = [:]
    /// Set by the group list, so that typing can find names.
    @ObservationIgnored var groupNames: [String] = []

    @ObservationIgnored private var typed = ""
    @ObservationIgnored private var lastTyped = Date.distantPast

    func open(_ route: Route) {
        isNowPlaying = false
        if path.last != route { path.append(route) }
    }

    /// Shows an album from outside the browser, such as from the playback bar.
    func showAlbum(_ id: Int64) { open(.album(id)) }

    var acceptsTyping: Bool {
        !isNowPlaying && path.isEmpty && searchText.isEmpty
            && (section == .artists || section == .genres)
    }

    func isTyping(at date: Date = .now) -> Bool {
        acceptsTyping && !typed.isEmpty && date.timeIntervalSince(lastTyped) < 1
    }

    /// KEY-001. A pause of a second starts a new word.
    func type(_ text: String, at date: Date = .now) {
        guard acceptsTyping, let section else { return }
        typed = isTyping(at: date) ? typed + text : text
        lastTyped = date
        if let index = closestMatch(typed, in: groupNames) {
            selectedGroup[section] = groupNames[index]
        }
    }
}
