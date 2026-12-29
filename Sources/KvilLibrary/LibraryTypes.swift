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
    /// When the music first came out, if known apart from this release (META-017).
    public var originalDate: String? = nil
    /// Nil for compilations and unknown artists (META-019).
    public var artistID: Int64? = nil
    /// One to five stars. Nil when not rated, which says nothing about the album (REC-010).
    public var rating: Int? = nil
    /// Set by the user only (META-026). Empty when unknown.
    public var languages = AlbumLanguages()
    /// Languages that the user has set for single tracks (META-027).
    public var trackLanguages: Set<String> = []
    /// Everything the album is known to hold: its own languages, and those of its tracks.
    public var allLanguages: Set<String> { trackLanguages.union(languages.codes) }

    /// The year of this release, as tagged.
    public var year: String? { date.flatMap(yearPart) }
    public var originalYear: String? { originalDate.flatMap(yearPart) }
}

/// What the files say about which release an album is, in the IDs of MusicBrainz (META-029).
public struct AlbumIdentifiers: Equatable, Sendable {
    /// Nil also if the files disagree.
    public var release: String?
    /// One for each CD.
    public var discs: [String] = []
    /// What MusicBrainz has already said about a disc.
    public var known: [String: [DiscRelease]] = [:]

    public init() {}
}

public struct DiscRelease: Equatable, Sendable {
    public var id: String
    /// What the editions of an album have in common.
    public var group: String?

    public init(id: String, group: String?) { (self.id, self.group) = (id, group) }
}

/// The languages of an album or a track, or that it is instrumental (META-026, META-027).
public struct AlbumLanguages: Equatable, Sendable {
    /// The ISO 639 code for "no linguistic content".
    public static let instrumental = "zxx"
    /// Such as "nb", in the order they were added.
    public private(set) var codes: [String]

    /// The album was tagged by itself, so tagging its artist or folder leaves it alone.
    public private(set) var isOwn: Bool

    init(_ text: String = "", isOwn: Bool = false) {
        codes = text.split(separator: " ").map(String.init)
        self.isOwn = isOwn
    }
    var text: String { codes.joined(separator: " ") }
    public func contains(_ code: String) -> Bool { codes.contains(code) }

    /// An instrumental album has no languages, and the other way round.
    func applying(_ change: LanguageChange) -> AlbumLanguages {
        var new = self
        switch change {
        case .add(let code) where !codes.contains(code):
            new.codes.removeAll { code == Self.instrumental || $0 == Self.instrumental }
            new.codes.append(code)
        case .add: break
        case .remove(let code): new.codes.removeAll { $0 == code }
        case .clear: new.codes = []
        }
        return new
    }
}

public enum LanguageChange: Equatable, Sendable {
    case add(String)
    case remove(String)
    case clear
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
    /// Set for this track by the user. Empty when it follows its album (META-027).
    public var languages = AlbumLanguages()

    /// The lengths that make sense, up to 100 hours. A damaged file can claim anything, also
    /// infinity. Other lengths are unknown (META-004).
    public static let lengths = 0.0...360_000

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
    public var loudness = LoudnessStatus()
    /// Grows when tracks, albums or folders may have changed, but not while measuring.
    public var revision = 0
    /// A problem with the library itself, such as a full disk.
    public var failure: String?
    public init() {}
}

public enum CorrectableField: String, CaseIterable, Sendable {
    case title, artist, album, albumArtist, genre, releaseYear, originalYear, trackNumber, discNumber

    /// Whether the field can hold this text. Empty text means unknown and is always allowed.
    public func accepts(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        let isNumber = text.allSatisfy { $0.isASCII && $0.isNumber }
        return switch self {
        case .releaseYear, .originalYear: isNumber && text.count == 4
        case .trackNumber, .discNumber: isNumber && text.count <= 4 && Int(text)! > 0
        default: true
        }
    }
}

/// A change to one field of a track (META-002, META-018).
public enum Correction: Equatable, Sendable {
    case value(String)
    /// Hides the tag without putting anything in its place.
    case unknown
    /// Back to the tag.
    case original
}

/// What the tags of a track say, and the user's corrections beside them (LIB-005).
public struct TrackDetails: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var path: String
    public var tags: [CorrectableField: String]
    /// A nil value marks the field as unknown.
    public var corrections: [CorrectableField: String?]

    public init(
        id: Int64, path: String, tags: [CorrectableField: String],
        corrections: [CorrectableField: String?] = [:]
    ) {
        self.id = id
        self.path = path
        self.tags = tags
        self.corrections = corrections
    }

    public func value(_ field: CorrectableField) -> String? { corrections[field] ?? tags[field] }
}

/// A folder that directly holds tracks (UI-011).
public struct LibraryFolder: Equatable, Sendable {
    public var path: String
    public var trackCount: Int
    /// Titles of the albums its tracks belong to.
    public var albums: [String]
    public var mark: FolderMark?

    public init(path: String, trackCount: Int, albums: [String] = [], mark: FolderMark? = nil) {
        self.path = path
        self.trackCount = trackCount
        self.albums = albums
        self.mark = mark
    }
}

/// How the user decided a folder is grouped (UI-012).
public struct FolderMark: Equatable, Sendable {
    public var kind: FolderRule.Kind
    /// Every folder the same decision covers.
    public var folders: Set<String>

    public init(kind: FolderRule.Kind, folders: Set<String>) {
        self.kind = kind
        self.folders = folders
    }
}

/// The year at the start of a date such as "1997-05-01".
func yearPart(_ date: String) -> String? {
    let year = date.prefix(4)
    return year.count == 4 && year.allSatisfy { $0.isASCII && $0.isNumber } ? String(year) : nil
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
    /// Read by a version of Kvil that knew fewer tags.
    var isOutdated = false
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

/// One time an album was listened to (REC-015). `start` and `ending` are the words of `Listen` in
/// `KvilPlayback`.
public struct AlbumListen: Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Where it began.
    public var track: Int64
    public var startedAt: Date
    public var start: String
    public var firstIndex: Int
    public var trackCount: Int
    public var lastIndex: Int
    public var finishedTracks: Int
    /// Nil if it is not over, or Kvil was closed first.
    public var ending: String?
    /// The album that the track belongs to now. Only when read from the library.
    public var album: Int64?

    public init(
        id: UUID, track: Int64, startedAt: Date, start: String, firstIndex: Int, trackCount: Int,
        lastIndex: Int, finishedTracks: Int, ending: String? = nil, album: Int64? = nil
    ) {
        self.id = id
        self.track = track
        self.startedAt = startedAt
        self.start = start
        self.firstIndex = firstIndex
        self.trackCount = trackCount
        self.lastIndex = lastIndex
        self.finishedTracks = finishedTracks
        self.ending = ending
        self.album = album
    }
}
