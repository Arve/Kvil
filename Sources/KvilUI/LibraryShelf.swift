import CryptoKit
import Foundation
import KvilLibrary
import KvilNetwork

/// The library as other devices browse it (WIIM-001, SRV-004). It has the same lists as Kvil's own
/// pages, so what the filters hide is not here either.
///
/// The number of an entry is its place, such as "genres/n4f.../12/345" for a track of an album in a
/// genre. An album is in several lists, and players go back to the one that the number tells.
@MainActor
final class LibraryShelf: ServedLibrary {
    private weak var model: LibraryModel?
    private var known: (revision: Int, artists: [AlbumGroup], shelves: Shelves)?
    /// Goes on from the time Kvil started, so that a player does not take an old list for the new one.
    private var number: UInt32
    /// How long a device waits for a library that is being opened.
    private let patience: Duration

    init(_ model: LibraryModel, patience: Duration = .seconds(10)) {
        self.model = model
        self.patience = patience
        number = UInt32(clamping: Int(Date.now.timeIntervalSince1970))
    }

    /// Made again only when something has changed. Sorting a large library takes a moment, so it is
    /// not done on the main thread.
    private func shelves() async -> Shelves? {
        let end = ContinuousClock.now + patience
        while model?.isLoaded == false, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let model, model.isLoaded else { return nil }
        let (revision, albums, artists) = (model.revision, model.albums, model.artistGroups)
        if let known, known.revision == revision, known.shelves.albums == albums, known.artists == artists {
            return known.shelves
        }
        let new = await Shelves.make(albums, artists)
        // Another device may have been first.
        if known?.revision != revision || known?.shelves.albums != albums || known?.artists != artists {
            known = (revision, artists, new)
            number &+= 1
        }
        return new
    }

    func version() async -> UInt32 {
        _ = await shelves()
        return number
    }

    func entry(_ id: String) async -> ServedEntry? {
        guard let place = await place(id) else { return nil }
        if case .track(let tracks, let index) = place.content { return tracks[index] }
        return place.entry
    }

    func page(of id: String, from start: Int, count: Int) async -> ServedPage? {
        guard let shelves = await shelves() else { return nil }
        func page<T>(_ all: [T], _ entry: (T) -> ServedEntry) -> ServedPage {
            ServedPage(entries: all.dropFirst(max(0, start)).prefix(max(0, count)).map(entry), total: all.count)
        }
        if id == "0" { return page(Shelves.Section.allCases) { shelves.entry($0) } }
        guard let place = await place(id) else { return nil }
        switch place.content {
        case .items(let items): return page(items) { Shelves.entry($0, in: id) }
        case .album(let album): return page(await tracks(album, in: id)) { $0 }
        case .track: return nil
        }
    }

    func file(track: Int64, album: Int64) async -> URL? {
        guard let album = await shelves()?.album(album),
            let track = await model?.tracks(album).first(where: { $0.id == track })
        else { return nil }
        return URL(fileURLWithPath: track.path, isDirectory: false)
    }

    func cover(album: Int64) async -> Data? {
        guard await shelves()?.album(album) != nil else { return nil }
        return await model?.coverData(album, .grid)
    }

    // MARK: - Places

    private struct Place {
        enum Content {
            case items([Shelves.Item])
            case album(LibraryAlbum)
            case track([ServedEntry], Int)
        }
        var content: Content
        var entry: ServedEntry
    }

    /// Follows the number from the top. Nil if something on the way is not there.
    private func place(_ id: String) async -> Place? {
        guard id.utf8.count <= 100, let shelves = await shelves() else { return nil }
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 4, let section = parts.first.flatMap(Shelves.Section.init) else { return nil }
        var place = Place(content: .items(shelves.items(section)), entry: shelves.entry(section))
        for part in parts.dropFirst() {
            switch place.content {
            case .items(let items):
                guard let item = items.first(where: { $0.key == part }) else { return nil }
                let entry = Shelves.entry(item, in: place.entry.id)
                switch item {
                case .group(_, let group, _):
                    place = Place(content: .items(group.albums.map { .album($0) }), entry: entry)
                case .album(let album): place = Place(content: .album(album), entry: entry)
                }
            case .album(let album):
                let tracks = await tracks(album, in: place.entry.id)
                let wanted = place.entry.id + "/" + part
                guard let index = tracks.firstIndex(where: { $0.id == wanted }) else { return nil }
                place = Place(content: .track(tracks, index), entry: tracks[index])
            case .track: return nil
            }
        }
        return place
    }

