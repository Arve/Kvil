import Foundation

/// The tempo of a track, and what else it could be (META-032). In beats per minute.
public struct TrackTempo: Equatable, Sendable {
    /// Nil if the track has not been analysed, or has too few hits.
    public var measured: Double?
    /// Without the measured one, the slowest first.
    public var likely: [Double]
    public var chosen: Double?

    public static let allowed = 20.0...400.0

    public init(measured: Double? = nil, likely: [Double] = [], chosen: Double? = nil) {
        (self.measured, self.likely, self.chosen) = (measured, likely, chosen)
    }

    static func data(_ tempos: [Float]) -> Data {
        tempos.reduce(into: Data()) { data, tempo in
            withUnsafeBytes(of: tempo.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
    }
    static func tempos(_ data: Data) -> [Float] {
        data.withUnsafeBytes { bytes in
            (0..<bytes.count / 4).map {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)))
            }
        }
    }
}

extension LibraryStore {
    func tempo(_ track: Int64) throws -> TrackTempo {
        let sound = try sound(track)
        return TrackTempo(
            measured: sound.map { Double($0[.tempo]) }.flatMap { TrackTempo.allowed.contains($0) ? $0 : nil },
            likely: (sound?.likelyTempos ?? []).map(Double.init).filter(TrackTempo.allowed.contains),
            chosen: try db.query("SELECT tempo FROM chosen_tempos WHERE track_id = ?", track) { $0.double(0) }.first)
    }

    /// Nil goes back to the measured tempo.
    func setTempo(_ track: Int64, _ tempo: Double?) throws {
        guard let tempo else {
            return try db.run("DELETE FROM chosen_tempos WHERE track_id = ?", track)
        }
        guard TrackTempo.allowed.contains(tempo) else {
            throw DatabaseError(description: "“\(tempo)” cannot be used here.")
        }
        try db.run(
            "INSERT OR REPLACE INTO chosen_tempos SELECT id, ? FROM tracks WHERE id = ?", tempo, track)
    }
}
