import Testing

@testable import KvilLibrary

@Suite("Measured values")
struct MeasuredValueTests {
    @Test(
        "UI-042: a point before the decimals, and a narrow space between thousands",
        arguments: [
            (-14.0, "-14.0"), (0.25, "0.2"), (-9.96, "-10.0"), (999.9, "999.9"),
            (3600.0, "3\u{202F}600.0"), (1_234_567.8, "1\u{202F}234\u{202F}567.8"),
        ])
    func measured(value: Double, text: String) {
        #expect(MeasuredValue.text(value) == text)
    }

    @Test("UI-042: sample rates have only the decimals they need")
    func rates() {
        let texts = [48, 44.1, 705.6, 2822.4].map { MeasuredValue.text($0, decimals: 0...3) }
        #expect(texts == ["48", "44.1", "705.6", "2\u{202F}822.4"])
    }
}
