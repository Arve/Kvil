import Foundation
import Testing

@testable import KvilLibrary

struct SoundCharacterTests {
    private func sound(_ values: [Sound.Feature: Float]) -> Sound {
        // About the middle of a varied library.
        var all: [Sound.Feature: Float] = [
            .bass: 0.15, .attack: 0.5, .punch: 0.23, .flux: 0.07, .busy: 4.1, .bright: 9.2, .chordMoves: 0.04, .tempo: 105, .beat: 0.33,
        ]
        all.merge(values) { $1 }
        return all.reduce(into: Sound()) { $0[$1.key] = $1.value }
    }

    @Test("VIN-016: ordinary music lands in the middle")
    func ordinary() {
        let middle = SoundCharacter(sound([:]), range: 6)
        for value in [middle.pace, middle.bass, middle.hardness, middle.brightness, middle.dynamics, middle.movement] {
            #expect(value > 0.35 && value < 0.65, "\(middle)")
        }
    }

    @Test("VIN-016: tempo and hits per second make the pace, without a clear beat only the hits")
    func pace() {
        func pace(_ tempo: Float, _ busy: Float, beat: Float = 0.4) -> Double {
            SoundCharacter(sound([.tempo: tempo, .busy: busy, .beat: beat]), range: nil).pace
        }
        #expect(pace(143, 5.4) > 0.8)
        #expect(pace(65, 2.2) < 0.15)
        #expect(pace(90, 6) > 0.9, "180 that was measured as 90 is fast")
        #expect(pace(84, 2.2) < 0.1, "42 that was measured as 84 is slow")
        #expect(pace(135, 1.8, beat: 0.17) < 0.1, "An unclear beat does not make calm music fast")
        #expect(pace(143, 2, beat: 0.05) == 0)
        #expect(pace(143, 4.3, beat: 0.4) > pace(143, 4.3, beat: 0.2) && pace(143, 4.3) > 0.65)
        #expect(pace(0, 4) > 0 && pace(-1, 4).isFinite)
    }

    @Test("VIN-016: each value has its own source, and values that make no sense stay on the scale")
    func sources() {
        let middle = SoundCharacter(sound([:]), range: 6)
        #expect(SoundCharacter(sound([.bass: 0.5]), range: 6).bass > 0.9)
        #expect(SoundCharacter(sound([.attack: 1, .punch: 0.6, .flux: 0.1]), range: 6).hardness == 1)
        #expect(SoundCharacter(sound([.bright: 10.3]), range: 6).brightness == 1)
        #expect(SoundCharacter(sound([.chordMoves: 0.13]), range: 6).movement == 1)
        #expect(SoundCharacter(sound([:]), range: 18).dynamics == 1 && SoundCharacter(sound([:]), range: nil).dynamics == 0.5)
        for odd in [Float.nan, .infinity, -.infinity, -1, 0] {
            let sound = Sound.Feature.allCases.reduce(into: Sound()) { $0[$1] = odd }
            let found = SoundCharacter(sound, range: Double(odd))
            for value in [found.pace, found.bass, found.hardness, found.brightness, found.dynamics, found.movement] {
                #expect((0...1).contains(value))
            }
        }
        #expect(middle != SoundCharacter())
    }
}
