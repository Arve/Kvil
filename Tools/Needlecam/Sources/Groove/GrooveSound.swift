import Metal
import simd

/// The sound of a track with fewer and fewer points, for drawing.
public final class GrooveSound: @unchecked Sendable {  // Never changed after it is made.
    struct Level {
        /// Where its points begin in the buffer.
        var start: Int
        var count: Int
        /// Lets the walls move as much as with all the points, because fine detail carries some of the swing.
        var boost: Double
    }
    /// The last one is 1:4096.
    public static let steps = 12
    let buffer: any MTLBuffer
    let levels: [Level]
    let rate: Double

    /// - Parameter sound: One or two channels, from -1 to 1. Values outside are cut off.
    public init?(_ sound: [[Float]], rate: Double, device: any MTLDevice) {
        guard let left = sound.first, !left.isEmpty, rate.isFinite, rate > 0, rate <= 400_000 else { return nil }
        let right = sound.count > 1 ? sound[1] : left
        let count = min(left.count, right.count)
        guard count > 0, count < 400_000_000 else { return nil }
        var counts = [count]
        for _ in 0..<Self.steps { counts.append((counts.last! + 1) / 2) }
        guard let buffer = device.makeBuffer(length: counts.reduce(0, +) * 4, options: .storageModeShared) else { return nil }
        let places = buffer.contents().bindMemory(to: SIMD2<Int16>.self, capacity: counts.reduce(0, +))

        func clean(_ value: Float) -> Float { value.isFinite ? max(-1, min(1, value)) : 0 }
        var points = [SIMD2<Float>](unsafeUninitializedCapacity: count) { space, made in
            for i in 0..<count { (space.baseAddress! + i).initialize(to: [clean(left[i]), clean(right[i])]) }
            made = count
        }
        var levels: [Level] = [], start = 0, whole = 0.0
        for (step, count) in counts.enumerated() {
            if step > 0 {
                // Each point is between two of the old ones. The ones around them soften it, so that little is left
                // of what is too fast for the new points.
                points = [SIMD2<Float>](unsafeUninitializedCapacity: count) { [points] space, made in
                    let last = points.count - 1
                    for i in 0..<count {
                        let middle = points[min(last, 2 * i)] + points[min(last, 2 * i + 1)]
                        let outer = points[max(0, 2 * i - 1)] + points[min(last, 2 * i + 2)]
                        (space.baseAddress! + i).initialize(to: (middle * 3 + outer) / 8)
                    }
                    made = count
                }
            }
            var sum = 0.0
            for i in 0..<count {
                places[start + i] = SIMD2<Int16>(points[i] * 32767, rounding: .towardZero)
                sum += Double(simd_length_squared(points[i]))
            }
            let swing = (sum / Double(count)).squareRoot()
            if step == 0 { whole = swing }
            levels.append(Level(start: start, count: count, boost: swing > 1e-5 ? min(40, max(1, whole / swing)) : 1))
            start += count
        }
        (self.buffer, self.levels, self.rate) = (buffer, levels, rate)
    }

    /// Where a moment is, in points. A point stands for the middle of the samples it is made of.
    func place(_ seconds: Double, step: Int) -> Double {
        let size = Double(1 << step)
        return (seconds * rate + 0.5) / size - 0.5
    }
    func point(_ i: Int, step: Int) -> SIMD2<Double> {
        let level = levels[step]
        guard i >= 0, i < level.count else { return .zero }
        let value = buffer.contents().assumingMemoryBound(to: SIMD2<Int16>.self)[level.start + i]
        return [Double(value.x) / 32767, Double(value.y) / 32767]
    }
    /// How far the walls are moved, in groove widths. The same curve as in the shader.
    func walls(_ place: Double, step: Int) -> SIMD2<Double> {
        let whole = place.rounded(.down), f = place - whole, i = Int(whole)
        let a = point(i - 1, step: step), b = point(i, step: step), c = point(i + 1, step: step), d = point(i + 2, step: step)
        let k1 = (c - a) * 0.5, k2 = a - 2.5 * b + 2 * c - 0.5 * d, k3 = 1.5 * (b - c) + 0.5 * (d - a)
        let x = (((k3 * f + k2) * f + k1) * f + b) * GrooveRenderer.swing * levels[step].boost / GrooveRenderer.most
        return GrooveRenderer.most * x / (1 + x * x).squareRoot()
    }
}
