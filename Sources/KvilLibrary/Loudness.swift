import Foundation

/// How loud an album is, from its own measurements or else from an earlier log (section 8).
public struct AlbumLoudness: Equatable, Sendable {
    /// The highest Integrated Loudness (LUFS) and true peak (dBTP) of any track. Nil if none is known.
    public var loudest: Double?
    public var peak: Double?
    public var trackCount: Int
    /// Tracks with values from a log, until they are measured.
    public var temporaryCount: Int
    /// Tracks that cannot be measured (NORM-018).
    public var failedCount: Int
    /// Tracks without any value yet.
    public var waitingCount: Int
}

/// A clear difference between an earlier log and Kvil's own measurement (section 9.4).
public struct LoudnessDifference: Identifiable, Equatable, Sendable {
    public struct Values: Equatable, Sendable {
        public var loudness: Double
        public var range: Double
        public var truePeak: Double
    }
    public var id: String { path }
    public var path: String
    public var logged: Values
    public var measured: Values
}

/// The state of the full pass, for the overview.
public struct LoudnessStatus: Equatable, Sendable {
    public var measured = 0
    public var total = 0
    /// Measured tracks whose sound still has to be analysed.
    public var soundWaiting = 0
    /// Those of them that are measured from the beginning, because the user asked for it.
    public var againWaiting = 0
    public var isPaused = false
    public var isRunning = false
    public var temporary = 0
    /// Lists hold the first entries only; the counts are complete.
    public var failureCount = 0
    public var failures: [ScanIssue] = []
    public var differenceCount = 0
    public var differences: [LoudnessDifference] = []
    /// Results that could not be saved beside the music, with the reason.
    public var sidecarProblemCount = 0
    public var sidecarProblems: [ScanIssue] = []
    /// Rows and files that did not match, by log.
    public var unmatchedCount = 0
    public var unmatched: [ScanIssue] = []
    public init() {}
}

/// ReplayGain 2.0 (NORM-026).
enum ReplayGain {
    static let reference = -18.0
    static func gain(_ loudness: Double) -> Double { reference - loudness }
    static func peak(_ truePeak: Double) -> Double { pow(10, truePeak / 20) }
}

// MARK: - The full pass

extension Library {
    /// Measures every track that has no current values, in the background (section 9). Then analyses
    /// how the other tracks sound, if they were measured before that was possible (D-079).
    func measureLoudness() {
        guard measuresLoudness, !isMeasuringPaused, !isScanning else { return }
        guard measuring == nil else {
            measuresAgain = true
            return
        }
        measuresAgain = false
        measuring = Task(priority: .utility) {
            await self.runMeasuring()
            self.measuring = nil
            if self.measuresAgain { self.measureLoudness() }
            await self.publishProgress()
        }
    }

    public func setMeasuringPaused(_ isPaused: Bool) async {
        isMeasuringPaused = isPaused
        if isPaused {
            measuring?.cancel()
            await measuring?.value
        }
        measureLoudness()
        await publishProgress()
    }

    public func setPlaying(_ isPlaying: Bool) { self.isPlaying = isPlaying }

    /// Left and right peak, one byte each, 20 times a second (section 9.2). Tracks that have not been
    /// measured are left out.
    public func grooves(_ tracks: [Int64]) async -> [Int64: Data] {
        var result: [Int64: Data] = [:]
        for track in tracks { result[track] = (try? await store.groove(track)) ?? nil }
        return result
    }

    /// How loud the whole album is, in LUFS, and its highest true peak, where 1 is 0 dBTP. Nil if nothing
    /// in it has been measured.
    public func albumLevel(_ album: Int64) async -> (loudness: Double, peak: Double)? {
        guard let value = (try? await store.albumGain(album)) ?? nil else { return nil }
        return (ReplayGain.reference - value.gain, value.peak)
    }

