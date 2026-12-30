import Foundation

/// Measured values, such as loudness, gain and sample rates, are written in one way in every
/// language and region (UI-042): a point before the decimals, and a narrow space between thousands.
public enum MeasuredValue {
    /// U+202F, which also keeps the number on one line.
    public static let thousands = "\u{202F}"

    public static func text(_ value: Double, decimals: ClosedRange<Int> = 1...1) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).locale(Locale(identifier: "en_US")))
            .replacingOccurrences(of: ",", with: thousands)
    }
}
