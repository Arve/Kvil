import Foundation

/// What the full pass knows about a track, in the numbers that a search uses.
struct TrackMeasurements: Equatable, Sendable {
    /// 0 without a clear beat. Nil if the sound is not analysed.
    var bpm: Double?
    var dynamics: Double?
    var range: Double?
    /// Without its minus (SRCH-016).
    var il: Double?
    /// In dBTP, on either side of 0.
    var peak: Double?
    /// From 0 to 100: the share of the library with a lower value.
    var bass: Double?
    var brightness: Double?
    var hardness: Double?
    var busyness: Double?
}

/// Loudness and sound of a track, as stored.
struct StoredMeasurement: Sendable {
    var track: Int64
    var loudness: Double?
    var range: Double?
    var truePeak: Double?
    var loudestFifth: Double?
    var sound: Sound?
}

extension TrackMeasurements {
    /// Below this, half of the classical music in the test library had a tempo, which it seldom has,
    /// and above it nine of ten pop and rock tracks keep theirs.
    static let clearBeat: Float = 0.15
    /// Brings the score to the same level as the usual DR values (`Specs/SEARCH.md`).
    static let dynamicsOffset = -0.44

    @concurrent
    static func all(_ stored: [StoredMeasurement]) async -> [Int64: TrackMeasurements] {
        let sounds = stored.compactMap { item in item.sound.map { (item.track, $0) } }
        func ranks(_ values: [Double]) -> [Double] {
            let order = values.indices.sorted { values[$0] < values[$1] }
            var result = [Double](repeating: 0, count: values.count)
            var first = 0
            while first < order.count {
                var last = first
                while last + 1 < order.count, values[order[last + 1]] == values[order[first]] { last += 1 }
                // Equal values share a place.
                let place = Double(first + last) / 2 / Double(max(1, order.count - 1)) * 100
                for index in first...last { result[order[index]] = place }
                first = last + 1
            }
            return result
        }
        func ranks(_ feature: Sound.Feature) -> [Double] { ranks(sounds.map { Double($0.1[feature]) }) }
        let (bass, bright, busy) = (ranks(.bass), ranks(.bright), ranks(.busy))
        // The same three as in the comparison of albums, counted equally.
        let (attack, punch, flux) = (ranks(.attack), ranks(.punch), ranks(.flux))
        let hard = ranks(sounds.indices.map { attack[$0] + punch[$0] + flux[$0] })

        var result: [Int64: TrackMeasurements] = [:]
        for item in stored {
            var values = TrackMeasurements()
            values.il = item.loudness.map { -$0 }
            values.range = item.range
            values.peak = item.truePeak
            if let peak = item.truePeak, let loudest = item.loudestFifth {
                values.dynamics = max(0, peak - loudest + dynamicsOffset)
            }
            result[item.track] = values
        }
        for (index, (track, sound)) in sounds.enumerated() {
            result[track]?.bpm = sound[.beat] >= clearBeat ? Double(sound[.tempo]) : 0
            result[track]?.bass = bass[index]
            result[track]?.brightness = bright[index]
            result[track]?.busyness = busy[index]
            result[track]?.hardness = hard[index]
        }
        return result
    }
}

extension LoudnessBlocks {
    private static let energies = (0..<1_000).map(energy)

    /// The mean loudness of the loudest fifth of a track (SRCH-017), from what `data` stores: pairs of
    /// step and count, the quietest first. Read as it is, because a search needs it for every track.
    static func loudestFifth(in data: Data) -> Double? {
        data.withUnsafeBytes { bytes in
            func number(_ index: Int) -> Int {
                Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)))
            }
            let pairs = bytes.count / 8
            var total = 0
            for pair in 0..<pairs { total += number(pair * 2 + 1) }
            guard total > 0 else { return nil }
            let wanted = Double(total) / 5
            var (left, energy, pair) = (wanted, 0.0, pairs - 1)
            while left > 0, pair >= 0 {
                let part = min(left, Double(number(pair * 2 + 1)))
                energy += part * energies[min(number(pair * 2), energies.count - 1)]
                left -= part
                pair -= 1
            }
            return 10 * log10(energy / wanted)
        }
    }
}

extension LibraryStore {
    /// Changes when something has been measured, also again, and when the user chooses a tempo.
    func measurementState() throws -> [Double] {
        try db.query(
            """
            SELECT (SELECT count(*) FROM measurements), (SELECT coalesce(max(measured_at), 0) FROM measurements),
                (SELECT count(*) FROM sounds), (SELECT total(sound_version) FROM tracks),
                (SELECT total(tempo * (track_id % 1009 + 1)) FROM chosen_tempos), (SELECT count(*) FROM chosen_tempos)
            """
        ) { row in (0..<6).map { row.double($0) } }.first ?? []
    }

    func storedMeasurements() throws -> [StoredMeasurement] {
        try db.query(
            """
            SELECT m.track_id, m.loudness, m.loudness_range, m.true_peak, m.blocks, s.features, c.tempo
            FROM measurements m LEFT JOIN sounds s ON s.track_id = m.track_id
                LEFT JOIN chosen_tempos c ON c.track_id = m.track_id
            """
        ) { row in
            StoredMeasurement(
                track: row.int64(0), loudness: row.optionalDouble(1), range: row.optionalDouble(2),
                truePeak: row.optionalDouble(3), loudestFifth: row.optionalData(4).flatMap(LoudnessBlocks.loudestFifth),
                sound: row.optionalData(5).flatMap { Sound($0) }?.with(tempo: row.optionalDouble(6)))
        }
    }
}
