import Foundation

/// The library database. Every write is a transaction, so an interruption loses at most one batch.
actor LibraryStore {
    /// What similarity rests on, and how many changes had been written to the database then.
    var checkedSounds: (changes: Int64?, state: [String])?
    let db: Database

    init(path: String) throws {
        let db = try Database(path: path)
        try Self.migrate(db)
        // Artists of albums from before they had an identity.
        try db.transaction { try Self.assignArtists(db) }
        self.db = db
    }

    // MARK: - Schema

    static let migrations = [
        """
        CREATE TABLE roots (
            id INTEGER PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            volume_id TEXT,
            is_local INTEGER NOT NULL,
            is_online INTEGER NOT NULL DEFAULT 1,
            scan_pending INTEGER NOT NULL DEFAULT 1
        );
        CREATE TABLE albums (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT,
            artist TEXT,
            is_compilation INTEGER NOT NULL,
            is_inferred INTEGER NOT NULL,
            is_single INTEGER NOT NULL,
            has_number_clash INTEGER NOT NULL
        );
        CREATE TABLE tracks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL UNIQUE,
            folder TEXT NOT NULL,
            size INTEGER NOT NULL,
            modified REAL NOT NULL,
            quick_fingerprint TEXT,
            full_fingerprint TEXT,
            measurement_state TEXT NOT NULL DEFAULT 'not_measured',
            scan_error TEXT,
            missing_since REAL,
            added_at REAL NOT NULL,
            format TEXT, is_lossless INTEGER, bit_rate INTEGER, sample_rate REAL,
            bit_depth INTEGER, channels INTEGER, duration REAL,
            title TEXT, artist TEXT, album TEXT, album_artist TEXT, genre TEXT, date TEXT,
            track_number INTEGER, track_total INTEGER, disc_number INTEGER, disc_total INTEGER,
            is_compilation INTEGER NOT NULL DEFAULT 0,
            album_id INTEGER REFERENCES albums(id) ON DELETE SET NULL,
            effective_disc INTEGER,
            tagging_fidelity TEXT NOT NULL DEFAULT 'low',
            fidelity_reason TEXT NOT NULL DEFAULT ''
        );
        CREATE INDEX tracks_album ON tracks(album_id);
        CREATE INDEX tracks_folder ON tracks(folder);
        CREATE INDEX tracks_quick_fingerprint ON tracks(quick_fingerprint);
        CREATE INDEX tracks_errors ON tracks(path) WHERE scan_error IS NOT NULL;
        CREATE TABLE track_corrections (
            track_id INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
            field TEXT NOT NULL,
            value TEXT,
            PRIMARY KEY (track_id, field)
        ) WITHOUT ROWID;
        CREATE TABLE folder_rules (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            covers_all_tracks INTEGER NOT NULL,
            title_key TEXT,
            includes_untagged INTEGER NOT NULL
        );
        CREATE TABLE folder_rule_folders (
            rule_id INTEGER NOT NULL REFERENCES folder_rules(id) ON DELETE CASCADE,
            folder TEXT NOT NULL,
            PRIMARY KEY (rule_id, folder)
        ) WITHOUT ROWID;
        CREATE TABLE suggestions (position INTEGER PRIMARY KEY, json TEXT NOT NULL);
        CREATE TABLE moves (
            id INTEGER PRIMARY KEY, old_path TEXT NOT NULL, new_path TEXT NOT NULL,
            moved_at REAL NOT NULL
        );
        """,
        // P4. The updates make one scan read the older iTunes genre tag that P2 missed.
        """
        CREATE TABLE plays (
            id INTEGER PRIMARY KEY,
            track_id INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
            finished_at REAL NOT NULL
        );
        CREATE INDEX plays_track ON plays(track_id, finished_at);
        CREATE TABLE favorites (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE,
            added_at REAL NOT NULL
        );
        CREATE TABLE chosen_covers (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE,
            file TEXT NOT NULL
        );
        CREATE TABLE search_choices (
            query TEXT NOT NULL, item TEXT NOT NULL, count INTEGER NOT NULL,
            PRIMARY KEY (query, item)
        ) WITHOUT ROWID;
        UPDATE roots SET scan_pending = 1 WHERE EXISTS
            (SELECT 1 FROM tracks WHERE genre IS NULL AND format IN ('ALAC', 'AAC'));
        UPDATE tracks SET modified = 0 WHERE genre IS NULL AND format IN ('ALAC', 'AAC');
        """,
        // P4 part B. One scan rereads files that an older version of the tag reader has read.
        """
        ALTER TABLE tracks ADD COLUMN original_date TEXT;
        ALTER TABLE tracks ADD COLUMN tag_reader INTEGER NOT NULL DEFAULT 1;
        UPDATE roots SET scan_pending = 1;
        """,
        // P5. The update makes one scan look for loudness logs.
        """
        ALTER TABLE tracks ADD COLUMN measurement_error TEXT;
        CREATE TABLE measurements (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
            loudness REAL NOT NULL, loudness_range REAL NOT NULL, true_peak REAL NOT NULL,
            gain REAL NOT NULL, peak REAL NOT NULL, blocks BLOB NOT NULL, measured_at REAL NOT NULL
        );
        CREATE TABLE grooves (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
            points BLOB NOT NULL
        );
        CREATE TABLE album_gains (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE,
            gain REAL NOT NULL, peak REAL NOT NULL, basis TEXT NOT NULL
        );
        CREATE TABLE loudness_logs (
            path TEXT PRIMARY KEY, size INTEGER NOT NULL, modified REAL NOT NULL,
            unmatched TEXT NOT NULL
        );
        CREATE TABLE log_values (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
            log TEXT NOT NULL, loudness REAL NOT NULL, loudness_range REAL NOT NULL,
            true_peak REAL NOT NULL
        );
        CREATE INDEX tracks_measurement ON tracks(measurement_state, path);
        UPDATE roots SET scan_pending = 1;
        """,
        // P5 part B. The digest is that of the file on disk. Values from a sidecar have the
        // fingerprint of their audio; those from a log do not.
        """
        CREATE TABLE sidecars (
            folder TEXT PRIMARY KEY, size INTEGER NOT NULL, modified REAL NOT NULL,
            seen_at REAL NOT NULL, digest TEXT, error TEXT
        );
        ALTER TABLE log_values ADD COLUMN fingerprint TEXT;
        """,
        // Artists with an identity of their own (D-063). `by_user` marks what the user decided: that
        // a spelling, or one album, belongs to an artist. Nothing sets it yet (TBD-015).
        """
        CREATE TABLE artists (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL);
        CREATE TABLE artist_spellings (
            spelling TEXT PRIMARY KEY,
            artist_id INTEGER NOT NULL REFERENCES artists(id) ON DELETE CASCADE,
            by_user INTEGER NOT NULL DEFAULT 0
        ) WITHOUT ROWID;
        CREATE INDEX artist_spellings_artist ON artist_spellings(artist_id);
        CREATE TABLE favorite_artists (
            artist_id INTEGER PRIMARY KEY REFERENCES artists(id) ON DELETE CASCADE,
            added_at REAL NOT NULL
        );
        ALTER TABLE albums ADD COLUMN artist_id INTEGER REFERENCES artists(id) ON DELETE SET NULL;
        ALTER TABLE albums ADD COLUMN artist_by_user INTEGER NOT NULL DEFAULT 0;
        CREATE INDEX albums_artist ON albums(artist_id);
        """,
        // Spellings are exact, so that only the user joins artists (D-065). Each artist keeps its
        // identity under the name it is shown with. Other spellings get artists of their own.
        """
        DELETE FROM artist_spellings WHERE NOT by_user;
        INSERT OR IGNORE INTO artist_spellings (spelling, artist_id) SELECT name, id FROM artists;
        """,
        // Album art found online (META-025). Without a file, the user has removed it.
        """
        CREATE TABLE found_art (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE, file TEXT
        );
        """,
        // Without a row, the album is not rated (UI-044).
        """
        CREATE TABLE ratings (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE,
            stars INTEGER NOT NULL CHECK (stars BETWEEN 1 AND 5)
        );
        """,
        // Languages set by the user (META-026), as codes with spaces between. `is_own` marks an album
        // tagged by itself, which tagging an artist or a folder leaves alone.
        """
        CREATE TABLE album_languages (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE,
            codes TEXT NOT NULL, is_own INTEGER NOT NULL
        );
        """,
        // Without a row, the track follows its album (META-027).
        """
        CREATE TABLE track_languages (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE, codes TEXT NOT NULL
        );
        """,
        // How tracks sound (D-079). `sound_version` tells which analysis a track has been through, also
        // when it found nothing to describe. A pair of albums that are not similar has the lower first.
        """
        ALTER TABLE tracks ADD COLUMN sound_version INTEGER NOT NULL DEFAULT 0;
        CREATE INDEX tracks_sound ON tracks(sound_version, path) WHERE measurement_state = 'measured';
        CREATE TABLE sounds (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE,
            features BLOB NOT NULL
        );
        CREATE TABLE not_similar (
            album_id INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
            other_id INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
            PRIMARY KEY (album_id, other_id), CHECK (album_id < other_id)
        ) WITHOUT ROWID;
        CREATE INDEX not_similar_other ON not_similar(other_id);
        """,
        // Unusual MP3 files can be opened now, so files that could not be are tried once more.
        """
        UPDATE tracks SET measurement_state = 'not_measured', measurement_error = NULL
            WHERE measurement_state = 'failed'
                AND measurement_error = 'The file cannot be opened as audio.';
        """,
        // Artists that the user never wants recommended (REC-014).
        """
        CREATE TABLE unrecommended_artists (
            artist_id INTEGER PRIMARY KEY REFERENCES artists(id) ON DELETE CASCADE
        );
        """,
        // Searches with a name (SRCH-014).
        "CREATE TABLE saved_searches (id INTEGER PRIMARY KEY, name TEXT NOT NULL, text TEXT NOT NULL);",
        // How albums are listened to, for Home (REC-015). The track tells the album, also after albums
        // are grouped anew. Without `ending`, it is not over, or Kvil was closed.
        """
        CREATE TABLE listens (
            id TEXT PRIMARY KEY,
            track_id INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
            started_at REAL NOT NULL,
            start TEXT NOT NULL,
            first_index INTEGER NOT NULL,
            track_count INTEGER NOT NULL,
            last_index INTEGER NOT NULL,
            finished_tracks INTEGER NOT NULL,
            ending TEXT
        ) WITHOUT ROWID;
        CREATE INDEX listens_track ON listens(track_id, started_at);
        """,
        // Albums to suggest less often (REC-011), and when the user has seen albums among the suggestions
        // in Home, at most once a day (REC-012).
        """
        CREATE TABLE suggested_less (
            album_id INTEGER PRIMARY KEY REFERENCES albums(id) ON DELETE CASCADE
        );
        CREATE TABLE suggestions_seen (
            album_id INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
            seen_at REAL NOT NULL, PRIMARY KEY (album_id, seen_at)
        ) WITHOUT ROWID;
        """,
        // Every text tag, each distinct one once (META-028). One scan reads the files again. And what
        // MusicBrainz has said about a CD, so that it is asked only once (META-029).
        """
        CREATE TABLE tags (
            id INTEGER PRIMARY KEY, name TEXT NOT NULL, value TEXT NOT NULL, UNIQUE (name, value)
        );
        CREATE TABLE track_tags (
            track_id INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
            tag_id INTEGER NOT NULL REFERENCES tags(id), PRIMARY KEY (track_id, tag_id)
        ) WITHOUT ROWID;
        CREATE INDEX track_tags_tag ON track_tags(tag_id);
        CREATE TABLE disc_releases (
            disc_id TEXT NOT NULL, release_id TEXT NOT NULL, group_id TEXT,
            PRIMARY KEY (disc_id, release_id)
        ) WITHOUT ROWID;
        UPDATE roots SET scan_pending = 1;
        """,
        // Tempos that the analysis found besides the best one, and what the user has chosen (META-032).
        """
        CREATE TABLE likely_tempos (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE, tempos BLOB NOT NULL
        );
        CREATE TABLE chosen_tempos (
            track_id INTEGER PRIMARY KEY REFERENCES tracks(id) ON DELETE CASCADE, tempo REAL NOT NULL
        );
        """,
    ]

    private static func migrate(_ db: Database) throws {
        let version = try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0
        guard version <= migrations.count else {
            throw DatabaseError(
                description: "The library was created by a newer version of Kvil.")
        }
        for (index, sql) in migrations.enumerated().dropFirst(version) {
            try db.transaction {
                try db.script(sql)
                try db.script("PRAGMA user_version = \(index + 1)")
            }
        }
    }

    /// Rows changed since opening. Lets tests check that idle rescans write nothing (PERF-003).
    var totalChanges: Int { db.totalChanges }

    // MARK: - Roots

    func addRoot(path: String, volumeID: String?, isLocal: Bool) throws {
        try db.run(
            "INSERT OR IGNORE INTO roots (path, volume_id, is_local) VALUES (?, ?, ?)",
            path, volumeID, isLocal)
    }

    /// Keeps the tracks as missing, with their corrections, in case the folder is added again.
    func removeRoot(_ id: Int64) throws {
        try db.transaction {
            guard let path = try db.query("SELECT path FROM roots WHERE id = ?", id, row: { $0.string(0) }).first
            else { return }
            try db.run("DELETE FROM roots WHERE id = ?", id)
            let others = try db.query("SELECT path FROM roots") { $0.string(0) }
            let orphans = try knownFiles(under: path)
                .filter { file in !others.contains { isInside(file.key, $0) } }
            try setMissing(orphans.values.map(\.id))
        }
    }

    func setOnline(_ id: Int64, _ isOnline: Bool) throws {
        try db.run(
            "UPDATE roots SET is_online = ?1 WHERE id = ?2 AND is_online <> ?1", isOnline, id)
    }

    func setScanPending(_ id: Int64, _ isPending: Bool) throws {
        try db.run(
            "UPDATE roots SET scan_pending = ?1 WHERE id = ?2 AND scan_pending <> ?1", isPending,
            id)
    }

    func roots() throws -> [LibraryRoot] {
        let rows = try db.query(
            "SELECT id, path, volume_id, is_local, is_online, scan_pending FROM roots ORDER BY path"
        ) {
            LibraryRoot(
                id: $0.int64(0), path: $0.string(1), volumeID: $0.optionalString(2),
                isLocal: $0.bool(3), isOnline: $0.bool(4), isScanPending: $0.bool(5),
                trackCount: 0)
        }
        return try rows.map { root in
            var root = root
            let (low, high) = Self.range(under: root.path)
            root.trackCount =
                try db.query(
                    "SELECT count(*) FROM tracks WHERE path >= ? AND path < ? AND missing_since IS NULL",
                    low, high
                ) { $0.int(0) }.first ?? 0
            return root
        }
    }

    // MARK: - Scanning

    /// Index range of all paths below a folder. "0" is the character after "/".
    static func range(under folder: String) -> (String, String) {
        folder == "/" ? ("/", "0") : (folder + "/", folder + "0")
    }

    func knownFiles(under folder: String) throws -> [String: KnownFile] {
        let (low, high) = Self.range(under: folder)
        let rows = try db.query(
            """
            SELECT path, id, size, modified, missing_since IS NOT NULL, scan_error IS NOT NULL,
                tag_reader < \(AudioFileReader.version)
                    OR ifnull(sample_rate, 0) > \(AudioFileReader.maximumSampleRate)
            FROM tracks WHERE path >= ? AND path < ?
            """, low, high
        ) {
            (
                $0.string(0),
                KnownFile(
                    id: $0.int64(1), stamp: FileStamp(size: $0.int64(2), modified: $0.double(3)),
                    isMissing: $0.bool(4), hasError: $0.bool(5), isOutdated: $0.bool(6))
            )
        }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Saves one batch. A new path whose audio matches a track that is gone is a move (LIB-006).
    func save(_ files: [ScannedFile], isGone: @Sendable (String) -> Bool) throws -> [FileMove] {
        try db.transaction {
            var moves: [FileMove] = []
            for file in files {
                if let id = try trackID(path: file.path) {
                    try update(id, file)
                } else if let (id, oldPath) = try movedTrack(file, isGone: isGone) {
                    try update(id, file)
                    try db.run(
                        "INSERT INTO moves (old_path, new_path, moved_at) VALUES (?, ?, ?)",
                        oldPath, file.path, Date().timeIntervalSince1970)
                    moves.append(FileMove(from: oldPath, to: file.path))
                } else {
                    try db.run(
                        "INSERT INTO tracks (path, folder, size, modified, added_at) VALUES (?, ?, 0, 0, ?)",
                        file.path, parentFolder(file.path), Date().timeIntervalSince1970)
                    try update(db.lastInsertID, file)
                }
            }
            return moves
        }
    }

    private func trackID(path: String) throws -> Int64? {
        try db.query("SELECT id FROM tracks WHERE path = ?", path) { $0.int64(0) }.first
    }

    private func movedTrack(
        _ file: ScannedFile, isGone: (String) -> Bool
    ) throws -> (Int64, String)? {
        guard case .success(let info) = file.result else { return nil }
        let name = (file.path as NSString).lastPathComponent
        let candidates = try db.query(
            "SELECT id, path FROM tracks WHERE quick_fingerprint = ? ORDER BY id",
            info.quickFingerprint
        ) { ($0.int64(0), $0.string(1)) }.filter { isGone($0.1) }
        return candidates.first { ($0.1 as NSString).lastPathComponent == name }
            ?? candidates.first
    }

    private func update(_ id: Int64, _ file: ScannedFile) throws {
        // Only the full pass can tell whether a changed file still has the same audio (9.2).
        let isUnchanged = try !db.query(
            "SELECT 1 FROM tracks WHERE id = ? AND size = ? AND modified = ?", id, file.stamp.size,
            file.stamp.modified) { $0.int(0) }.isEmpty
        if !isUnchanged { try discardMeasurement(id) }
        try db.run(
            """
            UPDATE tracks SET path = ?, folder = ?, size = ?, modified = ?, missing_since = NULL
            WHERE id = ?
            """, file.path, parentFolder(file.path), file.stamp.size, file.stamp.modified, id)
        switch file.result {
        case .failure(let error):
            try db.run("UPDATE tracks SET scan_error = ? WHERE id = ?", error.description, id)
        case .success(let info):
            // Changed audio has nothing to do with what an earlier log says about it.
            try db.run(
                """
                DELETE FROM log_values WHERE track_id IN
                    (SELECT id FROM tracks WHERE id = ? AND quick_fingerprint IS NOT ?)
                """, id, info.quickFingerprint)
            let (tags, audio) = (info.tags, info.properties)
            try db.run(
                """
                UPDATE tracks SET scan_error = NULL, quick_fingerprint = ?,
                    format = ?, is_lossless = ?, bit_rate = ?, sample_rate = ?, bit_depth = ?,
                    channels = ?, duration = ?, title = ?, artist = ?, album = ?,
                    album_artist = ?, genre = ?, date = ?, track_number = ?, track_total = ?,
                    disc_number = ?, disc_total = ?, is_compilation = ?, original_date = ?,
                    tag_reader = \(AudioFileReader.version)
                WHERE id = ?
                """, info.quickFingerprint, audio.format, audio.isLossless, audio.bitRate,
                audio.sampleRate, audio.bitDepth, audio.channels, audio.duration, tags.title,
                tags.artist, tags.album, tags.albumArtist, tags.genre, tags.date,
                tags.trackNumber, tags.trackTotal, tags.discNumber, tags.discTotal,
                tags.isCompilation, tags.originalDate, id)
            try saveTags(id, info.allTags)
        }
    }

    private func saveTags(_ track: Int64, _ tags: Set<FileTag>) throws {
        let old = Dictionary(
            uniqueKeysWithValues: try db.query(
                "SELECT name, value, id FROM tags JOIN track_tags ON tag_id = id WHERE track_id = ?", track
            ) { (FileTag(name: $0.string(0), value: $0.string(1)), $0.int64(2)) })
        for (tag, id) in old where !tags.contains(tag) {
            try db.run("DELETE FROM track_tags WHERE track_id = ? AND tag_id = ?", track, id)
            try db.run(
                "DELETE FROM tags WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM track_tags WHERE tag_id = ?1)", id)
        }
        for tag in tags where old[tag] == nil {
            try db.run("INSERT OR IGNORE INTO tags (name, value) VALUES (?, ?)", tag.name, tag.value)
            try db.run(
                "INSERT INTO track_tags SELECT ?, id FROM tags WHERE name = ? AND value = ?",
                track, tag.name, tag.value)
        }
    }

    func fileTags(_ track: Int64) throws -> Set<FileTag> {
        Set(try db.query(
            "SELECT name, value FROM tags JOIN track_tags ON tag_id = id WHERE track_id = ?", track
        ) { FileTag(name: $0.string(0), value: $0.string(1)) })
    }

    /// The distinct values of a tag in an album's files. It has other names in other formats.
    func tagValues(_ names: [String], album: Int64) throws -> Set<String> {
        var values: Set<String> = []
        for name in names {
            values.formUnion(try db.query(
                """
                SELECT DISTINCT g.value FROM tracks t JOIN track_tags l ON l.track_id = t.id
                    JOIN tags g ON g.id = l.tag_id
                WHERE t.album_id = ? AND \(Self.visible) AND g.name = ?
                """, album, name) { $0.string(0) })
        }
        return values
    }

    func discReleases(_ disc: String) throws -> [DiscRelease] {
        try db.query("SELECT release_id, group_id FROM disc_releases WHERE disc_id = ?", disc) {
            DiscRelease(id: $0.string(0), group: $0.optionalString(1))
        }
    }

    func setDiscReleases(_ disc: String, _ releases: [DiscRelease]) throws {
        try db.transaction {
            try db.run("DELETE FROM disc_releases WHERE disc_id = ?", disc)
            for release in releases {
                try db.run(
                    "INSERT OR IGNORE INTO disc_releases VALUES (?, ?, ?)", disc, release.id, release.group)
            }
        }
    }

    func markMissing(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try db.transaction { try setMissing(ids) }
    }

    private func setMissing(_ ids: [Int64]) throws {
        let now = Date().timeIntervalSince1970
        for id in ids {
            try db.run(
                "UPDATE tracks SET missing_since = ? WHERE id = ? AND missing_since IS NULL", now,
                id)
        }
    }

    /// Unmarks files that came back unchanged.
    func markPresent(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try db.transaction {
            for id in ids {
                try db.run("UPDATE tracks SET missing_since = NULL WHERE id = ?", id)
            }
        }
    }

    /// Keeps folder rules when a whole folder has moved to one new place (LIB-006, UI-014).
    func moveFolderRules(_ moves: [FileMove]) throws {
        let targets = Dictionary(grouping: moves) { parentFolder($0.from) }
            .mapValues { Set($0.map { parentFolder($0.to) }) }
        try db.transaction {
            for (old, new) in targets where new.count == 1 && new.first! != old {
                let remaining = try db.query(
                    "SELECT 1 FROM tracks WHERE folder = ? AND missing_since IS NULL LIMIT 1", old
                ) { $0.int(0) }
                guard remaining.isEmpty else { continue }
                try db.run(
                    "UPDATE OR REPLACE folder_rule_folders SET folder = ? WHERE folder = ?",
                    new.first!, old)
            }
        }
    }

    // MARK: - Grouping

    func groupingInput() throws -> ([GroupingTrack], Set<String>, [FolderRule]) {
        let corrections = try self.corrections()
        let tracks = try db.query(
            """
            SELECT id, folder, path, album, album_artist, artist, is_compilation, track_number,
                disc_number
            FROM tracks WHERE missing_since IS NULL AND scan_error IS NULL ORDER BY path
            """
        ) { row in
            var track = GroupingTrack(
                id: row.int64(0), folder: row.string(1),
                filename: (row.string(2) as NSString).lastPathComponent,
                album: row.optionalString(3), albumArtist: row.optionalString(4),
                artist: row.optionalString(5), isCompilation: row.bool(6),
                trackNumber: row.optionalInt(7), discNumber: row.optionalInt(8))
            for (field, value) in corrections[track.id] ?? [:] {
                switch field {
                case .album: track.album = value
                case .albumArtist: track.albumArtist = value
                case .artist: track.artist = value
                case .trackNumber: track.trackNumber = value.flatMap { Int($0) }
                case .discNumber: track.discNumber = value.flatMap { Int($0) }
                case .title, .genre, .releaseYear, .originalYear: break
                }
            }
            return track
        }
        let roots = try db.query("SELECT path FROM roots") { $0.string(0) }
        return (tracks, Set(roots), try rules())
    }

    /// Whether the albums were made by earlier rules. The version is in a number that SQLite sets
    /// aside for applications, so the structure of the database is the same.
    func isGroupingOutdated() throws -> Bool {
        try db.query("PRAGMA application_id") { $0.int(0) }.first != AlbumGrouper.version
    }

    /// Writes only what changed. An album keeps its ID as long as most of its tracks stay.
    func apply(_ result: GroupingResult) throws {
        struct Existing: Equatable {
            var album: Int64?
            var placement: TrackPlacement
        }
        struct Details: Equatable {
            var title: String?, artist: String?
            var flags: [Bool]
        }
        try db.transaction {
            if try isGroupingOutdated() {
                try db.script("PRAGMA application_id = \(AlbumGrouper.version)")
            }
            let tracks = Dictionary(
                uniqueKeysWithValues: try db.query(
                    "SELECT id, album_id, effective_disc, tagging_fidelity, fidelity_reason FROM tracks"
                ) {
                    (
                        $0.int64(0),
                        Existing(
                            album: $0.optionalInt64(1),
                            placement: TrackPlacement(
                                disc: $0.optionalInt(2),
                                fidelity: TaggingFidelity(rawValue: $0.string(3)) ?? .low,
                                reason: $0.string(4)))
                    )
                })
            let albums = Dictionary(
                uniqueKeysWithValues: try db.query(
                    "SELECT id, title, artist, is_compilation, is_inferred, is_single, has_number_clash FROM albums"
                ) {
                    (
                        $0.int64(0),
                        Details(
                            title: $0.optionalString(1), artist: $0.optionalString(2),
                            flags: [$0.bool(3), $0.bool(4), $0.bool(5), $0.bool(6)])
                    )
                })

            var claimed: Set<Int64> = []
            var successor: [Int64: Int64] = [:]
            for album in result.albums.sorted(by: { $0.trackIDs.count > $1.trackIDs.count }) {
                var votes: [Int64: Int] = [:]
                for id in album.trackIDs {
                    if let old = tracks[id]?.album { votes[old, default: 0] += 1 }
                }
                let kept = votes.filter { !claimed.contains($0.key) }
                    .max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
                let details = Details(
                    title: album.title, artist: album.artist,
                    flags: [
                        album.isCompilation, album.isInferred, album.isSingle,
                        album.hasNumberClash,
                    ])
                let albumID: Int64
                if let kept {
                    albumID = kept
                    if albums[kept] != details {
                        try db.run(
                            """
                            UPDATE albums SET title = ?, artist = ?, is_compilation = ?,
                                is_inferred = ?, is_single = ?, has_number_clash = ? WHERE id = ?
                            """, details.title, details.artist, details.flags[0],
                            details.flags[1], details.flags[2], details.flags[3], kept)
                    }
                } else {
                    try db.run(
                        """
                        INSERT INTO albums (title, artist, is_compilation, is_inferred, is_single,
                            has_number_clash) VALUES (?, ?, ?, ?, ?, ?)
                        """, details.title, details.artist, details.flags[0], details.flags[1],
                        details.flags[2], details.flags[3])
                    albumID = db.lastInsertID
                }
                claimed.insert(albumID)
                // Larger albums come first, so the largest one inherits.
                for old in votes.keys where successor[old] == nil { successor[old] = albumID }
                for id in album.trackIDs {
                    guard let old = tracks[id], let placement = result.placements[id],
                        old != Existing(album: albumID, placement: placement)
                    else { continue }
                    try db.run(
                        """
                        UPDATE tracks SET album_id = ?, effective_disc = ?, tagging_fidelity = ?,
                            fidelity_reason = ? WHERE id = ?
                        """, albumID, placement.disc, placement.fidelity.rawValue,
                        placement.reason, id)
                }
            }
            // Albums whose tracks are only missing are kept, so returning files find them.
            let used = Set(
                try db.query("SELECT DISTINCT album_id FROM tracks WHERE album_id IS NOT NULL") {
                    $0.int64(0)
                })
            for id in Set(albums.keys).union(claimed).subtracting(used) {
                // A merged album keeps what the user has set for its parts.
                if let new = successor[id], new != id {
                    for table in [
                        "favorites", "ratings", "album_languages", "chosen_covers", "found_art", "suggested_less",
                        "suggestions_seen",
                    ] {
                        try db.run("UPDATE OR IGNORE \(table) SET album_id = ? WHERE album_id = ?", new, id)
                    }
                    try mergeNotSimilar(id, into: new)
                    try db.run(
                        """
                        UPDATE albums SET artist_by_user = 1,
                            artist_id = (SELECT artist_id FROM albums WHERE id = ?2)
                        WHERE id = ?1 AND NOT artist_by_user
                            AND (SELECT artist_by_user FROM albums WHERE id = ?2)
                        """, new, id)
                }
                try db.run("DELETE FROM albums WHERE id = ?", id)
            }
            try Self.assignArtists(db)
            if try suggestions() != result.suggestions {
                try db.run("DELETE FROM suggestions")
                for (index, suggestion) in result.suggestions.enumerated() {
                    let json = String(decoding: try JSONEncoder().encode(suggestion), as: UTF8.self)
                    try db.run("INSERT INTO suggestions VALUES (?, ?)", index, json)
                }
            }
        }
    }

    func suggestions() throws -> [GroupingSuggestion] {
        try db.query("SELECT json FROM suggestions ORDER BY position") {
            try JSONDecoder().decode(GroupingSuggestion.self, from: Data($0.string(0).utf8))
        }
    }

    // MARK: - User decisions

    func addRule(_ rule: FolderRule) throws {
        try db.transaction {
            var key: String?
            var includesUntagged = false
            if case .title(let title, let untagged) = rule.scope {
                (key, includesUntagged) = (title, untagged)
            }
            try db.run(
                """
                INSERT INTO folder_rules (kind, covers_all_tracks, title_key, includes_untagged)
                VALUES (?, ?, ?, ?)
                """, rule.kind.rawValue, rule.scope == .allTracks, key, includesUntagged)
            let id = db.lastInsertID
            for folder in rule.folders {
                try db.run("INSERT INTO folder_rule_folders VALUES (?, ?)", id, folder)
            }
        }
    }

    func rules() throws -> [FolderRule] {
        var folders: [Int64: Set<String>] = [:]
        for (id, folder) in try db.query(
            "SELECT rule_id, folder FROM folder_rule_folders", row: { ($0.int64(0), $0.string(1)) })
        {
            folders[id, default: []].insert(folder)
        }
        return try db.query(
            "SELECT id, kind, covers_all_tracks, title_key, includes_untagged FROM folder_rules ORDER BY id"
        ) { row -> FolderRule? in
            guard let kind = FolderRule.Kind(rawValue: row.string(1)) else { return nil }
            return FolderRule(
                id: row.int64(0), kind: kind, folders: folders[row.int64(0)] ?? [],
                scope: row.bool(2)
                    ? .allTracks
                    : .title(row.optionalString(3), includingUntagged: row.bool(4)))
        }.compactMap { $0 }
    }

    /// Forgets every decision about these folders, so that the tags decide again. The other folders
    /// of a shared decision keep it. Rejected suggestions may be asked again.
    func removeRules(of folders: Set<String>) throws {
        try db.transaction {
            for rule in try rules() where !rule.folders.isDisjoint(with: folders) {
                let isRejection = rule.kind == .rejectedMerge || rule.kind == .rejectedCompilation
                if isRejection || rule.folders.isSubset(of: folders) {
                    try db.run("DELETE FROM folder_rules WHERE id = ?", rule.id)
                    continue
                }
                for folder in rule.folders.intersection(folders) {
                    try db.run(
                        "DELETE FROM folder_rule_folders WHERE rule_id = ? AND folder = ?", rule.id,
                        folder)
                }
            }
        }
    }

    /// Stores corrections beside the original values (LIB-005), all or none.
    func correct(_ tracks: [Int64], _ changes: [CorrectableField: Correction]) throws {
        try db.transaction {
            for track in try details(tracks) {
                for (field, change) in changes {
                    let value: String?
                    switch change {
                    case .value(let text):
                        guard field.accepts(text) else {
                            throw DatabaseError(description: "“\(text)” cannot be used here.")
                        }
                        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        value = text.isEmpty ? nil : text
                    case .unknown: value = nil
                    case .original: value = track.tags[field]
                    }
                    // What the tag already says is not a correction.
                    if value == track.tags[field] {
                        try db.run(
                            "DELETE FROM track_corrections WHERE track_id = ? AND field = ?",
                            track.id, field.rawValue)
                    } else {
                        try db.run(
                            """
                            INSERT INTO track_corrections VALUES (?, ?, ?)
                            ON CONFLICT DO UPDATE SET value = excluded.value
                            """, track.id, field.rawValue, value)
                    }
                }
            }
        }
    }

    func details(_ tracks: [Int64]) throws -> [TrackDetails] {
        let corrections = try self.corrections()
        return try tracks.compactMap { id in
            try db.query(
                """
                SELECT path, title, artist, album, album_artist, genre, date, original_date,
                    track_number, disc_number
                FROM tracks WHERE id = ?
                """, id
            ) { row in
                var tags: [CorrectableField: String] = [:]
                tags[.title] = row.optionalString(1)
                tags[.artist] = row.optionalString(2)
                tags[.album] = row.optionalString(3)
                tags[.albumArtist] = row.optionalString(4)
                tags[.genre] = row.optionalString(5)
                tags[.releaseYear] = row.optionalString(6).flatMap(yearPart)
                tags[.originalYear] = row.optionalString(7).flatMap(yearPart)
                tags[.trackNumber] = row.optionalInt(8).map(String.init)
                tags[.discNumber] = row.optionalInt(9).map(String.init)
                return TrackDetails(
                    id: id, path: row.string(0), tags: tags, corrections: corrections[id] ?? [:])
            }.first
        }
    }

    private func corrections() throws -> [Int64: [CorrectableField: String?]] {
        var result: [Int64: [CorrectableField: String?]] = [:]
        for (id, field, value) in try db.query(
            "SELECT track_id, field, value FROM track_corrections",
            row: { ($0.int64(0), CorrectableField(rawValue: $0.string(1)), $0.optionalString(2)) })
        {
            if let field { result[id, default: [:]].updateValue(value, forKey: field) }
        }
        return result
    }

    // MARK: - Reading

    static let visible = "t.missing_since IS NULL AND t.scan_error IS NULL"

    /// Of each album, as the user has corrected them.
    func genres() throws -> [Int64: [String]] {
        var genres: [Int64: [String]] = [:]
        for (id, genre) in try db.query(
            """
            SELECT DISTINCT t.album_id, CASE WHEN c.track_id IS NULL THEN t.genre ELSE c.value END
            FROM tracks t LEFT JOIN track_corrections c
                ON c.track_id = t.id AND c.field = 'genre'
            WHERE \(Self.visible) AND t.album_id IS NOT NULL
            """, row: { ($0.int64(0), $0.optionalString(1)) })
        {
            if let genre { genres[id, default: []].append(genre) }
        }
        return genres
    }

    func albums(_ filter: LibraryFilter = LibraryFilter()) throws -> [LibraryAlbum] {
        let genres = try genres()
        var trackLanguages: [Int64: Set<String>] = [:]
        for (id, codes) in try db.query(
            """
            SELECT DISTINCT t.album_id, l.codes FROM track_languages l JOIN tracks t ON t.id = l.track_id
            WHERE \(Self.visible) AND t.album_id IS NOT NULL
            """, row: { ($0.int64(0), $0.string(1)) })
        { trackLanguages[id, default: []].formUnion(AlbumLanguages(codes).codes) }
        let played = Dictionary(
            uniqueKeysWithValues: try db.query(
                """
                SELECT t.album_id, max(p.finished_at) FROM plays p JOIN tracks t ON t.id = p.track_id
                WHERE t.album_id IS NOT NULL GROUP BY t.album_id
                """
            ) { ($0.int64(0), Date(timeIntervalSince1970: $0.double(1))) })
        return try db.query(
            """
            SELECT a.id, a.title, a.artist, a.is_compilation, a.is_inferred, a.is_single,
                a.has_number_clash, count(*),
                min(CASE WHEN r.track_id IS NULL THEN t.date ELSE r.value END),
                EXISTS (SELECT 1 FROM favorites f WHERE f.album_id = a.id), min(t.added_at),
                min(CASE WHEN o.track_id IS NULL THEN t.original_date ELSE o.value END),
                a.artist_id, (SELECT stars FROM ratings WHERE album_id = a.id),
                (SELECT codes FROM album_languages WHERE album_id = a.id),
                (SELECT is_own FROM album_languages WHERE album_id = a.id)
            FROM albums a JOIN tracks t ON t.album_id = a.id
                LEFT JOIN track_corrections r ON r.track_id = t.id AND r.field = 'releaseYear'
                LEFT JOIN track_corrections o ON o.track_id = t.id AND o.field = 'originalYear'
            WHERE \(Self.visible) AND (NOT ?1 OR t.is_lossless) AND (NOT ?2 OR NOT a.is_single)
            GROUP BY a.id
            ORDER BY a.artist COLLATE NOCASE, a.title COLLATE NOCASE, a.id
            """, filter.hidesLossy, filter.hidesSingles
        ) {
            LibraryAlbum(
                id: $0.int64(0), title: $0.optionalString(1), artist: $0.optionalString(2),
                isCompilation: $0.bool(3), isInferred: $0.bool(4), isSingle: $0.bool(5),
                hasNumberClash: $0.bool(6), trackCount: $0.int(7),
                genres: (genres[$0.int64(0)] ?? []).sorted(), date: $0.optionalString(8),
                isFavorite: $0.bool(9), lastPlayed: played[$0.int64(0)],
                addedAt: Date(timeIntervalSince1970: $0.double(10)),
                originalDate: $0.optionalString(11), artistID: $0.optionalInt64(12),
                rating: $0.optionalInt64(13).map(Int.init),
                languages: AlbumLanguages($0.optionalString(14) ?? "", isOwn: $0.optionalInt64(15) == 1),
                trackLanguages: trackLanguages[$0.int64(0)] ?? [])
        }
    }

    /// Folders that directly hold tracks, by path.
    func folders() throws -> [LibraryFolder] {
        var folders: [LibraryFolder] = []
        for (path, title, count) in try db.query(
            """
            SELECT t.folder, a.title, count(*) FROM tracks t LEFT JOIN albums a ON a.id = t.album_id
            WHERE \(Self.visible) GROUP BY t.folder, t.album_id ORDER BY t.folder, a.title
            """, row: { ($0.string(0), $0.optionalString(1), $0.int(2)) })
        {
            if folders.last?.path != path {
                folders.append(LibraryFolder(path: path, trackCount: 0))
            }
            folders[folders.count - 1].trackCount += count
            if let title { folders[folders.count - 1].albums.append(title) }
        }
        // The newest decision about a folder counts, as in `AlbumGrouper`.
        var decisions: [String: FolderRule] = [:]
        for rule in try rules() {
            guard [.sameAlbum, .separate, .compilation].contains(rule.kind) else { continue }
            for folder in rule.folders { decisions[folder] = rule }
        }
        for index in folders.indices {
            guard let rule = decisions[folders[index].path] else { continue }
            folders[index].mark = FolderMark(
                kind: rule.kind, folders: rule.folders.filter { decisions[$0]?.id == rule.id })
        }
        return folders
    }

    /// The tracks that are still in the library, with their albums.
    func albums(ofTracks ids: [Int64]) throws -> [Int64: Int64?] {
        let list = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        let found = try db.query(
            """
            SELECT t.id, t.album_id FROM tracks t
            WHERE \(Self.visible) AND t.id IN (SELECT value FROM json_each(?))
            """, list) { ($0.int64(0), $0.optionalInt64(1)) }
        return Dictionary(uniqueKeysWithValues: found)
    }

    func tracks(
        album: Int64? = nil, folders: Set<String>? = nil, _ filter: LibraryFilter = LibraryFilter()
    ) throws -> [LibraryTrack] {
        let corrections = try self.corrections()
        let folders = try folders.map {
            String(decoding: try JSONEncoder().encode($0.sorted()), as: UTF8.self)
        }
        return try db.query(
            """
            SELECT t.id, t.path, t.title, t.artist, t.album, t.album_artist, t.genre,
                t.track_number, t.effective_disc, t.format, t.is_lossless, t.bit_rate, t.duration,
                t.album_id, t.tagging_fidelity, t.fidelity_reason, t.measurement_state, l.codes
            FROM tracks t LEFT JOIN albums a ON a.id = t.album_id
                LEFT JOIN track_languages l ON l.track_id = t.id
                LEFT JOIN track_corrections n ON n.track_id = t.id AND n.field = 'trackNumber'
            WHERE \(Self.visible) AND (?1 IS NULL OR t.album_id = ?1)
                AND (NOT ?2 OR t.is_lossless) AND (NOT ?3 OR NOT a.is_single)
                AND (?4 IS NULL OR t.folder IN (SELECT value FROM json_each(?4)))
            ORDER BY t.album_id, t.effective_disc,
                CASE WHEN n.track_id IS NULL THEN t.track_number ELSE CAST(n.value AS INTEGER) END,
                t.path
            """, album, filter.hidesLossy, filter.hidesSingles, folders
        ) { row in
            var track = LibraryTrack(
                id: row.int64(0), path: row.string(1), title: row.optionalString(2),
                artist: row.optionalString(3), album: row.optionalString(4),
                albumArtist: row.optionalString(5), genre: row.optionalString(6),
                trackNumber: row.optionalInt(7), disc: row.optionalInt(8),
                format: row.optionalString(9), isLossless: row.bool(10),
                bitRate: row.optionalInt(11), duration: row.optionalDouble(12),
                albumID: row.optionalInt64(13),
                taggingFidelity: TaggingFidelity(rawValue: row.string(14)) ?? .low,
                fidelityReason: row.string(15), isMeasured: row.string(16) == "measured",
                languages: AlbumLanguages(row.optionalString(17) ?? ""))
            for (field, value) in corrections[track.id] ?? [:] {
                switch field {
                case .title: track.title = value
                case .artist: track.artist = value
                case .album: track.album = value
                case .albumArtist: track.albumArtist = value
                case .genre: track.genre = value
                case .trackNumber: track.trackNumber = value.flatMap { Int($0) }
                case .discNumber: break  // Already in effective_disc.
                case .releaseYear, .originalYear: break  // Shown for the album.
                }
            }
            return track
        }
    }

    // MARK: - Listening

    func addPlay(_ track: Int64, at date: Date) throws {
        try db.run(
            "INSERT INTO plays (track_id, finished_at) SELECT id, ? FROM tracks WHERE id = ?",
            date.timeIntervalSince1970, track)
    }

    /// Adds it, or saves how far it has come.
    func saveListen(_ listen: AlbumListen) throws {
        try db.run(
            """
            INSERT INTO listens SELECT ?1, id, ?3, ?4, ?5, ?6, ?7, ?8, ?9 FROM tracks WHERE id = ?2
            ON CONFLICT (id) DO UPDATE SET last_index = excluded.last_index,
                finished_tracks = excluded.finished_tracks, ending = excluded.ending
            """, listen.id.uuidString, listen.track, listen.startedAt.timeIntervalSince1970, listen.start,
            listen.firstIndex, listen.trackCount, listen.lastIndex, listen.finishedTracks, listen.ending)
    }

    /// The oldest first.
    func listens() throws -> [AlbumListen] {
        try db.query(
            """
            SELECT l.id, l.track_id, l.started_at, l.start, l.first_index, l.track_count, l.last_index,
                l.finished_tracks, l.ending, t.album_id
            FROM listens l JOIN tracks t ON t.id = l.track_id ORDER BY l.started_at
            """
        ) {
            AlbumListen(
                id: UUID(uuidString: $0.string(0)) ?? UUID(), track: $0.int64(1),
                startedAt: Date(timeIntervalSince1970: $0.double(2)), start: $0.string(3),
                firstIndex: $0.int(4), trackCount: $0.int(5), lastIndex: $0.int(6), finishedTracks: $0.int(7),
                ending: $0.optionalString(8), album: $0.optionalInt64(9))
        }
    }

    func setFavorite(_ album: Int64, _ isFavorite: Bool) throws {
        if isFavorite {
            try db.run(
                "INSERT OR IGNORE INTO favorites SELECT id, ? FROM albums WHERE id = ?",
                Date().timeIntervalSince1970, album)
        } else {
            try db.run("DELETE FROM favorites WHERE album_id = ?", album)
        }
    }

    /// The current rating again removes it (UI-044).
    func toggleRating(_ album: Int64, _ stars: Int) throws {
        try db.transaction {
            let current = try db.query("SELECT stars FROM ratings WHERE album_id = ?", album) { $0.int(0) }.first
            if current == stars {
                try db.run("DELETE FROM ratings WHERE album_id = ?", album)
            } else {
                try db.run("INSERT OR REPLACE INTO ratings SELECT id, ? FROM albums WHERE id = ?", stars, album)
            }
        }
    }

    /// META-026
    func setLanguage(_ change: LanguageChange, of albums: Set<Int64>, isOwn: Bool) throws {
        try db.transaction {
            for album in albums {
                let old = try db.query("SELECT codes, is_own FROM album_languages WHERE album_id = ?", album) {
                    ($0.string(0), $0.bool(1))
                }.first
                if !isOwn, old?.1 == true { continue }
                var languages = AlbumLanguages(old?.0 ?? "")
                // The first choice for the album itself replaces what came from its artist or folder.
                if isOwn, old?.1 == false, case .add = change { languages = AlbumLanguages() }
                languages = languages.applying(change)
                if languages.codes.isEmpty {
                    try db.run("DELETE FROM album_languages WHERE album_id = ?", album)
                } else {
                    try db.run(
                        "INSERT OR REPLACE INTO album_languages SELECT id, ?, ? FROM albums WHERE id = ?",
                        languages.text, isOwn, album)
                }
            }
        }
    }

    /// META-027. Without languages of its own, a track follows its album.
    func setLanguage(_ change: LanguageChange, ofTracks tracks: Set<Int64>) throws {
        try db.transaction {
            for track in tracks {
                let old = try db.query("SELECT codes FROM track_languages WHERE track_id = ?", track) { $0.string(0) }
                let languages = AlbumLanguages(old.first ?? "").applying(change)
                if languages.codes.isEmpty {
                    try db.run("DELETE FROM track_languages WHERE track_id = ?", track)
                } else {
                    try db.run(
                        "INSERT OR REPLACE INTO track_languages SELECT id, ? FROM tracks WHERE id = ?",
                        languages.text, track)
                }
            }
        }
    }

    // MARK: - Search

    /// When a track of each album last played to its end, before a moment (SRCH-021).
    func lastHeard(before date: Date) throws -> [Int64: Date] {
        Dictionary(
            uniqueKeysWithValues: try db.query(
                """
                SELECT t.album_id, max(p.finished_at) FROM plays p JOIN tracks t ON t.id = p.track_id
                WHERE t.album_id IS NOT NULL AND p.finished_at < ? GROUP BY t.album_id
                """, date.timeIntervalSince1970
            ) { ($0.int64(0), Date(timeIntervalSince1970: $0.double(1))) })
    }

    func addSearchChoice(_ query: String, _ item: String) throws {
        try db.run(
            """
            INSERT INTO search_choices VALUES (?, ?, 1)
            ON CONFLICT DO UPDATE SET count = count + 1
            """, query, item)
    }

    func searchChoices() throws -> [SearchChoice] {
        try db.query("SELECT query, item, count FROM search_choices") {
            SearchChoice(query: $0.string(0), item: $0.string(1), count: $0.int(2))
        }
    }

    // MARK: - Covers

    func chosenCover(_ album: Int64) throws -> String? {
        try db.query("SELECT file FROM chosen_covers WHERE album_id = ?", album) { $0.string(0) }
            .first
    }

    /// Returns the replaced file, if any.
    func setChosenCover(_ album: Int64, _ file: String?) throws -> String? {
        let old = try chosenCover(album)
        if let file {
            try db.run("INSERT OR REPLACE INTO chosen_covers VALUES (?, ?)", album, file)
        } else {
            try db.run("DELETE FROM chosen_covers WHERE album_id = ?", album)
        }
        return old
    }

    /// Nil if nothing was found. The inner value is nil if the user removed what was found.
    func foundArt(_ album: Int64) throws -> String?? {
        try db.query("SELECT file FROM found_art WHERE album_id = ?", album) { $0.optionalString(0) }
            .first
    }

    /// Returns the replaced file, if any.
    func setFoundArt(_ album: Int64, _ file: String?) throws -> String? {
        let old = try foundArt(album) ?? nil
        try db.run("INSERT OR REPLACE INTO found_art VALUES (?, ?)", album, file)
        return old
    }

    func keptArt() throws -> Set<Int64> {
        Set(try db.query(
            "SELECT album_id FROM chosen_covers UNION SELECT album_id FROM found_art WHERE file IS NOT NULL"
        ) { $0.int64(0) })
    }

    func hasOtherAlbums(than album: Int64, in folder: String, orBelow: Bool) throws -> Bool {
        try db.query(
            """
            SELECT 1 FROM tracks t WHERE \(Self.visible) AND t.album_id IS NOT ?1
                AND (t.folder = ?2 OR (?3 AND substr(t.folder, 1, length(?2) + 1) = ?2 || '/')) LIMIT 1
            """, album, folder, orBelow) { $0.int(0) }.first != nil
    }

    /// Where a cover may be found, with a stamp that changes when the files do.
    func coverFiles(_ album: Int64) throws -> [(path: String, modified: Double)] {
        try db.query(
            """
            SELECT t.path, t.modified FROM tracks t WHERE t.album_id = ? AND \(Self.visible)
            ORDER BY t.effective_disc, t.track_number, t.path
            """, album) { ($0.string(0), $0.double(1)) }
    }

    func moves() throws -> [FileMove] {
        try db.query("SELECT old_path, new_path FROM moves ORDER BY id") {
            FileMove(from: $0.string(0), to: $0.string(1))
        }
    }

    func snapshot() throws -> LibrarySnapshot {
        var snapshot = LibrarySnapshot()
        snapshot.roots = try roots()
        func count(_ sql: String) throws -> Int { try db.query(sql) { $0.int(0) }.first ?? 0 }
        snapshot.trackCount = try count("SELECT count(*) FROM tracks t WHERE \(Self.visible)")
        for (isSingle, number) in try db.query(
            """
            SELECT is_single, count(*) FROM albums a WHERE EXISTS
                (SELECT 1 FROM tracks t WHERE t.album_id = a.id AND \(Self.visible))
            GROUP BY is_single
            """, row: { ($0.bool(0), $0.int(1)) })
        {
            if isSingle { snapshot.singleCount = number } else { snapshot.albumCount = number }
        }
        let failed = "FROM tracks WHERE scan_error IS NOT NULL AND missing_since IS NULL"
        snapshot.issueCount = try count("SELECT count(*) \(failed)")
        snapshot.issues = try db.query(
            "SELECT path, scan_error \(failed) ORDER BY path LIMIT 200"
        ) { ScanIssue(path: $0.string(0), reason: $0.string(1)) }
        snapshot.suggestions = try suggestions()
        snapshot.loudness = try loudnessStatus()
        return snapshot
    }
}
