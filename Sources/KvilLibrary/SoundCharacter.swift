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
        // Few hits feel calm, whatever the tempo is. The tempo may be half or double of what a listener
        // would say, so another is used if it fits the hits clearly better. It only counts as far as the beat is clear.
        let busy = Self.part(Double(sound[.busy]), 2, 6.5)
        func tempo(_ times: Double) -> Double { Self.part(log2(Double(sound[.tempo]) * times), log2(60), log2(150)) }
        var best = tempo(1)
        for other in [tempo(0.5), tempo(2)] where abs(other - busy) + 0.27 < abs(best - busy) { best = other }
        let clear = Self.part(Double(sound[.beat]), Double(TrackMeasurements.clearBeat), 0.4)
        pace = busy + 0.5 * clear * (best - busy)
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
            SELECT s.features, m.loudness_range, c.tempo FROM sounds s
            LEFT JOIN measurements m ON m.track_id = s.track_id
            LEFT JOIN chosen_tempos c ON c.track_id = s.track_id WHERE s.track_id = ?
            """, track
        ) { row in
            row.optionalData(0).flatMap { Sound($0)?.with(tempo: row.optionalDouble(2)) }
                .map { SoundCharacter($0, range: row.optionalDouble(1)) }
        }.first ?? nil
    }
}
