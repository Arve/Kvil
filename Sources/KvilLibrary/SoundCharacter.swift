import Foundation

/// How a track sounds, in numbers from 0 to 1 on a fixed scale. For pictures, not for comparing music:
/// the scale only makes ordinary tracks land in the middle.
public struct SoundCharacter: Equatable, Sendable {
    /// Tempo and hits per second together.
    public var pace = 0.4
    public var bass = 0.5
    public var hardness = 0.5
    public var brightness = 0.5
    public var dynamics = 0.5
    /// How much the harmony moves.
    public var movement = 0.5

    public init() {}

    init(_ sound: Sound, range: Double?) {
        let busy = Self.part(Double(sound[.busy]), 2, 6.5)
        if sound[.beat] >= TrackMeasurements.clearBeat {
            let tempo = Self.part(log2(Double(sound[.tempo])), log2(60), log2(150))
            // Either is enough to feel fast. The tempo may be half of what a listener would say.
            pace = 0.7 * max(tempo, busy) + 0.3 * min(tempo, busy)
        } else {
            pace = busy
        }
        bass = Self.part(Double(sound[.bass]).squareRoot(), 0.1, 0.7)
        hardness =
            (Self.part(Double(sound[.attack]), 0.2, 0.9) + Self.part(Double(sound[.punch]), 0.08, 0.5)
                + Self.part(Double(sound[.flux]), 0.04, 0.09)) / 3
        brightness = Self.part(Double(sound[.bright]), 7.9, 10.2)
        movement = Self.part(log2(Double(sound[.chordMoves])), log2(0.012), log2(0.12))
        if let range { dynamics = Self.part(log2(range), log2(2), log2(16)) }
    }

    /// Values that make no sense are ordinary.
    private static func part(_ value: Double, _ low: Double, _ high: Double) -> Double {
        value.isNaN ? 0.5 : min(1, max(0, (value - low) / (high - low)))
    }
}

extension Library {
    /// Tracks whose sound is not analysed are left out.
    public func characters(_ tracks: [Int64]) async -> [Int64: SoundCharacter] {
        var result: [Int64: SoundCharacter] = [:]
        for track in tracks { result[track] = (try? await store.character(track)) ?? nil }
        return result
    }
}

extension LibraryStore {
    func character(_ track: Int64) throws -> SoundCharacter? {
        try db.query(
            """
            SELECT s.features, m.loudness_range FROM sounds s
            LEFT JOIN measurements m ON m.track_id = s.track_id WHERE s.track_id = ?
            """, track
        ) { row in row.optionalData(0).flatMap { Sound($0) }.map { SoundCharacter($0, range: row.optionalDouble(1)) } }
            .first ?? nil
    }
}
