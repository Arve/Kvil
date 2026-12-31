import Foundation

/// The surface of one side as numbers, derived from how loud the music is (VIN-003, VIN-011). An
/// artistic approximation, not the shape of a real groove. Distances are millimetres from the centre.
struct VinylGrooves: Equatable, Sendable {
    static let edge: Float = 151
    static let lip: Float = 149.6
    static let musicStart: Float = 146
    static let label: Float = 50
    static let hole: Float = 3.6
    /// The runout is usually as wide as the nail of a little finger (VIN-006, VIN-007).
    static let runout: Float = 10
    static let gap: Float = 0.9
    /// A short side is spread out to fill the record, but not without limit.
    static let widest: Float = 1.45
    /// The level at a join, as stored, above which the music goes on without a pause. About −48 dB.
    static let silence: UInt8 = 16

    /// The levels of one turn are one row.
    static let columns = 64
    static let radii = 4096
    static let reach: Float = 152

    /// For each distance from the centre: the turn of the music there, how smooth the surface is (1
    /// without music), the turn of the widely spaced groove in smooth parts, and how loud it is.
    var profile: [SIMD4<Float>]
    /// Left and right for each part of each turn. The last column repeats the first of the next turn.
    var levels: [UInt8]
    var rows: Int
    var musicEnd: Float

    init(_ tracks: [VinylTrack], speed: Double, level: VinylLevel = .unchanged) {
        let pointsPerTurn = VinylLayout.pointRate * 60 / speed
        let columns = Self.columns
        (levels, profile, rows, musicEnd) = ([], [], 1, Self.musicStart)
        var turns: [(width: Float, loudness: Float, isGap: Bool)] = []
        for (number, track) in tracks.enumerated() {
            if number > 0, !Self.runsOn(tracks[number - 1], track) {
                turns.append((Self.gap, 0, true))
            }
            let count = max(1, Int((VinylLayout.sensible(track.duration) * speed / 60).rounded()))
            let points = track.levels.count / 2
            for turn in 0..<count {
                var sum: Float = 0
                for column in 0...columns {
                    let time = (Double(turn) + Double(column) / Double(columns)) * pointsPerTurn
                    let (left, right) = Self.level(track.levels, points, time, level.factor)
                    levels.append(UInt8(left))
                    levels.append(UInt8(right))
                    sum += left + right
                }
                let loudness = sum / Float(2 * (columns + 1) * 255)
                turns.append((Self.width(loudness, speed: speed), loudness, false))
            }
        }
        rows = max(1, levels.count / (2 * (columns + 1)))
        if levels.isEmpty { levels = [UInt8](repeating: 0, count: 2 * (columns + 1)) }

        // Spread out or pressed together to fill the side. The gaps keep their width.
        let gaps = Float(turns.count { $0.isGap }) * Self.gap
        let music = turns.reduce(0) { $0 + ($1.isGap ? 0 : $1.width) }
        let room = Self.musicStart - Self.label - Self.runout
        let gapScale = min(1, room * 0.3 / max(gaps, 0.001))
        let scale = min(Self.widest, (room - gaps * gapScale) / max(music, 0.001))

        profile = [SIMD4<Float>](repeating: [0, 1, 0, 0], count: Self.radii)
        let step = Self.reach / Float(Self.radii - 1)
        var place = Self.musicStart
        var row: Float = 0
        func fill(from outer: Float, to inner: Float, _ value: (Float) -> SIMD4<Float>) {
            let first = max(0, Int((inner / step).rounded(.up)))
            let last = min(Self.radii - 1, Int((outer / step).rounded(.up)) - 1)
            guard first <= last else { return }
            for index in first...last {
                profile[index] = value((outer - Float(index) * step) / max(outer - inner, 0.0001))
            }
        }
        fill(from: Self.reach, to: Self.musicStart) { [0, 1, $0 * (Self.reach - Self.musicStart) / 3.6, 0] }
        for turn in turns {
            let end = place - turn.width * (turn.isGap ? gapScale : scale)
            let start = row
            if turn.isGap {
                fill(from: place, to: end) { [start, 1, $0, 0] }
            } else {
                fill(from: place, to: end) { [start + $0, 0, 0, turn.loudness] }
                row += 1
            }
            place = end
        }
        musicEnd = place
        let width = musicEnd - Self.label
        fill(from: musicEnd, to: Self.label) { [row, 1, $0 * width / 9 + 0.4, 0] }
        fill(from: Self.label, to: -1) { _ in [row, 1, 0, 0] }
    }

    /// Loud music needs more room. Measured on a real record (D-071). Millimetres.
    static func width(_ loudness: Float, speed: Double) -> Float {
        (speed > 40 ? 1.37 : 1) * (0.029 + 0.160 * loudness)
    }

    /// Whether the music goes from one track to the next without a pause. Unknown counts as a pause.
    static func runsOn(_ first: VinylTrack, _ second: VinylTrack) -> Bool {
        // A quarter of a second on each side.
        let near = Int(VinylLayout.pointRate / 4) * 2
        guard first.levels.count >= near, second.levels.count >= near else { return false }
        return first.levels.suffix(near).min()! >= silence && second.levels.prefix(near).min()! >= silence
    }

    private static func level(_ data: Data, _ points: Int, _ time: Double, _ factor: Float) -> (Float, Float) {
        // Not measured yet: an even surface.
        guard points > 0 else { return (140, 140) }
        let first = min(points - 1, Int(time))
        let second = min(points - 1, first + 1)
        let part = Float(time - time.rounded(.down))
        func value(_ point: Int, _ side: Int) -> Float {
            min(255, Float(data[data.startIndex + point * 2 + side]) * factor)
        }
        return (
            value(first, 0) * (1 - part) + value(second, 0) * part,
            value(first, 1) * (1 - part) + value(second, 1) * part
        )
    }
}
