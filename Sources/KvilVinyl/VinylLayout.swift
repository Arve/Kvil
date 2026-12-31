import Foundation

/// A track as the record sees it.
public struct VinylTrack: Equatable, Sendable {
    public var duration: Double
    /// Left and right peak, one byte each, `VinylLayout.pointRate` times a second. Empty if the track
    /// has not been measured.
    public var levels: Data
    public init(duration: Double, levels: Data) { (self.duration, self.levels) = (duration, levels) }
}

/// How much louder or quieter than its file an album is cut into the record (VIN-017). One value for the
/// whole album, so that quiet and loud tracks keep their difference. It only changes the picture.
public struct VinylLevel: Equatable, Sendable {
    /// In LUFS and dBTP.
    static let target = -16.0
    static let highestPeak = 0.0

    /// What each stored point is multiplied by. A point is the square root of the level.
    let factor: Float

    /// For the synthwave landscape: a loud album is turned down only this part of the way, in decibels,
    /// so that it keeps some of its drama. Measured on a real library: its tall walls are then about as
    /// high as those of ordinary albums.
    static let landscapeShare: Float = 0.5
    var landscapeFactor: Float { factor < 1 ? pow(factor, Self.landscapeShare) : factor }

    /// The album as it is in its files.
    public static let unchanged = VinylLevel()
    private init() { factor = 1 }

    /// - Parameters:
    ///   - loudness: Of the whole album, in LUFS.
    ///   - peak: The highest true peak of the album, where 1 is 0 dBTP.
    public init(loudness: Double, peak: Double) {
        // Values that make no sense change nothing.
        guard (-100...30).contains(loudness), (0.00001...1000).contains(peak) else {
            self = .unchanged
            return
        }
        let gain = min(Self.target - loudness, Self.highestPeak - 20 * log10(peak))
        factor = Float(pow(10, gain / 40))
    }
}

/// Which tracks are on which side, and how fast the record turns (VIN-010).
public struct VinylLayout: Equatable, Sendable {
    static let pointRate = 20.0
    static let singleLimit = 25.0 * 60
    /// "Approximately 50 minutes": a disc may hold a little more.
    static let discLimit = 52.0 * 60

    /// Turns per minute.
    public let speed: Double
    /// Track numbers, counted from 0. A disc has two sides, one after the other.
    public let sides: [Range<Int>]

    /// A length that makes no sense counts as none. 100 hours is the longest.
    static func sensible(_ duration: Double) -> Double {
        (0...360_000).contains(duration) ? duration : 0
    }

    public init(durations: [Double]) {
        let durations = durations.map(Self.sensible)
        let total = durations.reduce(0, +)
        speed = total <= Self.singleLimit ? 45 : 100.0 / 3
        let discs = max(1, Int((total / Self.discLimit).rounded(.up)))
        sides = Self.split(durations, into: min(discs * 2, durations.count))
    }

    public func side(of track: Int) -> Int? { sides.firstIndex { $0.contains(track) } }

    /// The split whose longest side is shortest.
    private static func split(_ durations: [Double], into count: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        var ends = [0.0]
        for duration in durations { ends.append(ends.last! + duration) }
        let all = durations.count
        // best[n] is the longest side when the first n tracks fill the sides so far.
        var best = ends
        var cuts: [[Int]] = []
        for side in 1..<max(count, 1) {
            var next = [Double](repeating: .infinity, count: all + 1)
            var cut = [Int](repeating: 0, count: all + 1)
            for end in (side + 1)..<(all + 1) {
                for start in side..<end {
                    let longest = max(best[start], ends[end] - ends[start])
                    if longest < next[end] { (next[end], cut[end]) = (longest, start) }
                }
            }
            best = next
            cuts.append(cut)
        }
        var sides: [Range<Int>] = []
        var end = all
        for cut in cuts.reversed() {
            sides.append(cut[end]..<end)
            end = cut[end]
        }
        sides.append(0..<end)
        return sides.reversed()
    }
}