    /// What playback needs to know about an album. Albums without values are measured next.
    public func loudness(_ album: Int64, isWanted: Bool = false) async -> AlbumLoudness? {
        let loudness = try? await store.loudness(album)
        if isWanted, let loudness, loudness.waitingCount + loudness.temporaryCount > 0 {
            wantedAlbums.removeAll { $0 == album }
            wantedAlbums.append(album)
        }
        return loudness
    }

    private func runMeasuring() async {
        /// Files that could not be reached. They are tried again after the next scan or launch.
        var unavailable: Set<Int64> = []
        var results: [(PendingTrack, Result<PassResult, MeasurementError>)] = []
        var active: Set<Int64> = []
        var lastSave = ContinuousClock.now

        await publishProgress()
        await withTaskGroup(of: (PendingTrack, Result<PassResult, MeasurementError>?).self) { group in
            while true {
                // Each file is read and then measured, so it takes six to keep a network share busy.
                // A scan goes first.
                while active.count < (isPlaying ? 1 : 6), !isScanning, !Task.isCancelled {
                    let offline = ((try? await refreshOnlineState()) ?? []).filter { !$0.isOnline }
                    let wanted = wantedAlbums.last
                    // Results waiting to be saved still look unmeasured in the database.
                    let taken = active.union(unavailable).union(results.map(\.0.id))
                    guard
                        let next = try? await store.nextToMeasure(
                            album: wanted, except: taken,
                            offline: offline.map(\.path))
                    else {
                        guard let wanted else { break }
                        wantedAlbums.removeAll { $0 == wanted }
                        continue
                    }
                    active.insert(next.id)
                    filesMeasured += 1
                    group.addTask { (next, await Self.measured(next)) }
                }
                guard let (track, result) = await group.next() else { break }
                active.remove(track.id)
                switch result {
                case nil: break  // Cancelled.
                case .failure(.unavailable): unavailable.insert(track.id)
                case let result?:
                    results.append((track, result))
                }
                if results.count >= 8 || lastSave.duration(to: .now) > .seconds(5) {
                    let batch = results
                    results = []
                    lastSave = .now
                    await save(batch)
                }
            }
        }
        await save(results)
    }

    private func save(_ batch: [(PendingTrack, Result<PassResult, MeasurementError>)]) async {
        guard !batch.isEmpty else { return }
        await attempt {
            try await store.save(batch)
            try await store.updateAlbumGains()
            updateSidecars(try await store.folders(sharingAlbumsWith: batch.map(\.0.id)))
        }
        await publishProgress()
    }

    @concurrent
    private static func measured(_ track: PendingTrack) async -> Result<PassResult, MeasurementError>? {
        do {
            let result: PassResult =
                track.needsOnlySound
                ? .sound(try AudioMeasurer.sound(track.path))
                : .full(try AudioMeasurer.measure(track.path))
            // If the file changed meanwhile, a scan has to look at it first.
            let values = try? URL(fileURLWithPath: track.path).resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey])
            guard Int64(values?.fileSize ?? -1) == track.stamp.size,
                values?.contentModificationDate?.timeIntervalSince1970 == track.stamp.modified
            else { return .failure(.unavailable) }
            return .success(result)
        } catch let error as MeasurementError {
            return .failure(error)
        } catch {
            return nil
        }
    }

    // MARK: Logs

    /// Imports new and changed logs (section 9.4). A log can arrive before its music does, so its
    /// unmatched rows are tried again when files in its folder have changed.
    func importLogs(
        _ found: [String: FileStamp], under folder: String, changed: Set<String>
    ) async {
        await attempt {
            let known = try await store.knownLogs(under: folder)
            for (path, stamp) in found.sorted(by: { $0.key < $1.key })
            where known[path] != stamp || changed.contains(parentFolder(path)) {
                try Task.checkCancellation()
                guard let data = await Self.contents(path) else { continue }
                (hasNews, checksAllSidecars) = (true, true)
                try await store.importLog(path, stamp, LoudnessLog(data))
            }
        }
    }

    @concurrent
    static func contents(_ path: String) async -> Data? {
        FileManager.default.contents(atPath: path)
    }
}

