import AppKit
import Testing

@testable import KvilUI

@MainActor
struct PlayerKeyTests {
    private func action(_ key: String, isGlobe: Bool = false, isOnControl: Bool = false) -> PlayerKey {
        PlayerKey.action(for: key, isGlobe: isGlobe, isOnControl: isOnControl)
    }

    @Test("KEY-008: keys without a function are taken, and Esc closes")
    func taken() {
        let arrow = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        for key in ["x", "\r", "\u{3}", "\u{7F}", " ", "å", ""] { #expect(action(key) == .ignored) }
        // macOS reports the Globe key together with arrows.
        #expect(action(arrow, isGlobe: true) == .ignored)
        #expect(action("\u{1B}") == .close && action("\u{1B}", isOnControl: true) == .close)
    }

    @Test("KEY-008: Tab, Globe with a letter, and keys for a control get through")
    func passed() {
        let arrow = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        for key in ["\t", "\u{19}"] { #expect(action(key) == .passed) }
        #expect(action("f", isGlobe: true) == .passed)
        for key in [arrow, "\r", "x"] { #expect(action(key, isOnControl: true) == .passed) }
    }

    @Test("VIN-016: only the right keys in the right order count, and a wrong one starts all over")
    func order() {
        let right = HiddenKeys.order
        func finds(_ keys: [String]) -> Bool {
            var hidden = HiddenKeys()
            return keys.map { hidden.take($0) }.last == true
        }
        #expect(finds(right) && right.count == 10)
        #expect(finds(right.map { $0.uppercased() }), "With Caps Lock")
        #expect(!finds(Array(right.dropLast())))
        for place in right.indices.dropFirst() { #expect(!finds(right[..<place] + ["x"] + right[place...])) }
        #expect(!finds([right[0]] + right), "One too many at the start is also wrong")
        #expect(finds(["x"] + right) && finds(right[..<9] + ["x"] + right))
        #expect(!finds(right + ["a"]) && finds(right + right))
    }
}
