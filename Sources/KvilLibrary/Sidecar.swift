import CryptoKit
import Foundation

/// The `.r128x.json` file beside the music of one folder (section 9.3, `Schemas/r128x.schema.json`).
struct Sidecar: Codable, Equatable, Sendable {
    struct Album: Codable, Equatable, Sendable {
        var title: String?
        var artist: String?
        var hasErrors: Bool?

        enum CodingKeys: String, CodingKey {
            case title, artist
            case hasErrors = "scan_has_errors"
        }
        /// An unknown name has to be written as null, not left out.
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(title, forKey: .title)
            try container.encode(artist, forKey: .artist)
            try container.encodeIfPresent(hasErrors, forKey: .hasErrors)
        }
    }
    struct Loudness: Codable, Equatable, Sendable {
        var loudness: Double
        var range: Double
        var truePeak: Double

        enum CodingKeys: String, CodingKey {
            case loudness = "integrated_loudness_lufs"
            case range = "loudness_range_lu"
            case truePeak = "maximum_true_peak_dbtp"
        }
    }
    struct Gains: Codable, Equatable, Sendable {
        var trackGain: Double
        var trackPeak: Double
        var albumGain: Double
        var albumPeak: Double

        enum CodingKeys: String, CodingKey {
            case trackGain = "track_gain_db"
            case trackPeak = "track_peak"
            case albumGain = "album_gain_db"
            case albumPeak = "album_peak"
        }
    }
    struct Track: Codable, Equatable, Sendable {
        var filename: String
        var fingerprint: String?
        var r128: Loudness?
        var replayGain: Gains?
        var error: String?
        var hasErrors: Bool

        enum CodingKeys: String, CodingKey {
            case filename, r128, error
            case fingerprint = "file_fingerprint"
            case replayGain = "replaygain"
            case hasErrors = "scan_has_errors"
        }
    }

    var schema = "r128x"
    var version = "1.0"
    /// When the newest of the measurements was made.
    var scannedAt: String?
    var album: Album?
    var tracks: [Track]

    enum CodingKeys: String, CodingKey {
        case schema, album, tracks
        case version = "schema_version"
        case scannedAt = "scan_timestamp"
    }

    init(album: Album?, tracks: [Track], scannedAt: Date?) {
        (self.album, self.tracks) = (album, tracks)
        self.scannedAt = scannedAt?.formatted(.iso8601)
    }

    /// Nil if this is not such a file, or its major version is unknown.
    init?(_ data: Data) {
        guard let file = try? JSONDecoder().decode(Self.self, from: data), file.schema == "r128x",
            file.version.wholeMatch(of: /1\.[0-9]+/) != nil
        else { return nil }
        self = file
    }

    /// Later 1.x versions can be read, but writing them again would lose their extra fields.
    var isNewer: Bool { version != "1.0" }

    /// The same results always give the same bytes, so that unchanged files are not written again.
    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    /// Named after the folder, like the logs of section 9.4.
    static func path(in folder: String) -> String {
        "\(folder)/\((folder as NSString).lastPathComponent).r128x.json"
    }
    /// Of the results without their time. Otherwise two Macs that measure the same music would
    /// keep replacing each other's files.
    func digest() throws -> String {
        var results = self
        results.scannedAt = nil
        return Self.digest(try results.data())
    }
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - On disk

    struct Problem: Error, Equatable {
        var reason: String
    }
    static let notUnderstood = "This file could not be understood, so it is left as it is."
    static let writtenByNewer = "This file was made by a newer version, so it is left as it is."

    /// Replaces the file in one step, unless it already holds these results. A file that is not
    /// recognised as Kvil's is never replaced.
    static func write(_ sidecar: Sidecar, to path: String) throws -> FileStamp {
        let url = URL(fileURLWithPath: path)
        do {
            // Does not follow symbolic links.
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path) {
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                    let existing = Sidecar(try Data(contentsOf: url))
                else { throw Problem(reason: notUnderstood) }
                guard !existing.isNewer else { throw Problem(reason: writtenByNewer) }
                if try existing.digest() == sidecar.digest(), let stamp = stamp(path) { return stamp }
            }
            try sidecar.data().write(to: url, options: .atomic)
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem(reason: "This file could not be written. \(error.localizedDescription)")
        }
        return stamp(path) ?? FileStamp(size: 0, modified: 0)
    }

    private static func stamp(_ path: String) -> FileStamp? {
        guard let values = try? URL(fileURLWithPath: path).resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey])
        else { return nil }
        return FileStamp(
            size: Int64(values.fileSize ?? 0),
            modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
    }
}

// MARK: - Keeping the files up to date

extension Library {
    /// Writes the files whose contents have changed, in the background. Nil checks every folder.
    func updateSidecars(_ folders: Set<String>? = nil) {
        guard writesSidecars else { return }
        if let folders { staleSidecars.formUnion(folders) } else { checksAllSidecars = true }
        guard sidecarTask == nil, !isScanning, checksAllSidecars || !staleSidecars.isEmpty
        else { return }  // The end of a scan calls this again.
        sidecarTask = Task(priority: .utility) {
            await self.writeSidecars()
            self.sidecarTask = nil
            await self.publishProgress()
        }
    }

