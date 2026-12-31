import Foundation
import Testing

@testable import KvilVinyl

struct AuroraTests {
    private func music(_ seconds: Int, _ level: (_ point: Int) -> (UInt8, UInt8)) -> VinylTrack {
        VinylTrack(duration: Double(seconds), levels: Data((0..<seconds * 20).flatMap { [level($0).0, level($0).1] }))
    }
    private func steady(_ seconds: Int, _ level: UInt8) -> VinylTrack { music(seconds) { _ in (level, level) } }
    /// Two strong beats each second.
    private var beats: VinylTrack { music(60) { $0 % 10 == 0 ? (255, 255) : (110, 110) } }

    @Test("VIS-005: the light grows with the music, knows what is coming, and the red light is slower")
    func light() {
        let sky = AuroraSky([steady(60, 60), steady(60, 210)])
        #expect(sky.moment(30).level < 0.25 && sky.moment(90).level > 0.7)
        #expect(sky.moment(58).level > sky.moment(30).level + 0.05, "Before the loud part")
        #expect(sky.moment(66).level > sky.moment(66).red + 0.3 && sky.moment(119).red > 0.6)
        // One picture to the next.
        for step in 0..<1200 { #expect(abs(sky.moment(Double(step + 1) / 10).level - sky.moment(Double(step) / 10).level) < 0.03) }
    }

    @Test("VIS-005: a strong sound starts in the middle, on the side of its channel, and fades in about a second")
    func ripples() {
        let sky = AuroraSky([music(20) { (200..<203).contains($0) ? (250, 60) : (60, 60) }])
        let struck = sky.pulses[101]
        #expect(struck.x > 0.4 && struck.y < 0.05)
        #expect(sky.pulses[98].x < 0.05 && sky.pulses[125].x < 0.06)
        let (pulses, part) = sky.past(10.15)
        #expect(pulses.count == AuroraSky.history && abs(part - 0.5) < 0.001)
        #expect(pulses[62] == sky.pulses[101] && pulses[63] == sky.pulses[102])
    }

    @Test("VIS-005: the places follow each other through the album, and the drift never goes back")
    func places() {
        let sky = AuroraSky([steady(60, 100), steady(30, 100)], moods: [FlightMood(pace: 0), FlightMood(pace: 1)])
        #expect(sky.place(track: 1, seconds: 5) == 65 && sky.place(track: 0, seconds: 99) == 60)
        #expect(sky.place(track: 7, seconds: 5) == 0 && sky.place(track: 0, seconds: .nan) == 0)
        #expect(zip(sky.moments, sky.moments.dropFirst()).allSatisfy { $0.drift < $1.drift })
        func speed(_ at: Double) -> Float { sky.moment(at + 1).drift - sky.moment(at).drift }
        #expect(speed(70) > speed(20) * 3)
    }

    @Test("VIS-005: missing, short and impossible groove data gives a calm sky")
    func malformed() {
        let odd = [
            VinylTrack(duration: 3, levels: Data()), VinylTrack(duration: .nan, levels: Data([1])),
            VinylTrack(duration: -4, levels: Data([1, 2, 3])), VinylTrack(duration: 2, levels: Data([9, 255, 255, 9]).dropFirst()),
        ]
        let sky = AuroraSky(odd, moods: [FlightMood(pace: .nan)])
        #expect(sky.moments.count == 50)
        #expect(sky.moments.allSatisfy { (0...1).contains($0.level) && (0...1).contains($0.red) && $0.drift.isFinite })
        #expect(sky.pulses.allSatisfy { $0.min() >= 0 && $0.max() <= 1 })
        #expect(AuroraSky([]).moment(5).level < 0.2 && AuroraSky([]).past(5).pulses.count == AuroraSky.history)
        for place in [-5, Double.nan, .infinity, 1e300] {
            #expect(sky.moment(place).level.isFinite && sky.past(place).pulses.count == AuroraSky.history)
        }
        #expect(AuroraSky([VinylTrack(duration: 360_000, levels: Data())]).moments.count == AuroraSky.limit)
    }

    @Test("VIN-017: a loud album is turned down a part of the way")
    func level() {
        let plain = AuroraSky([steady(20, 220)]).moment(10).level
        let lower = AuroraSky([steady(20, 220)], level: VinylLevel(loudness: -4, peak: 1)).moment(10).level
        #expect(lower < plain && lower > plain * 0.5)
    }

    @Test("VIS-005: the picture fills any shape, stands still when the music does, and grows with it")
    func picture() throws {
        let sky = AuroraSky([steady(60, 60), steady(60, 230)])
        let made = AuroraRenderer(sky, clock: { 1_000 })
        let renderer = try #require(made)
        let first = try #require(renderer.pixels(width: 320, height: 180, row: 30)).pixels
        #expect(try #require(renderer.pixels(width: 320, height: 180, row: 30)).pixels == first)
        #expect(try #require(renderer.pixels(width: 320, height: 180, row: 31)).pixels != first)
        func light(_ row: Double) throws -> Int {
            try #require(renderer.pixels(width: 320, height: 180, row: row)).pixels.reduce(0) { $0 + Int($1) }
        }
        #expect(try light(100) > light(30) * 5 / 4)
        for (width, height) in [(1, 1), (64, 64), (400, 100), (90, 300)] {
            for row in [0, -5, Double.nan, .infinity, 1e9] {
                #expect(renderer.pixels(width: width, height: height, row: row) != nil)
            }
        }
    }

    private final class Clock: @unchecked Sendable { var now = 50_000.0 }

    @Test("VIS-005: the stars twinkle a little, each in its own way, and follow the clock and not the music")
    func stars() throws {
        let clock = Clock()
        let made = AuroraRenderer(AuroraSky([steady(60, 0)]), clock: { clock.now })
        let renderer = try #require(made)
        let (width, height) = (640, 360)
        func picture(_ time: Double, row: Double = 20) throws -> [Int] {
            clock.now = time
            let pixels = try #require(renderer.pixels(width: width, height: height, row: row)).pixels
            // The upper half, where there is no light in silence.
            return (0..<height / 2 * width).map { Int(pixels[$0 * 4 + 1]) }
        }
        let series = try (0..<8).map { try picture(50_000 + Double($0) * 0.1) }
        let bright = series[0].indices.sorted { series[0][$0] > series[0][$1] }.prefix(40)
        let swings = bright.map { place in series.map { $0[place] }.max()! - series.map { $0[place] }.min()! }
        #expect(swings.count { $0 > 4 } > 30, "\(swings)")
        #expect(swings.max()! < 110, "Not too much: \(swings)")
        #expect(Set(bright.map { place in series.indices.max { series[$0][place] < series[$1][place] }! }).count > 4)
        #expect(series[0].count { $0 > 60 } < 400, "Not too many")
        #expect(try picture(50_000, row: 40) == series[0], "The music does not matter")

        // The real speed: nothing to see in a second, some in an hour, and all is back after a day.
        func same(_ picture: [Int]) -> Int { bright.count { abs(picture[$0] - series[0][$0]) < 90 && picture[$0] > 45 } }
        #expect(same(try picture(50_001)) > 35)
        #expect(same(try picture(53_600)) < 10)
        #expect(same(try picture(50_000 + 86_164.1)) > 35)
    }

    /// WCAG 2.3.1 counts a change of a tenth of the full light as half a flash.
    @Test("VIS-005: strong beats make no flashes, anywhere in the picture")
    func flashes() throws {
        let renderer = try #require(AuroraRenderer(AuroraSky([beats], moods: [FlightMood(pace: 1, hardness: 1, dynamics: 1)])))
        let (width, height, cell) = (320, 180, 20)
        func light(_ value: UInt8) -> Double {
            let value = Double(value) / 255
            return value <= 0.04 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        func cells(_ row: Double) throws -> [Double] {
            let pixels = try #require(renderer.pixels(width: width, height: height, row: row)).pixels
            var sums = [Double](repeating: 0, count: width / cell * (height / cell))
            for y in 0..<height {
                for x in 0..<width {
                    let at = (y * width + x) * 4
                    sums[y / cell * (width / cell) + x / cell] +=
                        0.0722 * light(pixels[at]) + 0.7152 * light(pixels[at + 1]) + 0.2126 * light(pixels[at + 2])
                }
            }
            return sums.map { $0 / Double(cell * cell) }
        }
        var most = 0.0
        // Many moments, because the curtains are in other places each time.
        for start in stride(from: 6.0, to: 58, by: 2) {
            // Any two pictures within a third of a second.
            let series = try (0..<6).map { try cells(start + Double($0) / 15) }
            for place in series[0].indices {
                let values = series.map { $0[place] }
                most = max(most, values.max()! - values.min()!)
            }
        }
        #expect(most < 0.1 && most > 0.001, "\(most)")
    }

    @MainActor
    @Test("PERF-004: a large display does not get more pixels than are needed")
    func pixels() {
        #expect(FlightDisplay.pixels(CGSize(width: 1800, height: 1800)) == CGSize(width: 1800, height: 1800))
        let large = FlightDisplay.pixels(CGSize(width: 5120, height: 2880))
        #expect(large.width * large.height <= FlightDisplay.mostPixels && abs(large.width / large.height - 16.0 / 9) < 0.01)
        #expect(FlightDisplay.pixels(.zero) == .zero && FlightDisplay.pixels(CGSize(width: -1, height: 5)) == .zero)
    }
}
