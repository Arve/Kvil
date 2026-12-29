import Foundation
import KvilLibrary
import Testing

@testable import KvilUI

@MainActor
@Suite("Results of one kind")
struct KindResultsTests {
    @Test("SRCH-019: values are shown under the names of their operators, and missing ones are left out")
    func values() {
        let text = HitValues.text([.bass, .bpm, .dynamics, .year], [81.6, nil, 9.25, 1997])
        #expect(text == "bass \(MeasuredValue.text(82, decimals: 0...0)) · dynamics \(MeasuredValue.text(9.25)) · year 1997")
        #expect(HitValues.text([], []).isEmpty)
        #expect(HitValues.text([.length], [270]) == "length 4:30")
    }

    @Test("SRCH-019: a genre opens a page that can be reopened, until no album has it")
    func genrePage() {
        let browser = Browser()
        browser.showResults(for: "kind:genre")
        browser.open(.genre("Rock"))
        #expect(browser.path == [.results("kind:genre"), .genre("Rock")])
        let other = Browser()
        other.place = browser.place
        #expect(other.path == browser.path)
    }
}