/// A track waiting for the full pass.
struct PendingTrack: Sendable {
    var id: Int64
    var path: String
    var album: Int64?
    var stamp: FileStamp
    /// Measured before Kvil analysed how tracks sound.
    var needsOnlySound = false
    /// Measured before, but the user wants new values (LIB-014).
    var isAgain = false
}

/// What reading one file gave.
enum PassResult: Sendable {
    case full(Measurement)
    case sound(Sound?)
}

// MARK: - Storage

extension LibraryStore {
    func discardMeasurement(_ id: Int64) throws {
        try db.run(
            """
            UPDATE tracks SET full_fingerprint = NULL, measurement_state = 'not_measured',
                measurement_error = NULL, sound_version = 0
            WHERE id = ? AND measurement_state <> 'not_measured'
            """, id)
        for table in ["measurements", "grooves", "sounds", "likely_tempos"] {
            try db.run("DELETE FROM \(table) WHERE track_id = ?", id)
        }
    }

    /// LIB-014: every file counts as read by an older version, so the old values serve until there are new
    /// ones, and the work goes on after a restart.
    func scanEverythingAgain() throws {
        try db.transaction {
            try db.run("UPDATE tracks SET tag_reader = 0")
            try db.run("UPDATE tracks SET sound_version = -1 WHERE measurement_state = 'measured'")
            try db.run(
                """
                UPDATE tracks SET measurement_state = 'not_measured', measurement_error = NULL
                WHERE measurement_state = 'failed'
                """)
            try db.run("UPDATE roots SET scan_pending = 1")
        }
    }

    /// The next track without current values, of one album or of all. When all have them, the next
    /// whose sound has not been analysed.
    func nextToMeasure(album: Int64?, except: Set<Int64>, offline: [String]) throws -> PendingTrack? {
        func json(_ values: some Encodable) throws -> String {
            String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
        }
        let ranges = offline.map { path in
            let (low, high) = Self.range(under: path)
            return [low, high]
        }
        func next(_ index: String, _ condition: String, _ order: String, onlySound: Bool) throws -> PendingTrack? {
            try db.query(
                """
                SELECT t.id, t.path, t.album_id, t.size, t.modified, t.sound_version < 0 FROM tracks t \(index)
                WHERE \(condition) AND \(Self.visible)
                    \(album == nil ? "AND ?1 IS NULL" : "AND t.album_id = ?1")
                    AND t.id NOT IN (SELECT value FROM json_each(?2))
                    AND NOT EXISTS (SELECT 1 FROM json_each(?3) r WHERE
                        t.path >= json_extract(r.value, '$[0]') AND t.path < json_extract(r.value, '$[1]'))
                ORDER BY \(order) LIMIT 1
                """, album, try json(except.sorted()), try json(ranges)
            ) {
                PendingTrack(
                    id: $0.int64(0), path: $0.string(1), album: $0.optionalInt64(2),
                    stamp: FileStamp(size: $0.int64(3), modified: $0.double(4)),
                    needsOnlySound: onlySound && !$0.bool(5), isAgain: $0.bool(5))
            }.first
        }
        if let track = try next(
            "", "t.measurement_state = 'not_measured'", "t.path", onlySound: false)
        {
            return track
        }
        // An album is only asked for because its loudness is needed.
        guard album == nil else { return nil }
        // SQLite would otherwise sort all measured tracks for every file.
        return try next(
            "INDEXED BY tracks_sound", "t.measurement_state = 'measured' AND t.sound_version < \(Sound.version)",
            "t.sound_version, t.path", onlySound: true)
    }

