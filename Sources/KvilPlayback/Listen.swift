import Foundation

/// One time an album was listened to, from its start until the user went on to something else. Home
/// learns from these (REC-015). Moving about within the album is the same listen.
public struct Listen: Equatable, Sendable, Identifiable {
    public enum Start: String, Sendable {
        case chosen
        /// It was queued, and its turn came.
        case queue
        /// The user went on with an album that had stopped, also after Kvil was closed.
        case continued
    }
    public enum End: String, Sendable {
        /// The music went past the last song by itself.
        case finished
        /// The user chose another album, or skipped past the last song.
        case left
        /// Not the user's choice in Kvil: the output or the files disappeared, or something else took over.
        case interrupted
    }

    public let id: UUID
    public let start: Start
    public let startedAt: Date
    /// Where it began.
    public let track: Int64
    public let firstIndex: Int
    public let trackCount: Int
    /// The song it is at, or was at when it ended.
    public internal(set) var lastIndex: Int
    /// Songs that played to their end.
    public internal(set) var finishedTracks = 0
    /// Nil while it lasts, and when Kvil was closed before it ended.
    public internal(set) var end: End?
}
