import Foundation

public struct PlayableTrack: Equatable, Sendable, Identifiable {
    public var id: Int64
    public var url: URL
    public var title: String
    public var artist: String?
    /// In seconds, if known.
    public var duration: Double?

    public init(
        id: Int64, url: URL, title: String, artist: String? = nil, duration: Double? = nil
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.artist = artist
        self.duration = duration
    }
}

/// An album with its tracks in playing order.
public struct PlayableAlbum: Equatable, Sendable, Identifiable {
    public var id: Int64
    public var title: String
    public var artist: String?
    public var isSingle: Bool
    public var tracks: [PlayableTrack]
    /// Nil if nothing is known about its loudness.
    public var loudness: Loudness?

    public init(
        id: Int64, title: String, artist: String? = nil, isSingle: Bool = false,
        tracks: [PlayableTrack], loudness: Loudness? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.isSingle = isSingle
        self.tracks = tracks
        self.loudness = loudness
    }
}

/// The playing album and the albums after it. Deliberately has no reorder, shuffle, repeat,
/// remove or clear for the user (QUE-002, QUE-003).
public struct PlaybackQueue: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        /// Differs each time an album is played or queued.
        public let id: Int
        public let album: PlayableAlbum
    }

    /// A track of a queue entry.
    struct Position: Hashable, Sendable {
        var entry: Int
        var track: Int
    }

    public private(set) var current: Entry?
    public private(set) var trackIndex = 0
    public private(set) var upcoming: [Entry] = []
    private var lastID = 0

    public init() {}

    /// The playing album, then the ones after it.
    public var entries: [Entry] { [current].compactMap { $0 } + upcoming }

    public var currentTrack: PlayableTrack? { current?.album.tracks[trackIndex] }

    /// Replaces the current album. Queued albums stay (PLAY-002).
    mutating func play(_ album: PlayableAlbum, at index: Int) {
        guard album.tracks.indices.contains(index) else { return }
        current = entry(album)
        trackIndex = index
    }

    /// Queues a whole album. Singles cannot be queued (QUE-001).
    @discardableResult
    mutating func add(_ album: PlayableAlbum) -> Bool {
        guard !album.isSingle, !album.tracks.isEmpty else { return false }
        upcoming.append(entry(album))
        return true
    }

    /// What was there when Kvil was last open.
    mutating func restore(current album: PlayableAlbum?, at index: Int, upcoming albums: [PlayableAlbum]) {
        if let album { play(album, at: index) }
        upcoming = albums.filter { !$0.tracks.isEmpty }.map { entry($0) }
    }

    /// Only for albums that are gone from the library (QUE-003).
    mutating func remove(_ entries: Set<Int>) {
        upcoming.removeAll { entries.contains($0.id) }
        if let current, entries.contains(current.id) { finish() }
    }

    /// Moves to the next track or queued album. At the end, nothing is current.
    mutating func next() {
        if let current, trackIndex + 1 < current.album.tracks.count {
            trackIndex += 1
        } else {
            current = upcoming.isEmpty ? nil : upcoming.removeFirst()
            trackIndex = 0
        }
    }

    /// On the first track this restarts the album (QUE-003).
    mutating func previous() { trackIndex = max(0, trackIndex - 1) }

    /// Follows the output to a track it has reached.
    mutating func move(to position: Position) {
        if current?.id != position.entry {
            guard let index = upcoming.firstIndex(where: { $0.id == position.entry }) else { return }
            current = upcoming[index]
            upcoming.removeFirst(index + 1)
        }
        trackIndex = position.track
    }

    mutating func finish() {
        current = nil
        trackIndex = 0
    }

    /// Everything from the current track on.
    var remaining: [SinkItem] {
        guard let current else { return [] }
        return Self.items(current).dropFirst(trackIndex) + upcoming.flatMap(Self.items)
    }

    /// The tracks of the current album before the current one.
    var earlier: [SinkItem] {
        current.map { Array(Self.items($0).prefix(trackIndex)) } ?? []
    }

    func album(_ entry: Int) -> PlayableAlbum? {
        current?.id == entry ? current?.album : upcoming.first { $0.id == entry }?.album
    }

    static func items(_ entry: Entry) -> [SinkItem] {
        entry.album.tracks.enumerated().map {
            SinkItem(
                position: Position(entry: entry.id, track: $0.offset), track: $0.element,
                album: .init(
                    id: entry.album.id, title: entry.album.title, artist: entry.album.artist))
        }
    }

    private mutating func entry(_ album: PlayableAlbum) -> Entry {
        lastID += 1
        return Entry(id: lastID, album: album)
    }
}