    func save(_ results: [(PendingTrack, Result<PassResult, MeasurementError>)]) throws {
        try db.transaction {
            for (track, result) in results {
                // A scan may have found another version of the file in the meantime.
                let isCurrent = try !db.query(
                    "SELECT 1 FROM tracks WHERE id = ? AND path = ? AND size = ? AND modified = ?",
                    track.id, track.path, track.stamp.size, track.stamp.modified) { $0.int(0) }.isEmpty
                guard isCurrent else { continue }
                switch result {
                case .failure(.unavailable): continue
                case .failure(.failed) where track.needsOnlySound:
                    try save(nil, of: track.id)  // Its other values are still valid.
                case .success(.sound(let sound)): try save(sound, of: track.id)
                case .failure(.failed(let reason)):
                    try discardMeasurement(track.id)
                    try db.run(
                        "UPDATE tracks SET measurement_state = 'failed', measurement_error = ? WHERE id = ?",
                        reason, track.id)
                case .success(.full(var new)):
                    // Values beside the music win if they are for exactly this audio (9.2), unless the user
                    // wants new ones.
                    if !track.isAgain, let (loudness, range, peak) = try db.query(
                        """
                        SELECT loudness, loudness_range, true_peak FROM log_values
                        WHERE track_id = ? AND fingerprint = ?
                        """, track.id, new.fingerprint,
                        row: { ($0.double(0), $0.double(1), $0.double(2)) }).first
                    {
                        (new.loudness, new.range, new.truePeak) = (loudness, range, peak)
                    }
                    try db.run(
                        """
                        UPDATE tracks SET measurement_state = 'measured', measurement_error = NULL,
                            full_fingerprint = ? WHERE id = ?
                        """, new.fingerprint, track.id)
                    try db.run(
                        "INSERT OR REPLACE INTO measurements VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                        track.id, new.loudness, new.range, new.truePeak,
                        ReplayGain.gain(new.loudness), ReplayGain.peak(new.truePeak),
                        new.blocks.data, Date().timeIntervalSince1970)
                    try db.run("INSERT OR REPLACE INTO grooves VALUES (?, ?)", track.id, new.groove)
                    try save(new.sound, of: track.id)
                }
            }
        }
    }

    private func save(_ sound: Sound?, of track: Int64) throws {
        try db.run("UPDATE tracks SET sound_version = \(Sound.version) WHERE id = ?", track)
        try db.run("DELETE FROM likely_tempos WHERE track_id = ?", track)
        if let sound {
            try db.run("INSERT OR REPLACE INTO sounds VALUES (?, ?)", track, sound.data)
            if !sound.likelyTempos.isEmpty {
                try db.run("INSERT INTO likely_tempos VALUES (?, ?)", track, TrackTempo.data(sound.likelyTempos))
            }
        } else {
            try db.run("DELETE FROM sounds WHERE track_id = ?", track)
        }
    }

    func sound(_ track: Int64) throws -> Sound? {
        try db.query(
            """
            SELECT s.features, l.tempos FROM sounds s LEFT JOIN likely_tempos l ON l.track_id = s.track_id
            WHERE s.track_id = ?
            """, track
        ) { row in
            var sound = Sound(row.data(0))
            sound?.likelyTempos = row.optionalData(1).map(TrackTempo.tempos) ?? []
            return sound
        }.first ?? nil
    }

    /// Recalculates album ReplayGain where the tracks or their measurements changed.
    func updateAlbumGains() throws {
        let changed = try db.query(
            """
            SELECT b.album_id, b.basis FROM (
                SELECT t.album_id, count(*) || ' ' || sum(t.id) || ' ' || total(m.measured_at) AS basis
                FROM tracks t JOIN measurements m ON m.track_id = t.id
                WHERE \(Self.visible) AND t.album_id IS NOT NULL GROUP BY t.album_id
            ) b LEFT JOIN album_gains g ON g.album_id = b.album_id WHERE g.basis IS NOT b.basis
            """) { ($0.int64(0), $0.string(1)) }
        guard !changed.isEmpty else { return }
        try db.transaction {
            for (album, basis) in changed {
                var blocks = LoudnessBlocks()
                var peak = 0.0
                for (data, trackPeak) in try db.query(
                    """
                    SELECT m.blocks, m.peak FROM measurements m JOIN tracks t ON t.id = m.track_id
                    WHERE t.album_id = ? AND \(Self.visible)
                    """, album, row: { ($0.data(0), $0.double(1)) })
                {
                    blocks.add(LoudnessBlocks(data))
                    peak = max(peak, trackPeak)
                }
                guard let loudness = blocks.integrated else { continue }
                try db.run(
                    "INSERT OR REPLACE INTO album_gains VALUES (?, ?, ?, ?)", album,
                    ReplayGain.gain(loudness), peak, basis)
            }
        }
    }

