import KvilPlayback

/// The playing album and the queue between launches (QUE-003). Only what is needed to find them in
/// the library again.
struct SavedQueue: Codable, Equatable, Sendable {
    struct Album: Codable, Equatable, Sendable {
        var id: Int64
        var title: String
        /// In playing order.
        var tracks: [Int64]
    }
    var current: Album?
    /// The current track.
    var track: Int64?
    var upcoming: [Album]

    init(_ queue: PlaybackQueue) {
        func saved(_ entry: PlaybackQueue.Entry) -> Album {
            Album(id: entry.album.id, title: entry.album.title, tracks: entry.album.tracks.map(\.id))
        }
        current = queue.current.map(saved)
        track = queue.currentTrack?.id
        upcoming = queue.upcoming.map(saved)
    }

    /// Where to go on among the tracks that are left: at the same track, or the first one after it.
    func index(in tracks: [Int64]) -> Int {
        guard let old = current?.tracks, let start = old.firstIndex(where: { $0 == track }) else { return 0 }
        return old[start...].lazy.compactMap { tracks.firstIndex(of: $0) }.first ?? 0
    }
}
