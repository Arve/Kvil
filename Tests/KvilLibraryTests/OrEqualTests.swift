import Foundation
import Testing

@testable import KvilLibrary

@Suite("At least and at most")
struct OrEqualTests {
    private func limits(_ text: String) throws -> SearchQuery.Limits? {
        let term = try SearchQuery(text).terms.first
        guard case .number(let limits)? = term?.values.first else { return nil }
        return limits
    }

    @Test(
        "SRCH-011: >= and <= include the number, in either order of the signs",
        arguments: [
            ("bpm:>=113", 113, true, false), ("bpm:=>113", 113, true, false), ("bpm:<=113", 113, false, true),
            ("bpm:=<113", 113, false, true), ("peak:>=-1", -1, true, false), ("peak:=<-1.5", -1.5, false, true),
            ("length:>=4m30s", 270, true, false), ("length:<=4:30", 270, false, true), ("added:<=2w", 14, false, true),
            ("il:>=-14", 14, true, false), ("rating:=>4", 4, true, false),
        ] as [(String, Double, Bool, Bool)])
    func including(_ text: String, _ value: Double, _ above: Bool, _ below: Bool) throws {
        let limits = try #require(try limits(text))
        #expect(limits.contains(value))
        #expect(limits.contains(value + 0.5) == above && limits.contains(value - 0.5) == below)
    }

    @Test("SRCH-011: > and < still leave the number out", arguments: ["bpm:>113", "bpm:<113"])
    func excluding(_ text: String) throws {
        #expect(try #require(try limits(text)).contains(113) == false)
    }

    @Test(
        "What is not finished being typed is left out",
        arguments: ["bpm:=", "bpm:>=", "bpm:=<", "peak:>=-", "peak:=<-", "length:>=", "played:<="])
    func unfinished(_ text: String) throws {
        #expect(try SearchQuery("blue " + text).terms.isEmpty)
    }

    @Test(
        "Values that cannot be understood are reported",
        arguments: ["bpm:=5", "bpm:==5", "bpm:>>5", "bpm:<>5", "bpm:>=<5", "bpm:>==5", "bpm:>=fast", "bpm:5>=", "bpm:=="])
    func errors(_ text: String) {
        #expect(throws: SearchQuery.misunderstood) { try SearchQuery(text) }
    }
}