    func albumGain(_ album: Int64) throws -> (gain: Double, peak: Double)? {
        try db.query("SELECT gain, peak FROM album_gains WHERE album_id = ?", album) {
            ($0.double(0), $0.double(1))
        }.first
    }

    func groove(_ track: Int64) throws -> Data? {
        try db.query("SELECT points FROM grooves WHERE track_id = ?", track) { $0.data(0) }.first
    }

    func loudness(_ album: Int64) throws -> AlbumLoudness {
        var result = AlbumLoudness(trackCount: 0, temporaryCount: 0, failedCount: 0, waitingCount: 0)
        for (state, measured, logged) in try db.query(
            """
            SELECT t.measurement_state, m.loudness, m.true_peak, l.loudness, l.true_peak
            FROM tracks t LEFT JOIN measurements m ON m.track_id = t.id
                LEFT JOIN log_values l ON l.track_id = t.id
            WHERE t.album_id = ? AND \(Self.visible)
            """, album,
            row: { row in
                func pair(_ i: Int32) -> (Double, Double)? {
                    row.isNull(i) ? nil : (row.double(i), row.double(i + 1))
                }
                return (row.string(0), pair(1), pair(3))
            })
        {
            result.trackCount += 1
            if state == "failed" {
                result.failedCount += 1
                continue
            }
            guard let (loudness, peak) = measured ?? logged else {
                result.waitingCount += 1
                continue
            }
            if measured == nil { result.temporaryCount += 1 }
            result.loudest = max(result.loudest ?? loudness, loudness)
            result.peak = max(result.peak ?? peak, peak)
        }
        return result
    }

    // MARK: Logs

    func knownLogs(under folder: String) throws -> [String: FileStamp] {
        let (low, high) = Self.range(under: folder)
        return Dictionary(
            uniqueKeysWithValues: try db.query(
                "SELECT path, size, modified FROM loudness_logs WHERE path >= ? AND path < ?", low, high
            ) { ($0.string(0), FileStamp(size: $0.int64(1), modified: $0.double(2))) })
    }

    /// A nil log could not be understood. If the log itself is known, only rows that had no file
    /// before are used, because other files may have changed since it was written.
    func importLog(_ path: String, _ stamp: FileStamp, _ log: LoudnessLog?) throws {
        let earlier = try db.query(
            "SELECT unmatched FROM loudness_logs WHERE path = ? AND size = ? AND modified = ?", path,
            stamp.size, stamp.modified
        ) { try JSONDecoder().decode(LogMismatch.self, from: $0.data(0)) }.first
        let tracks = Dictionary(
            try db.query(
                "SELECT t.path, t.id FROM tracks t WHERE t.folder = ? AND \(Self.visible)",
                parentFolder(path)
            ) { (($0.string(0) as NSString).lastPathComponent, $0.int64(1)) },
            uniquingKeysWith: { first, _ in first })
        var mismatch = LogMismatch(isUnreadable: log == nil)
        if let log {
            let names = log.withoutValues.union(log.entries.map(\.name))
            mismatch.rows = names.filter { tracks[$0] == nil }.sorted()
            mismatch.files = tracks.keys.filter { !names.contains($0) }.sorted()
        }
        try db.transaction {
            if earlier == nil { try db.run("DELETE FROM log_values WHERE log = ?", path) }
            for entry in log?.entries ?? [] where earlier?.rows.contains(entry.name) ?? true {
                guard let id = tracks[entry.name] else { continue }
                try db.run(
                    """
                    INSERT INTO log_values VALUES (?, ?, ?, ?, ?, NULL)
                    ON CONFLICT DO UPDATE SET log = excluded.log, loudness = excluded.loudness,
                        loudness_range = excluded.loudness_range, true_peak = excluded.true_peak
                        WHERE fingerprint IS NULL
                    """, id, path, entry.loudness, entry.range, entry.truePeak)
            }
            try db.run(
                "INSERT OR REPLACE INTO loudness_logs VALUES (?, ?, ?, ?)", path, stamp.size,
                stamp.modified, String(decoding: try JSONEncoder().encode(mismatch), as: UTF8.self))
        }
    }

