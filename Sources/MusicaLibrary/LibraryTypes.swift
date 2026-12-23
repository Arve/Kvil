import Foundation

public struct LibraryRoot: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var path: String
    /// Volume identifier when added, to recognise an unmounted or replaced volume.
    var volumeID: String?
    public var isLocal: Bool
    public var isOnline: Bool
    var isScanPending: Bool
    public var trackCount: Int

    public var name: String { (path as NSString).lastPathComponent }
}

public struct LibraryAlbum: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var title: String?
    public var artist: String?
    public var isCompilation: Bool
    public var isInferred: Bool
    public var isSingle: Bool
    public var hasNumberClash: Bool
    public var trackCount: Int
    /// Empty when no track has a genre. Never guessed (META-004).
    public var genres: [String]
    public var date: String?
    public var isFavorite: Bool
    /// When a track of the album last played to its end.
    public var lastPlayed: Date?
    /// When the first of its tracks entered the library, so later retagging does not make it new.
    public var addedAt: Date? = nil

    public var year: String? {
        date.flatMap { $0.prefix(4).count == 4 && Int($0.prefix(4)) != nil ? String($0.prefix(4)) : nil }
    }
}

public struct LibraryTrack: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var path: String
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var genre: String?
    public var trackNumber: Int?
    /// From the disc tag, or else from the folder's disc marker.
    public var disc: Int?
    public var format: String?
    public var isLossless: Bool
    public var bitRate: Int?
    public var duration: Double?
    public var albumID: Int64?
    public var taggingFidelity: TaggingFidelity
    public var fidelityReason: String
    /// False until the full pass has measured the track (section 9.1).
    public var isMeasured: Bool

    /// LIB-013: lossless first, then the higher bitrate.
    public static func preferred(_ tracks: [LibraryTrack]) -> LibraryTrack? {
        tracks.max {
            ($0.isLossless ? 1 : 0, $0.bitRate ?? 0, -$0.id)
                < ($1.isLossless ? 1 : 0, $1.bitRate ?? 0, -$1.id)
        }
    }

    /// An album's tracks in playing order, with copies of the same track played once (PLAY-005).
    /// A copy the user picked wins over the preferred one.
    public static func playbackOrder(
        _ tracks: [LibraryTrack], picked: Int64? = nil
    ) -> [LibraryTrack] {
        struct Identity: Hashable {
            var disc: Int
            var number: Int
            var title: String
        }
        var copies: [Identity: [LibraryTrack]] = [:]
        var result: [LibraryTrack] = []
        for track in tracks {
            if let number = track.trackNumber, let title = track.title {
                let key = Identity(disc: track.disc ?? 1, number: number, title: title.lowercased())
                copies[key, default: []].append(track)
            } else {
                result.append(track)  // Too little is known to call it a copy.
            }
        }
        result += copies.values.compactMap { group in
            group.first { $0.id == picked } ?? preferred(group)
        }
        return result.sorted { a, b in
            let (left, right) = (a.position, b.position)
            guard left == right else { return left < right }
            return a.path.localizedStandardCompare(b.path) == .orderedAscending
        }
    }

    private var position: (Int, Int) { (disc ?? 1, trackNumber ?? .max) }
}

/// LIB-010, LIB-011
public struct LibraryFilter: Equatable, Sendable {
    public var hidesLossy: Bool
    public var hidesSingles: Bool
    public init(hidesLossy: Bool = false, hidesSingles: Bool = false) {
        self.hidesLossy = hidesLossy
        self.hidesSingles = hidesSingles
    }
}

public struct ScanIssue: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public var path: String
    public var reason: String
}

public struct ScanProgress: Equatable, Sendable {
    public var folder: String
    public var processed: Int
    /// Nil while the folder is still being listed.
    public var total: Int?
}

public struct LibrarySnapshot: Equatable, Sendable {
    public var roots: [LibraryRoot] = []
    public var trackCount = 0
    public var albumCount = 0
    public var singleCount = 0
    public var issueCount = 0
    /// The first issues only; `issueCount` has the total.
    public var issues: [ScanIssue] = []
    public var suggestions: [GroupingSuggestion] = []
    public var scan: ScanProgress?
    /// A problem with the library itself, such as a full disk.
    public var failure: String?
    public init() {}
}

public enum CorrectableField: String, CaseIterable, Sendable {
    case title, artist, album, albumArtist, genre, trackNumber, discNumber
}

struct FileStamp: Equatable, Sendable {
    var size: Int64
    var modified: Double
}

struct KnownFile: Sendable {
    var id: Int64
    var stamp: FileStamp
    var isMissing: Bool
    var hasError: Bool
}

struct ScannedFile: Sendable {
    var path: String
    var stamp: FileStamp
    var result: Result<AudioFileInfo, AudioFileError>
}

struct FileMove: Equatable, Sendable {
    var from: String
    var to: String
}

func isInside(_ path: String, _ folder: String) -> Bool {
    path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
}

func parentFolder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
