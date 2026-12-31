import Foundation

/// What shapes the valley of a track, apart from how loud it is at each moment. All from 0 to 1.
public struct FlightMood: Equatable, Sendable {
    public var pace, bass, hardness, brightness, dynamics, movement: Double

    /// Without values, a track is ordinary.
    public init(
        pace: Double = 0.4, bass: Double = 0.5, hardness: Double = 0.5, brightness: Double = 0.5,
        dynamics: Double = 0.5, movement: Double = 0.5
    ) {
        func sensible(_ value: Double) -> Double { value.isNaN ? 0.5 : min(1, max(0, value)) }
        (self.pace, self.bass, self.hardness) = (sensible(pace), sensible(bass), sensible(hardness))
        (self.brightness, self.dynamics, self.movement) = (sensible(brightness), sensible(dynamics), sensible(movement))
    }

    /// Rows for each second of music. A row is `FlightLand.length` long, and the ship about four wide.
    /// A picture must not move half a row, or the ground would seem to roll backwards.
    /// Calm music is serene: a fourteenth of the speed of the fastest.
    var rate: Double { Self.fastest * pow(14, -pow(1 - pace, 1.5)) }
    static let fastest = 28.0
}

/// A valley made from the groove data of an album. The left wall follows the left channel, and the
/// right wall the right one. Like the record, it is an illustration and not a measurement.
public struct FlightLand: Sendable {
    /// From one row to the next, in the measure of the ship.
    static let length: Float = 5
    /// What is not measured gets a calm valley.
    static let calm = SIMD2<Float>(0.14, 0.14)
    /// Several hours at any speed. What comes after it is calm.
    static let limit = 500_000
    /// Seconds from the speed and shape of one track to those of the next.
    private static let blend = 3.0

    struct Row: Equatable, Sendable {
        /// How high the walls are, from 0 to about 1.
        var walls = FlightLand.calm
        /// Which way the valley goes: sideways for each step forward.
        var heading: Float = 0
        /// Bass, hardness and brightness.
        var shape = SIMD3<Float>(repeating: 0.5)
    }
    private struct Track {
        var start, end: Double
        var seconds, blend: Double
        /// Rows for each second, before and after the blend.
        var from, to: Double

        func rate(_ time: Double) -> Double { time >= blend ? to : from + (to - from) * time / blend }
        func distance(_ time: Double) -> Double {
            let slow = min(time, blend)
            let first = blend > 0 ? from * slow + (to - from) * slow * slow / (2 * blend) : 0
            return first + max(0, time - blend) * to
        }
        /// The time at a distance from the start.
        func time(_ distance: Double) -> Double {
            let first = self.distance(blend)
            if distance >= first { return blend + (distance - first) / to }
            let change = (to - from) / (2 * blend)
            return 2 * distance / (from + (from * from + 4 * change * distance).squareRoot())
        }
    }
    let rows: [Row]
    private let tracks: [Track]

    /// Takes a moment for a long album. Not for the main thread.
    public init(_ tracks: [VinylTrack], moods: [FlightMood] = [], level: VinylLevel = .unchanged) {
        var rows: [Row] = []
        var places: [Track] = []
        var before = moods.first ?? FlightMood()
        for (number, track) in tracks.enumerated() {
            let mood = moods.indices.contains(number) ? moods[number] : FlightMood()
            let start = places.last?.end ?? 0
            let seconds = VinylLayout.sensible(track.duration)
            var place = Track(
                start: start, end: start, seconds: seconds, blend: min(Self.blend, seconds / 2), from: before.rate, to: mood.rate)
            place.end = start + place.distance(seconds)
            let levels = Levels(track.levels, level.landscapeFactor)
            while rows.count < Self.limit, Double(rows.count) < place.end {
                let time = place.time(max(0, Double(rows.count) - start))
                let part = place.blend > 0 ? min(1, time / place.blend) : 1
                func between(_ value: KeyPath<FlightMood, Double>) -> Double {
                    before[keyPath: value] * (1 - part) + mood[keyPath: value] * part
                }
                let turn = 2 * Double.pi * Double(rows.count)
                let bends = 0.6 * sin(turn / 97) + 0.4 * sin(turn / 41 + 1)
                rows.append(
                    Row(
                        walls: levels.height(time, 1 / place.rate(time), dynamics: between(\.dynamics)),
                        heading: Float(bends * (0.03 + 0.25 * between(\.movement))),
                        shape: SIMD3(Float(between(\.bass)), Float(between(\.hardness)), Float(between(\.brightness)))))
            }
            places.append(place)
            before = mood
        }
        (self.rows, self.tracks) = (rows, places)
    }

    /// The row the ship is at.
    public func row(track: Int, seconds: Double) -> Double {
        guard tracks.indices.contains(track), seconds.isFinite else { return 0 }
        let track = tracks[track]
        return track.start + track.distance(min(max(0, seconds), track.seconds))
    }

    /// Rows for each second at a place.
    func rate(at row: Double) -> Double {
        // The first track that ends later. Its end is after the start of all tracks behind it.
        var (low, high) = (0, tracks.count)
        while low < high {
            let middle = (low + high) / 2
            if tracks[middle].end > row { high = middle } else { low = middle + 1 }
        }
        guard low < tracks.count else { return tracks.last?.to ?? FlightMood().rate }
        return tracks[low].rate(tracks[low].time(max(0, row - tracks[low].start)))
    }

    /// Also before the start and after the end.
    subscript(row: Int) -> Row { rows.indices.contains(row) ? rows[row] : Row() }

    /// How loud each side is, found quickly for any moment.
    private struct Levels {
        private var loud: [SIMD2<Float>] = []
        private var sums = [SIMD2<Float>.zero]

        init(_ data: Data, _ factor: Float) {
            let bytes = [UInt8](data)
            for point in 0..<bytes.count / 2 {
                let level = SIMD2(Float(bytes[point * 2]), Float(bytes[point * 2 + 1])) / 255 * factor
                let scaled = level.clamped(lowerBound: .zero, upperBound: .one)
                loud.append(scaled * scaled)  // Stored as the square root of the level.
                sums.append(sums[point] + loud[point])
            }
        }

        /// Loud music is loud all the time, so what stands out from the seconds around it counts most.
        func height(_ time: Double, _ length: Double, dynamics: Double) -> SIMD2<Float> {
            guard !loud.isEmpty else { return FlightLand.calm }
            let first = Int(time * VinylLayout.pointRate)
            guard first < loud.count else { return SIMD2(repeating: 0.06) }
            let last = min(loud.count, max(first + 1, Int((time + length) * VinylLayout.pointRate)))
            var peak = SIMD2<Float>.zero
            for level in loud[first..<last] { peak = peak.replacing(with: level, where: level .> peak) }
            let reach = Int(1.5 * VinylLayout.pointRate)
            let (from, to) = (max(0, first - reach), min(loud.count, first + reach + 1))
            let usual = (sums[to] - sums[from]) / Float(to - from)
            let height = 0.06 + usual * 0.55 + (peak - usual) * Float(0.6 + 1.4 * dynamics)
            return height.clamped(lowerBound: SIMD2(repeating: 0.03), upperBound: SIMD2(repeating: 1.2))
        }
    }
}