    private func writeSidecars() async {
        while !isScanning, checksAllSidecars || !staleSidecars.isEmpty {
            var folders = staleSidecars.sorted()
            if checksAllSidecars { folders = (try? await store.folderPaths()) ?? [] }
            (staleSidecars, checksAllSidecars) = ([], false)
            for folder in folders {
                sidecarsChecked += 1
                await attempt {
                    guard let sidecar = try await store.sidecar(folder),
                        try await !store.isSidecarCurrent(folder, sidecar.digest()),
                        try await refreshOnlineState().contains(where: { $0.isOnline && isInside(folder, $0.path) })
                    else { return }
                    do {
                        let stamp = try await Self.write(sidecar, to: Sidecar.path(in: folder))
                        try await store.sidecarWritten(folder, stamp, sidecar.digest())
                    } catch let problem as Sidecar.Problem {
                        try await store.sidecarFailed(folder, problem.reason)
                    }
                }
            }
        }
    }

    @concurrent
    private static func write(_ sidecar: Sidecar, to path: String) async throws -> FileStamp {
        try Sidecar.write(sidecar, to: path)
    }

    /// Takes in files that are new, changed or gone since they were last seen (section 9.2).
    func importSidecars(_ walk: FolderWalk, under folder: String, changed: Set<String>) async {
        await attempt {
            let known = try await store.knownSidecars(under: folder)
            for (folder, stamp) in walk.sidecars.sorted(by: { $0.key < $1.key })
            where known[folder] != stamp || changed.contains(folder) {
                try Task.checkCancellation()
                guard let data = await Self.contents(Sidecar.path(in: folder)) else { continue }
                let sidecar = Sidecar(data)
                // Its values can change the gain of an album that has tracks in other folders too.
                (hasNews, checksAllSidecars) = (true, true)
                try await store.importSidecar(
                    folder, stamp, sidecar, sidecar?.digest() ?? Sidecar.digest(data))
            }
            for folder in known.keys where walk.listed.contains(folder) && walk.sidecars[folder] == nil {
                hasNews = true
                try await store.forgetSidecar(folder)
            }
        }
    }
}

// MARK: - Storage

extension LibraryStore {
    func folderPaths() throws -> [String] {
        try db.query(
            "SELECT DISTINCT folder FROM tracks WHERE missing_since IS NULL ORDER BY folder"
        ) { $0.string(0) }
    }

    /// The folders that hold tracks of the same albums as these tracks.
    func folders(sharingAlbumsWith tracks: [Int64]) throws -> Set<String> {
        let ids = String(decoding: try JSONEncoder().encode(tracks), as: UTF8.self)
        return Set(
            try db.query(
                """
                SELECT DISTINCT folder FROM tracks WHERE missing_since IS NULL AND album_id IN
                    (SELECT album_id FROM tracks WHERE id IN (SELECT value FROM json_each(?)))
                """, ids) { $0.string(0) })
    }

    /// The results of one folder. Nil while something in it, or in the rest of its albums, still
    /// has to be measured, because the album gain would change.
    func sidecar(_ folder: String) throws -> Sidecar? {
        let isWaiting = try !db.query(
            """
            SELECT 1 FROM tracks t WHERE \(Self.visible) AND t.measurement_state = 'not_measured'
                AND (t.folder = ?1 OR t.album_id IN (SELECT album_id FROM tracks WHERE folder = ?1
                    AND missing_since IS NULL AND scan_error IS NULL)) LIMIT 1
            """, folder) { $0.int(0) }.isEmpty
        guard !isWaiting else { return nil }
        func round(_ value: Double, _ digits: Int) -> Double {
            let scale = pow(10, Double(digits))
            return (value * scale).rounded() / scale
        }
        /// From the rounded level, so that a library that read it from the file agrees.
        func roundedPeak(_ peak: Double) -> Double {
            round(ReplayGain.peak(round(20 * log10(peak), 2)), 6)
        }
        var isComplete = true
        var albums: [Int64: Sidecar.Album] = [:]
        var newest: Double?
        var tracks = try db.query(
            """
            SELECT t.path, coalesce(t.scan_error, t.measurement_error), t.full_fingerprint,
                m.loudness, m.loudness_range, m.true_peak, m.gain, m.peak, g.gain, g.peak,
                m.measured_at, a.id, a.title, a.artist
            FROM tracks t LEFT JOIN measurements m ON m.track_id = t.id
                LEFT JOIN albums a ON a.id = t.album_id LEFT JOIN album_gains g ON g.album_id = a.id
            WHERE t.folder = ? AND t.missing_since IS NULL
            """, folder
        ) { row in
            var track = Sidecar.Track(
                filename: (row.string(0) as NSString).lastPathComponent, hasErrors: true)
            if let id = row.optionalInt64(11) {
                albums[id] = Sidecar.Album(title: row.optionalString(12), artist: row.optionalString(13))
            }
            if let error = row.optionalString(1) {
                track.error = error
                return track
            }
            guard let fingerprint = row.optionalString(2), !row.isNull(3), !row.isNull(8) else {
                isComplete = false
                return track
            }
            track.hasErrors = false
            track.fingerprint = fingerprint
            track.r128 = .init(
                loudness: round(row.double(3), 2), range: round(row.double(4), 2),
                truePeak: round(row.double(5), 2))
            track.replayGain = .init(
                trackGain: round(row.double(6), 2), trackPeak: roundedPeak(row.double(7)),
                albumGain: round(row.double(8), 2), albumPeak: roundedPeak(row.double(9)))
            newest = max(newest ?? 0, row.double(10))
            return track
        }
        guard isComplete, !tracks.isEmpty else { return nil }
        tracks.sort { $0.filename < $1.filename }
        // A folder can hold several albums, but the file has room for the name of one.
        var album = albums.count == 1 ? albums.first?.value : nil
        album?.hasErrors = tracks.contains(where: \.hasErrors)
        return Sidecar(
            album: album, tracks: tracks, scannedAt: newest.map(Date.init(timeIntervalSince1970:)))
    }

