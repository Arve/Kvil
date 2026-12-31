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
        #expect(sky.moment(30).level < 0.35 && sky.moment(90).level > 0.7)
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

    private final class Clock: @unchecked Sendable { var now = 0.0 }
    /// 2025-12-21 23:00 UTC, a night without a Moon in Kautokeino.
    private let night = 788_050_800.0
    /// Right ascension and declination in degrees, from the usual tables and not from Kvil's own data.
    private let dipper = [
        (206.885, 49.313), (200.981, 54.925), (193.507, 55.960), (183.857, 57.033), (178.458, 53.695), (165.460, 56.383),
        (165.932, 61.751),
    ]
    /// Where a star must be in a picture of 1280 by 720, calculated apart from the shader.
    private func place(_ star: (Double, Double), _ time: Double) -> (x: Double, y: Double)? {
        let turn = (280.46061837 + 360.98564736629 * (time / 86_400 + 365.5) + 23.04 - star.0) * .pi / 180
        let (up, north) = (star.1 * .pi / 180, 69.01 * .pi / 180)
        let high = sin(up) * sin(north) + cos(up) * cos(turn) * cos(north)
        let far = sin(up) * cos(north) - cos(up) * cos(turn) * sin(north)
        let scale = 3.618 / (1 + far)
        let (x, y) = (-cos(up) * sin(turn) * scale, high * scale - 1.2605)
        return high > 0 && abs(x) < 1.75 && abs(y) < 0.98 ? (640 + x * 360, 360 - y * 360) : nil
    }

    @Test("VIS-005: the stars are the real ones over Kautokeino, and move with the clock")
    func realStars() throws {
        let clock = Clock()
        let made = AuroraRenderer(AuroraSky([steady(60, 0)]), clock: { clock.now })
        let renderer = try #require(made)
        #expect(NorthernStars.all.count == 4_242)
        for hours in [0.0, 5] {
            clock.now = night + hours * 3_600
            let pixels = try #require(renderer.pixels(width: 1_280, height: 720, row: 20)).pixels
            func light(_ star: (Double, Double)) throws -> Int {
                let at = try #require(place(star, clock.now))
                return (Int(at.y) - 1...Int(at.y) + 1).flatMap { y in (Int(at.x) - 1...Int(at.x) + 1).map { Int(pixels[(y * 1_280 + $0) * 4 + 1]) } }
                    .max()!
            }
            // Vega, Deneb and Eltanin, and later the Dipper.
            for star in hours == 0 ? [(279.235, 38.784), (310.358, 45.280), (269.152, 51.489)] : [(269.152, 51.489)] {
                #expect(try light(star) > 70, "\(hours) \(star)")
            }
        }
    }

    @Test("VIS-005: the Big Dipper keeps its shape when it comes in from above")
    func shapes() throws {
        let clock = Clock()
        let made = AuroraRenderer(AuroraSky([steady(60, 0)]), clock: { clock.now })
        let renderer = try #require(made)
        var checked = 0
        for step in 0..<96 {
            let time = night + Double(step) * 900
            let places = dipper.compactMap { place($0, time) }
            guard places.count == dipper.count else { continue }
            // Compared with the real angles between the stars. An ordinary lens gives more than 2 here.
            var scales: [Double] = []
            for one in 0..<7 {
                for other in 0..<one {
                    let (a, b) = (dipper[one], dipper[other])
                    let (up, over) = (a.1 * Double.pi / 180, b.1 * Double.pi / 180)
                    let angle = acos(sin(up) * sin(over) + cos(up) * cos(over) * cos((a.0 - b.0) * .pi / 180))
                    scales.append(hypot(places[one].x - places[other].x, places[one].y - places[other].y) / angle)
                }
            }
            #expect(scales.max()! / scales.min()! < 1.3, "\(step)")
            checked += 1
            guard checked % 5 == 1 else { continue }
            clock.now = time
            let pixels = try #require(renderer.pixels(width: 1_280, height: 720, row: 20)).pixels
            for at in places {
                let near = (Int(at.y) - 1...Int(at.y) + 1).flatMap { y in (Int(at.x) - 1...Int(at.x) + 1).map { pixels[(y * 1_280 + $0) * 4 + 1] } }
                #expect(near.max()! > 50, "\(step) \(at)")
            }
        }
        #expect(checked > 10)
    }

    @Test("VIS-005: the stars twinkle, each in its own way, and the music does not matter to them")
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
        let series = try (0..<8).map { try picture(night + Double($0) * 0.1) }
        let bright = series[0].indices.sorted { series[0][$0] > series[0][$1] }.prefix(40)
        let swings = bright.map { place in series.map { $0[place] }.max()! - series.map { $0[place] }.min()! }
        #expect(swings.count { $0 > 8 } > 30, "\(swings)")
        #expect(Set(bright.map { place in series.indices.max { series[$0][place] < series[$1][place] }! }).count > 4)
        #expect(series.allSatisfy { picture in bright.count { picture[$0] > 15 } > 35 }, "They never go out")
        #expect(try picture(night, row: 40) == series[0])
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
