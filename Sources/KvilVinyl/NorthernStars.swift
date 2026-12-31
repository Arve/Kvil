import Foundation

/// Real stars, as the northern lights need them (VIS-005).
struct NorthernStars {
    /// The direction, where z is the pole and x the spring equinox, and the magnitude.
    var place: SIMD4<Float>
    /// The colour (B−V), and two numbers that let each star twinkle in its own way.
    var more: SIMD4<Float>

    static let all: [NorthernStars] = {
        let bytes = [UInt8](Data(base64Encoded: StarData.packed) ?? Data())
        return (0..<bytes.count / 6).map { index in
            let at = index * 6
            let right = Double(Int(bytes[at]) | Int(bytes[at + 1]) << 8) / 65_536 * 2 * .pi
            let up = Double(Int(bytes[at + 2]) | Int(bytes[at + 3]) << 8) / 65_535 * .pi / 2
            // Multiples of these spread evenly between 0 and 1.
            let own = Double(index) * 0.618034, pace = Double(index) * 0.754878
            return NorthernStars(
                place: SIMD4(
                    Float(cos(up) * cos(right)), Float(cos(up) * sin(right)), Float(sin(up)), Float(bytes[at + 4]) / 28 - 2),
                more: SIMD4(Float(bytes[at + 5]) / 90 - 0.5, Float(own - own.rounded(.down)), Float(pace - pace.rounded(.down)), 0))
        }
    }()
}
