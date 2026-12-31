import Foundation

/// How the northern lights go through an album, made from its groove data (VIS-005). An illustration, not a
/// measurement. A place in it is the number of seconds from the start of the album.
public struct AuroraSky: Sendable {
    /// For each second.
    static let rate = 10.0
    /// Almost 14 hours. What comes after it is calm.
    static let limit = 500_000
    /// Of the past, which the ripples need to run along the curtains.
    static let history = 64
    /// There is always some light, also in silence.
    static let silence: Float = 0.17
    /// What is not measured gets a faint arc.
    private static let calm = SIMD2<Float>(0.08, 0.08)

    struct Moment: Equatable, Sendable {
        /// How bright it is, and how much of the sky it fills, over several seconds. From 0 to 1.
        var level: Float = 0.1
        /// The high red light, which takes much longer to come and go.
        var red: Float = 0.1
        /// How far the curtains have drifted.
        var drift: Float = 0
        /// Bass, sharpness and movement.
        var shape = SIMD3<Float>(repeating: 0.5)
    }
    let moments: [Moment]
    /// What stands out from the seconds around it, left and right, from 0 to 1.
    let pulses: [SIMD2<Float>]
    private let starts: [Double]
    private let lengths: [Double]

    /// Takes a moment for a long album. Not for the main thread.
    public init(_ tracks: [VinylTrack], moods: [FlightMood] = [], level: VinylLevel = .unchanged) {
        var (starts, lengths, end) = ([Double](), [Double](), 0.0)
        var loud: [SIMD2<Float>] = []
        var numbers: [Int] = []
        for (number, track) in tracks.enumerated() {
            let seconds = VinylLayout.sensible(track.duration)
            starts.append(end)
            lengths.append(seconds)
            let points = track.levels.count / 2, first = track.levels.startIndex
            while loud.count < Self.limit, Double(loud.count) / Self.rate < end + seconds {
                let point = Int((Double(loud.count) / Self.rate - end) * VinylLayout.pointRate)
                var peak = points > 0 ? SIMD2<Float>.zero : Self.calm
                for index in max(0, point)..<max(0, point) + 2 where index < points {
                    let value = SIMD2(Float(track.levels[first + index * 2]), Float(track.levels[first + index * 2 + 1])) / 255
                    let scaled = (value * level.landscapeFactor).clamped(lowerBound: .zero, upperBound: .one)
                    let sound = scaled * scaled  // Stored as the square root of the level.
                    peak = peak.replacing(with: sound, where: sound .> peak)
                }
                loud.append(peak)
                numbers.append(number)
            }
            end += seconds
        }
        (self.starts, self.lengths) = (starts, lengths)

        let near = Self.average(loud, seconds: 1.5)
        // Twice, so that it swells instead of starting at a corner. It also knows what is coming.
        let wide = Self.average(Self.average(loud, seconds: 3), seconds: 3)
        var moments: [Moment] = []
        var pulses: [SIMD2<Float>] = []
        moments.reserveCapacity(loud.count)
        pulses.reserveCapacity(loud.count)
        var (pulse, drift, now) = (SIMD2<Float>.zero, 0.0, Moment())
        let step = 1 / Self.rate
        func toward(_ seconds: Double) -> Float { Float(1 - exp(-step / seconds)) }
        for index in loud.indices {
            let mood = moods.indices.contains(numbers[index]) ? moods[numbers[index]] : FlightMood()
            let over = max(0, max(loud[index].x - near[index].x, loud[index].y - near[index].y))
            var wanted = SIMD2<Float>.zero
            if over > 0 {
                let part = (loud[index] - near[index]) * Float(1.6 + 2.4 * mood.dynamics)
                wanted = part.clamped(lowerBound: .zero, upperBound: .one)
            }
            // Green light fades within about a second.
            pulse.x += (wanted.x - pulse.x) * (wanted.x > pulse.x ? 0.55 : toward(0.7))
            pulse.y += (wanted.y - pulse.y) * (wanted.y > pulse.y ? 0.55 : toward(0.7))
            pulses.append(pulse)

            let shape = SIMD3(Float(mood.bass), Float((mood.brightness + mood.hardness) / 2), Float(mood.movement))
            now.level = 1 - (1 - Self.silence) * exp(-3 * (wide[index].x + wide[index].y) / 2)
            if index == 0 { (now.red, now.shape) = (now.level * 0.6, shape) }
            now.red += (now.level - now.red) * toward(30)
            now.shape += (shape - now.shape) * toward(4)
            // Faster curtains would sweep across like flashes.
            drift += step * (0.13 + 0.40 * mood.pace)
            now.drift = Float(drift)
            moments.append(now)
        }
        (self.moments, self.pulses) = (moments, pulses)
    }

    private static func average(_ values: [SIMD2<Float>], seconds: Double) -> [SIMD2<Float>] {
        let reach = Int(seconds * rate)
        var sums = [SIMD2<Double>.zero]
        sums.reserveCapacity(values.count + 1)
        for value in values { sums.append(sums.last! + SIMD2<Double>(value)) }
        return values.indices.map { index in
            let (from, to) = (max(0, index - reach), min(values.count, index + reach + 1))
            return SIMD2<Float>((sums[to] - sums[from]) / Double(to - from))
        }
    }

    public func place(track: Int, seconds: Double) -> Double {
        guard starts.indices.contains(track), seconds.isFinite else { return 0 }
        return starts[track] + min(max(0, seconds), lengths[track])
    }

    /// Also before the start and after the end.
    func moment(_ place: Double) -> Moment {
        let (index, part) = Self.step(place)
        guard let last = moments.last else { return Moment() }
        let first = index < moments.count ? moments[index] : last
        let second = index + 1 < moments.count ? moments[index + 1] : last
        func between(_ value: KeyPath<Moment, Float>) -> Float {
            first[keyPath: value] + (second[keyPath: value] - first[keyPath: value]) * part
        }
        return Moment(
            level: between(\.level), red: between(\.red), drift: between(\.drift),
            shape: first.shape + (second.shape - first.shape) * part)
    }

    /// The latest last, and how far it is from the one before it to the last one.
    func past(_ place: Double) -> (pulses: [SIMD2<Float>], part: Float) {
        let (index, part) = Self.step(place)
        return (
            (index + 2 - Self.history..<index + 2).map { pulses.indices.contains($0) ? pulses[$0] : .zero }, part
        )
    }

    private static func step(_ place: Double) -> (Int, Float) {
        let steps = place.isFinite ? min(max(0, place * rate), 1e9) : 0
        return (Int(steps), Float(steps - steps.rounded(.down)))
    }
}
