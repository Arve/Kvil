import Foundation

/// How volume is evened out between albums (section 8). Off by default.
public struct Normalization: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        case off, preventClipping, integratedLoudness
    }
    public var mode = Mode.off
    /// In LUFS, for Integrated Loudness (NORM-012).
    public var target = -16.0
    /// Inter-sample over protection in dB: 0, 3, 6 or 12 (NORM-017).
    public var protection = 0.0

    public static let protections = [0.0, 3, 6, 12]
    public static let targets = -30.0 ... -8.0

    public init(mode: Mode = .off, target: Double = -16, protection: Double = 0) {
        self.mode = mode
        self.target = target
        self.protection = protection
    }

    /// The gain in dB for a whole album. Never positive (NORM-016), and never limits (section 8.7).
    public func gain(_ album: Loudness) -> Double {
        let ceiling = -protection
        return switch mode {
        case .off: 0
        case .preventClipping: min(0, ceiling - album.peak)
        case .integratedLoudness: min(0, target - album.loudest, ceiling - album.peak)
        }
    }
}

/// The loudest track (LUFS) and the highest true peak (dBTP) of an album.
public struct Loudness: Equatable, Sendable {
    public var loudest: Double
    public var peak: Double

    public init(loudest: Double, peak: Double) {
        self.loudest = loudest
        self.peak = peak
    }
}