    /// In playing order, and copies of a track once (PLAY-005).
    private func tracks(_ album: LibraryAlbum, in place: String) async -> [ServedEntry] {
        LibraryTrack.playbackOrder(await model?.tracks(album) ?? []).map { track in
            var entry = ServedEntry(
                id: "\(place)/\(track.id)", parent: place,
                kind: .track(track.id, album: album.id, file: URL(fileURLWithPath: track.path, isDirectory: false)),
                title: PlaybackText.title(track))
            entry.artist = track.artist ?? PlaybackText.artist(album)
            entry.album = PlaybackText.title(album)
            entry.genre = track.genre
            entry.number = track.trackNumber
            entry.duration = track.duration
            entry.cover = album.id
            return entry
        }
    }
}

/// The lists, sorted and ready.
struct Shelves: Sendable {
    enum Section: String, CaseIterable {
        case artists, albums, genres, favorites, recent
    }
    enum Item: Sendable {
        case group(String, AlbumGroup, isArtist: Bool)
        case album(LibraryAlbum)

        /// Never a name, which can be of any length and hold any character.
        var key: String {
            switch self {
            case .group(let key, _, _): key
            case .album(let album): "\(album.id)"
            }
        }
    }
    let albums: [LibraryAlbum]
    private let byID: [Int64: LibraryAlbum]
    private let artists: [Item]
    private let genres: [Item]
    private let favorites: [Item]
    private let recent: [Item]

    @concurrent static func make(_ albums: [LibraryAlbum], _ artists: [AlbumGroup]) async -> Shelves {
        Shelves(albums, artists)
    }
    private init(_ albums: [LibraryAlbum], _ groups: [AlbumGroup]) {
        self.albums = albums
        byID = Dictionary(albums.map { ($0.id, $0) }) { first, _ in first }
        artists = groups.map { Self.item($0, isArtist: true) }
        genres = AlbumGroup.genres(albums).map { Self.item($0, isArtist: false) }
        // As on the page in Kvil: artists first.
        favorites =
            groups.favorites.map { Self.item($0, isArtist: true) } + albums.favorites.map { .album($0) }
        recent = albums.recentlyAdded.map { .album($0) }
    }

    private static func item(_ group: AlbumGroup, isArtist: Bool) -> Item {
        if let artist = group.artist { return .group("a\(artist.id)", group, isArtist: isArtist) }
        let digest = SHA256.hash(data: Data(group.name.lowercased().utf8)).prefix(8)
        return .group("n" + digest.map { String(format: "%02x", $0) }.joined(), group, isArtist: isArtist)
    }

    func album(_ id: Int64) -> LibraryAlbum? { byID[id] }

    func items(_ section: Section) -> [Item] {
        switch section {
        case .artists: artists
        case .albums: albums.map { .album($0) }
        case .genres: genres
        case .favorites: favorites
        case .recent: recent
        }
    }

    func entry(_ section: Section) -> ServedEntry {
        let title =
            switch section {
            case .artists: BrowserSection.artists.title
            case .albums: BrowserSection.albums.title
            case .genres: BrowserSection.genres.title
            case .favorites: BrowserSection.favorites.title
            case .recent: String(localized: "Recently Added")
            }
        var entry = ServedEntry(id: section.rawValue, parent: "0", kind: .folder, title: title)
        entry.count = section == .albums ? albums.count : items(section).count
        return entry
    }

    static func entry(_ item: Item, in place: String) -> ServedEntry {
        let id = place + "/" + item.key
        switch item {
        case .group(_, let group, let isArtist):
            var entry = ServedEntry(id: id, parent: place, kind: isArtist ? .artist : .genre, title: group.name)
            entry.count = group.albums.count
            return entry
        case .album(let album):
            // Without a number of tracks, because copies are left out of the list.
            var entry = ServedEntry(id: id, parent: place, kind: .album, title: PlaybackText.title(album))
            entry.artist = PlaybackText.artist(album)
            entry.genre = album.genres.first
            entry.cover = album.id
            return entry
        }
    }
}
