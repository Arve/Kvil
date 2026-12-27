import Foundation

/// An artist, whatever the spellings in the tags (META-019).
public struct LibraryArtist: Identifiable, Hashable, Sendable {
    public var id: Int64
    /// The spelling that most of the artist's albums use.
    public var name: String
    public var isFavorite: Bool
    /// The user never wants to see this artist among recommendations (REC-014).
    public var isNeverRecommended = false
}

/// Equal only for names that look the same: spaces around the name and the way Unicode builds up a
/// letter do not count. Other spellings are other artists until the user joins them (META-020).
func artistKey(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
}

extension LibraryStore {
    /// Gives every album its artist (D-063). Writes only what changed, so it can run often.
    ///
    /// The spelling decides, except where the user has. A spelling or an album assigned by the user
    /// has `by_user` set and is never changed here (META-021).
    static func assignArtists(_ db: Database) throws {
        struct Album {
            var id: Int64
            var name: String?
            var artist: Int64?
            var isUsers: Bool
            var key: String?
        }
        let albums = try db.query(
            "SELECT id, artist, artist_id, artist_by_user, is_compilation FROM albums ORDER BY id"
        ) { row in
            let name = row.bool(4) ? nil : row.optionalString(1)
            let key = name.map(artistKey) ?? ""
            return Album(
                id: row.int64(0), name: name, artist: row.optionalInt64(2), isUsers: row.bool(3),
                key: key.isEmpty ? nil : key)
        }
        var spellings = Dictionary(
            uniqueKeysWithValues: try db.query("SELECT spelling, artist_id FROM artist_spellings") {
                ($0.string(0), $0.int64(1))
            })
        let favorites = Set(try db.query("SELECT artist_id FROM favorite_artists") { $0.int64(0) })
        let before = Dictionary(grouping: albums.filter { $0.artist != nil }) { $0.artist! }

        let unknown = Dictionary(
            grouping: albums.filter { album in
                !album.isUsers && album.key.map { spellings[$0] == nil } ?? false
            }) { $0.key! }
        for key in unknown.keys.sorted(by: { unknown[$0]![0].id < unknown[$1]![0].id }) {
            // An artist whose albums all changed to this spelling is the same one with a new name.
            let renamed = Set(unknown[key]!.compactMap(\.artist)).filter { id in
                before[id]!.allSatisfy { !$0.isUsers && $0.key == key }
            }
            let artist: Int64
            if let same = renamed.min(by: {
                (favorites.contains($0) ? 0 : 1, $0) < (favorites.contains($1) ? 0 : 1, $1)
            }) {
                artist = same
                // The old name may belong to somebody else who is added later.
                try db.run("DELETE FROM artist_spellings WHERE artist_id = ? AND NOT by_user", same)
            } else {
                try db.run("INSERT INTO artists (name) VALUES (?)", unknown[key]![0].name)
                artist = db.lastInsertID
            }
            try db.run("INSERT INTO artist_spellings (spelling, artist_id) VALUES (?, ?)", key, artist)
            spellings[key] = artist
        }

        var names: [Int64: [String: Int]] = [:]
        var moved: [Int64: [Int64: Int]] = [:]
        for album in albums {
            let artist = album.isUsers ? album.artist : album.key.flatMap { spellings[$0] }
            if artist != album.artist {
                try db.run("UPDATE albums SET artist_id = ? WHERE id = ?", artist, album.id)
                if let old = album.artist, let artist { moved[old, default: [:]][artist, default: 0] += 1 }
            }
            if let artist, let name = album.name { names[artist, default: [:]][name, default: 0] += 1 }
        }

        // An artist whose albums all went to another one has become that artist.
        for (old, targets) in moved.sorted(by: { $0.key < $1.key }) where names[old] == nil {
            let new = targets.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key
            try db.run(
                "UPDATE OR IGNORE favorite_artists SET artist_id = ? WHERE artist_id = ?", new, old)
            try db.run(
                "UPDATE OR IGNORE unrecommended_artists SET artist_id = ? WHERE artist_id = ?", new, old)
            try db.run(
                "UPDATE artist_spellings SET artist_id = ? WHERE artist_id = ? AND by_user", new, old)
            try db.run("DELETE FROM artists WHERE id = ?", old)
        }
        // Favorites and the user's decisions wait for music that is gone, perhaps for a while.
        try db.run(
            """
            DELETE FROM artists WHERE id NOT IN (SELECT artist_id FROM albums WHERE artist_id IS NOT NULL)
                AND id NOT IN (SELECT artist_id FROM favorite_artists)
                AND id NOT IN (SELECT artist_id FROM unrecommended_artists)
                AND id NOT IN (SELECT artist_id FROM artist_spellings WHERE by_user)
            """)

        for (id, name) in try db.query("SELECT id, name FROM artists", row: { ($0.int64(0), $0.string(1)) }) {
            guard let used = names[id] else { continue }
            let most = used.values.max()!
            guard used[name] != most else { continue }
            try db.run(
                "UPDATE artists SET name = ? WHERE id = ?",
                used.filter { $0.value == most }.keys.min(), id)
        }
    }

    func artists() throws -> [LibraryArtist] {
        try db.query(
            """
            SELECT id, name, EXISTS (SELECT 1 FROM favorite_artists f WHERE f.artist_id = a.id),
                EXISTS (SELECT 1 FROM unrecommended_artists u WHERE u.artist_id = a.id)
            FROM artists a ORDER BY id
            """
        ) {
            LibraryArtist(
                id: $0.int64(0), name: $0.string(1), isFavorite: $0.bool(2), isNeverRecommended: $0.bool(3))
        }
    }

    func setNeverRecommended(artist: Int64, _ isNeverRecommended: Bool) throws {
        try db.run(
            isNeverRecommended
                ? "INSERT OR IGNORE INTO unrecommended_artists SELECT id FROM artists WHERE id = ?"
                : "DELETE FROM unrecommended_artists WHERE artist_id = ?", artist)
    }

    func setFavorite(artist: Int64, _ isFavorite: Bool) throws {
        if isFavorite {
            try db.run(
                "INSERT OR IGNORE INTO favorite_artists SELECT id, ? FROM artists WHERE id = ?",
                Date().timeIntervalSince1970, artist)
        } else {
            try db.run("DELETE FROM favorite_artists WHERE artist_id = ?", artist)
        }
    }
}