    // MARK: Status

    func loudnessStatus() throws -> LoudnessStatus {
        var status = LoudnessStatus()
        for (state, count) in try db.query(
            "SELECT measurement_state, count(*) FROM tracks t WHERE \(Self.visible) GROUP BY 1",
            row: { ($0.string(0), $0.int(1)) })
        {
            status.total += count
            if state == "measured" { status.measured = count }
            if state == "failed" { status.failureCount = count }
        }
        (status.soundWaiting, status.againWaiting) =
            try db.query(
                """
                SELECT count(*), ifnull(sum(t.sound_version < 0), 0) FROM tracks t
                WHERE t.measurement_state = 'measured'
                    AND t.sound_version < \(Sound.version) AND \(Self.visible)
                """) { ($0.int(0), $0.int(1)) }.first ?? (0, 0)
        status.failures = try db.query(
            """
            SELECT t.path, t.measurement_error FROM tracks t
            WHERE t.measurement_state = 'failed' AND \(Self.visible) ORDER BY t.path LIMIT 200
            """) { ScanIssue(path: $0.string(0), reason: $0.string(1)) }
        status.temporary = try db.query(
            """
            SELECT count(*) FROM log_values l JOIN tracks t ON t.id = l.track_id
            WHERE t.measurement_state = 'not_measured' AND \(Self.visible)
            """) { $0.int(0) }.first ?? 0
        // At the precision of the logs, which have one decimal.
        let differences = """
            FROM log_values l JOIN measurements m ON m.track_id = l.track_id
                JOIN tracks t ON t.id = l.track_id
            WHERE \(Self.visible) AND max(abs(l.loudness - round(m.loudness, 1)),
                abs(l.loudness_range - round(m.loudness_range, 1)),
                abs(l.true_peak - round(m.true_peak, 1))) > 0.501
            """
        status.differenceCount = try db.query("SELECT count(*) \(differences)") { $0.int(0) }.first ?? 0
        status.differences = try db.query(
            """
            SELECT t.path, l.loudness, l.loudness_range, l.true_peak, m.loudness, m.loudness_range,
                m.true_peak \(differences) ORDER BY t.path LIMIT 200
            """
        ) {
            LoudnessDifference(
                path: $0.string(0),
                logged: .init(loudness: $0.double(1), range: $0.double(2), truePeak: $0.double(3)),
                measured: .init(loudness: $0.double(4), range: $0.double(5), truePeak: $0.double(6)))
        }
        let problems = """
            FROM sidecars s WHERE s.error IS NOT NULL AND EXISTS
                (SELECT 1 FROM tracks t WHERE t.folder = s.folder AND t.missing_since IS NULL)
            """
        status.sidecarProblemCount = try db.query("SELECT count(*) \(problems)") { $0.int(0) }.first ?? 0
        status.sidecarProblems = try db.query(
            "SELECT s.folder, s.error \(problems) ORDER BY s.folder LIMIT 200"
        ) { ScanIssue(path: Sidecar.path(in: $0.string(0)), reason: $0.string(1)) }
        for (path, json) in try db.query(
            "SELECT path, unmatched FROM loudness_logs ORDER BY path",
            row: { ($0.string(0), $0.data(1)) })
        {
            let lines = try JSONDecoder().decode(LogMismatch.self, from: json).lines
            guard !lines.isEmpty else { continue }
            status.unmatchedCount += lines.count
            if status.unmatched.count < 200 {
                status.unmatched.append(ScanIssue(path: path, reason: lines.joined(separator: "\n")))
            }
        }
        return status
    }
}
