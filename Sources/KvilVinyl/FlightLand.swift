import Foundation

/// A valley made from the groove data of an album. The left wall follows the left channel, and the
/// right wall the right one. Like the record, it is an illustration and not a measurement.
public struct FlightLand: Sendable {
    /// Rows for each second of music. The ship passes one row at a time.
    public static let rate = 10.0
    /// Tracks that are not measured get a calm valley.
    static let calm = SIMD2<Float>(0.14, 0.14)
    /// About 14 hours. What comes after it is calm.
    static let limit = 500_000

    /// How high the walls are, from 0 to about 1.
    let rows: [SIMD2<Float>]
    private let starts: [Int]

    /// Takes a moment for a long album. Not for the main thread.
    public init(_ tracks: [VinylTrack]) {
        var rows: [SIMD2<Float>] = []
        var starts: [Int] = []
        for track in tracks {
            starts.append(rows.count)
            let count = max(1, Int(VinylLayout.sensible(track.duration) * Self.rate))
            rows += Self.heights(track.levels, count: min(count, Self.limit - rows.count))
        }
        (self.rows, self.starts) = (rows, starts)
    }

    /// The row the ship is at.
    public func row(track: Int, seconds: Double) -> Double {
        guard starts.indices.contains(track), seconds.isFinite else { return 0 }
        return Double(starts[track]) + min(max(0, seconds) * Self.rate, Double(Self.limit))
    }

    /// Rows in a line, also before the start and after the end.
    func window(from first: Int, count: Int) -> [SIMD2<Float>] {
        (0..<count).map { rows.indices.contains(first + $0) ? rows[first + $0] : Self.calm }
    }

    private static func heights(_ levels: Data, count: Int) -> [SIMD2<Float>] {
        guard count > 0 else { return [] }
        let levels = [UInt8](levels), points = levels.count / 2
        guard points > 0 else { return Array(repeating: calm, count: count) }
        let step = VinylLayout.pointRate / rate
        let loud = (0..<count).map { row -> SIMD2<Float> in
            let first = Int(Double(row) * step)
            guard first < points else { return .zero }
            let last = max(first + 1, min(points, Int(Double(row + 1) * step)))
            var peak = SIMD2<Float>.zero
            for point in first..<last {
                peak = max(peak, SIMD2(Float(levels[point * 2]), Float(levels[point * 2 + 1])) / 255)
            }
            return peak * peak  // Stored as the square root of the level.
        }
        // Loud music is loud all the time, so what stands out from the seconds around it counts most.
        let reach = Int(1.5 * rate)
        var sums = [SIMD2<Float>.zero]
        for value in loud { sums.append(sums[sums.count - 1] + value) }
        return loud.indices.map { row in
            let (from, to) = (max(0, row - reach), min(count, row + reach + 1))
            let usual = (sums[to] - sums[from]) / Float(to - from)
            let height = 0.06 + usual * 0.55 + (loud[row] - usual) * 1.3
            return height.clamped(lowerBound: SIMD2(repeating: 0.03), upperBound: SIMD2(repeating: 1.2))
        }
    }
}

private func max(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> { a.replacing(with: b, where: b .> a) }