    // MARK: Files

    func knownSidecars(under folder: String) throws -> [String: FileStamp] {
        let (low, high) = Self.range(under: folder)
        return Dictionary(
            try db.query(
                """
                SELECT folder, size, modified FROM sidecars
                WHERE digest IS NOT NULL AND (folder = ? OR folder >= ? AND folder < ?)
                """, folder, low, high
            ) { ($0.string(0), FileStamp(size: $0.int64(1), modified: $0.double(2))) },
            uniquingKeysWith: { first, _ in first })
    }

    /// Whether the file already holds this, as far as is known. Then earlier problems are over.
    func isSidecarCurrent(_ folder: String, _ digest: String) throws -> Bool {
        let error = try db.query(
            "SELECT error FROM sidecars WHERE folder = ? AND digest = ?", folder, digest
        ) { $0.optionalString(0) }.first
        guard let error else { return false }
        if error != nil { try db.run("UPDATE sidecars SET error = NULL WHERE folder = ?", folder) }
        return true
    }

    func sidecarWritten(_ folder: String, _ stamp: FileStamp, _ digest: String) throws {
        try setSidecar(folder, stamp, digest, error: nil)
    }

    private func setSidecar(
        _ folder: String, _ stamp: FileStamp, _ digest: String, error: String?
    ) throws {
        try db.run(
            "INSERT OR REPLACE INTO sidecars VALUES (?, ?, ?, ?, ?, ?)", folder, stamp.size,
            stamp.modified, Date().timeIntervalSince1970, digest, error)
    }

    func sidecarFailed(_ folder: String, _ reason: String) throws {
        try db.run(
            """
            INSERT INTO sidecars VALUES (?1, 0, 0, 0, NULL, ?2)
            ON CONFLICT DO UPDATE SET error = ?2 WHERE error IS NOT ?2
            """, folder, reason)
    }

    func forgetSidecar(_ folder: String) throws {
        try db.run("DELETE FROM sidecars WHERE folder = ?", folder)
    }

    /// Values for tracks that are not measured serve until the pass has compared the fingerprints.
    /// A file that was seen before only helps tracks that are newer in the library, because the
    /// audio of the others may have changed since.
    func importSidecar(
        _ folder: String, _ stamp: FileStamp, _ sidecar: Sidecar?, _ digest: String
    ) throws {
        let seen = try db.query(
            "SELECT seen_at FROM sidecars WHERE folder = ? AND size = ? AND modified = ?", folder,
            stamp.size, stamp.modified) { $0.double(0) }.first
        let entries = Dictionary(
            (sidecar?.tracks ?? []).map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
        let waiting = try db.query(
            """
            SELECT t.path, t.id FROM tracks t WHERE t.folder = ? AND \(Self.visible)
                AND t.measurement_state = 'not_measured' AND t.added_at > ?
            """, folder, seen ?? 0
        ) { (($0.string(0) as NSString).lastPathComponent, $0.int64(1)) }
        try db.transaction {
            for (name, id) in waiting {
                guard let entry = entries[name], !entry.hasErrors, let values = entry.r128,
                    let fingerprint = entry.fingerprint
                else { continue }
                try db.run(
                    "INSERT OR REPLACE INTO log_values VALUES (?, ?, ?, ?, ?, ?)", id,
                    Sidecar.path(in: folder), values.loudness, values.range, values.truePeak,
                    fingerprint)
            }
            let error = sidecar == nil
                ? Sidecar.notUnderstood : sidecar!.isNewer ? Sidecar.writtenByNewer : nil
            try setSidecar(folder, stamp, digest, error: error)
        }
    }
}
