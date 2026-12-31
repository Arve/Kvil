import Foundation
import Testing

@testable import KvilVinyl

struct FlightTests {
    private func track(_ seconds: Double, _ levels: [UInt8]) -> VinylTrack { VinylTrack(duration: seconds, levels: Data(levels)) }
    private func steady(_ seconds: Int, _ left: UInt8, _ right: UInt8) -> VinylTrack {
        track(Double(seconds), (0..<seconds * 20).flatMap { _ in [left, right] })
    }

    @Test("VIN-016: each wall follows its own channel, and loud music has higher walls")
    func walls() {
        let land = FlightLand([steady(10, 220, 40), steady(10, 40, 40)])
        func walls(_ track: Int, _ seconds: Double) -> SIMD2<Float> { land[Int(land.row(track: track, seconds: seconds))].walls }
        #expect(walls(0, 5).x > walls(0, 5).y * 3)
        #expect(walls(0, 5).x > walls(1, 5).x * 3)
        var levels = [UInt8](repeating: 120, count: 400)
        levels[200] = 255
        let sudden = track(10, levels)
        func peak(_ dynamics: Double) -> Float {
            let land = FlightLand([sudden], moods: [FlightMood(dynamics: dynamics)])
            let row = Int(land.row(track: 0, seconds: 5))
            return (row - 1...row + 1).map { land[$0].walls.x }.max()!
        }
        #expect(peak(0.5) > walls(1, 5).x * 3, "A sudden sound stands out")
        #expect(peak(1) > peak(0) * 1.3, "More so in dynamic music")
    }

    @Test("VIN-017: what the music adds to the walls follows the level of the album, and calm stays calm")
    func level() {
        let music = [steady(10, 200, 100)]
        // 12 dB down on the record, but only 6 here, so half the level.
        let down = VinylLevel(loudness: -4, peak: 1)
        let (plain, lower) = (FlightLand(music)[10].walls - 0.06, FlightLand(music, level: down)[10].walls - 0.06)
        #expect(abs(lower.x / plain.x - 0.5) < 0.01 && abs(lower.y / plain.y - 0.5) < 0.01)
        // Quiet albums are turned up all the way: 12 dB.
        let quiet = VinylLevel(loudness: -28, peak: 0.1)
        #expect(quiet.landscapeFactor == quiet.factor && abs(quiet.factor - 2) < 0.01)
        // Turned up, a point ends at full level.
        let up = VinylLevel(loudness: -40, peak: 0.01)
        #expect(FlightLand(music, level: up)[10].walls == FlightLand([steady(10, 255, 255)])[10].walls)
        #expect(FlightLand([track(10, [])], level: down).rows == FlightLand([track(10, [])]).rows)
    }

    @Test("VIN-016: the ship is where the music is, across tracks, and never goes back")
    func place() {
        let moods = [FlightMood(pace: 1), FlightMood(pace: 0), FlightMood(pace: 0.6)]
        let land = FlightLand([steady(10, 100, 100), steady(5, 100, 100), steady(2, 100, 100)], moods: moods)
        #expect(land.row(track: 0, seconds: 2) == 2 * moods[0].rate)
        #expect(abs(land.row(track: 0, seconds: 10) - land.row(track: 1, seconds: 0)) < 0.001, "No jump between tracks")
        var last = -1.0
        for (track, seconds) in [(0, 10), (1, 5), (2, 2)] {
            for step in 0...seconds * 20 {
                let row = land.row(track: track, seconds: Double(step) / 20)
                #expect(row >= last)
                last = row
            }
        }
        #expect(land.rows.count == Int(last.rounded(.up)))
        for (track, seconds) in [(-1, 0), (3, 0), (0, .nan), (0, .infinity)] as [(Int, Double)] {
            #expect(land.row(track: track, seconds: seconds) == 0)
        }
        #expect(land.row(track: 0, seconds: -5) == 0)
        #expect(land.row(track: 0, seconds: 1e300) == land.row(track: 0, seconds: 10))
    }

    @Test("VIN-016: fast music is much faster, and the speed changes softly between tracks")
    func speed() {
        #expect(abs(FlightMood(pace: 0).rate - 2) < 0.001 && FlightMood(pace: 1).rate == 28)
        #expect(FlightMood(pace: 0.2).rate < 5 && FlightMood(pace: 0.85).rate > 22)
        // More than this, and the ground seems to roll backwards.
        #expect(FlightMood(pace: 1).rate / 60 < 0.5)
        let land = FlightLand([steady(20, 100, 100), steady(20, 100, 100)], moods: [FlightMood(pace: 0), FlightMood(pace: 1)])
        func rate(_ track: Int, _ seconds: Double) -> Double { land.rate(at: land.row(track: track, seconds: seconds)) }
        #expect(abs(rate(0, 10) - 2) < 0.001 && abs(rate(1, 0) - 2) < 0.001)
        #expect(abs(rate(1, 1.5) - 15) < 0.001 && abs(rate(1, 10) - 28) < 0.001)
        #expect(land.rate(at: 1e9) == 28 && FlightLand([]).rate(at: 0) > 0)
        // What is heard at a row is what shaped it.
        for seconds in [0.5, 2, 2.99, 3.01, 12] {
            let row = land.row(track: 1, seconds: seconds)
            #expect(abs((land.row(track: 1, seconds: seconds + 0.001) - row) / 0.001 - land.rate(at: row)) < 0.05)
        }
    }

    @Test("VIN-016: the character of the music shapes the valley, and blends from track to track")
    func character() {
        let (dull, sharp) = (FlightMood(bass: 0, hardness: 0, brightness: 0, movement: 0), FlightMood(bass: 1, hardness: 1, brightness: 1, movement: 1))
        let land = FlightLand([steady(30, 200, 200), steady(30, 200, 200)], moods: [dull, sharp])
        func shape(_ track: Int, _ seconds: Double) -> SIMD3<Float> { land[Int(land.row(track: track, seconds: seconds))].shape }
        #expect(shape(0, 10) == .zero && shape(1, 10) == .one)
        #expect(shape(1, 1.5).x > 0.3 && shape(1, 1.5).x < 0.7)
        func winds(_ mood: FlightMood) -> Float { FlightLand([steady(60, 200, 200)], moods: [mood]).rows.map { abs($0.heading) }.max()! }
        #expect(winds(sharp) > winds(dull) * 5)
        let odd = FlightMood(pace: .nan, bass: .infinity, hardness: -9, brightness: 7)
        #expect(odd == FlightMood(pace: 0.5, bass: 1, hardness: 0, brightness: 1))
    }

    @Test("VIN-016: missing, short and impossible groove data gives a calm valley")
    func malformed() {
        let land = FlightLand([track(3, []), track(.nan, [1]), track(-4, [1, 2, 3]), track(2, [255, 255, 9])])
        let start = land.row(track: 3, seconds: 0)
        #expect(land.row(track: 1, seconds: 5) == start, "Tracks without a length take no room")
        #expect(land.rows[..<Int(start)].allSatisfy { $0.walls == FlightLand.calm })
        #expect(land.rows.allSatisfy { $0.walls.min() >= 0 && $0.walls.max() <= 1.2 })
        #expect(land[-3].walls == FlightLand.calm && land[9_999].walls == FlightLand.calm)
        #expect(FlightLand([track(360_000, []), track(360_000, [])]).rows.count == FlightLand.limit)
        #expect(FlightLand([]).row(track: 0, seconds: 1) == 0)
        let slice = Data([9, 9, 255, 0, 255, 0]).dropFirst(2)
        #expect(FlightLand([VinylTrack(duration: 0.1, levels: slice)]).rows[0].walls.x > 0.5, "Data that does not start at 0")
    }

    @Test("VIN-016: nothing behind a mountain is seen through it")
    func solid() throws {
        let source = FlightShader.source
        let start = try #require(source.range(of: "// MARK: Land")), end = try #require(source.range(of: "// MARK: Ship"))
        #expect(!source[start.upperBound..<end.lowerBound].contains("sky("))
    }

    @Test("VIN-016: the ship has four engines in an X and only faces that can be drawn")
    func ship() {
        let ship = FlightShip()
        #expect(Set(ship.nozzles.map { [$0.x > 0, $0.y > 0] }).count == 4)
        #expect(ship.vertices.count % 3 == 0 && !ship.vertices.isEmpty)
        #expect(ship.vertices.allSatisfy { abs(($0.normal * $0.normal).sum() - 1) < 0.001 })
    }

    @Test("VIN-016: the picture changes with the place and the thrust, and is the same for the same ones")
    func picture() throws {
        let renderer = try #require(FlightRenderer(FlightLand([steady(60, 220, 60)])))
        let first = try #require(renderer.pixels(size: 200, row: 100))
        #expect(renderer.pixels(size: 200, row: 100) == first)
        #expect(renderer.pixels(size: 200, row: 103) != first)
        #expect(renderer.pixels(size: 200, row: 100, thrust: 0) != first)
        #expect(Set(first).count > 100, "There is something to see")
        for row in [0, -5, Double.nan, .infinity, 4095.99, 4096, 900_000] {
            #expect(renderer.pixels(size: 64, row: row) != nil)
        }
    }

    @Test("VIN-016: a wide or tall picture has the same middle, and ground out to its edges")
    func shapes() throws {
        let renderer = try #require(FlightRenderer(FlightLand([steady(60, 100, 100)])))
        func pixel(_ width: Int, _ height: Int, _ x: Int, _ y: Int) throws -> [Int] {
            let pixels = try #require(renderer.pixels(width: width, height: height, row: 100)).pixels
            return pixels[(y * width + x) * 4..<(y * width + x) * 4 + 3].map(Int.init)
        }
        // The sun, which is round in every shape.
        let sun = try pixel(200, 200, 100, 70)
        for (width, height) in [(480, 200), (200, 400)] {
            let same = try pixel(width, height, width / 2, height / 2 - 30)
            #expect(zip(same, sun).allSatisfy { abs($0 - $1) < 12 }, "\(same) \(sun)")
        }
        // Below the horizon there is no pink light of the sky at the sides.
        for x in [2, 477] {
            let side = try pixel(480, 200, x, 125)
            #expect(side[2] < 90 || side[0] > side[2], "\(side)")
        }
    }

    @Test("VIN-016: a wall in the picture is on the side of its channel")
    func sides() throws {
        func light(_ left: UInt8, _ right: UInt8) throws -> (left: Int, right: Int) {
            let size = 200
            let still = try #require(FlightRenderer(FlightLand([steady(60, 60, 60)])))
            let flat = try #require(still.pixels(size: size, row: 100))
            let renderer = try #require(FlightRenderer(FlightLand([steady(60, left, right)])))
            let pixels = try #require(renderer.pixels(size: size, row: 100))
            var changed = (left: 0, right: 0)
            for index in 0..<size * size where (0..<3).contains(where: { abs(Int(pixels[index * 4 + $0]) - Int(flat[index * 4 + $0])) > 24 }) {
                if index % size < size / 3 { changed.left += 1 } else if index % size > size * 2 / 3 { changed.right += 1 }
            }
            return changed
        }
        let (left, right) = (try light(240, 60), try light(60, 240))
        #expect(left.left > left.right * 3, "\(left)")
        #expect(right.right > right.left * 3, "\(right)")
    }

    @MainActor
    @Test("VIN-016: the ship follows the music, never backwards, and rests when the music does")
    func following() throws {
        var heard: Double? = 100
        let renderer = try #require(FlightRenderer(FlightLand([steady(60, 200, 200)])))
        let display = FlightDisplay(renderer: renderer) { heard }
        #expect(display.isPaused && display.hitTest(.zero) == nil)
        display.advance(0.1)
        #expect(display.row == 100 && display.isPaused, "Standing still where the music is")
        heard = 105
        display.advance(0.1)
        #expect(display.row == 100)
        display.jump()
        display.advance(0.1)
        #expect(display.row == 105)

        display.isFlying = true
        #expect(!display.isPaused)
        let rate = FlightMood().rate
        for _ in 0..<600 {
            let before = try #require(display.row)
            heard = heard! + rate / 60
            display.advance(1.0 / 60)
            #expect(try #require(display.row) >= before)
        }
        #expect(abs(display.row! - heard!) < 1 && display.speed == rate, "\(display.row!) \(heard!)")
        heard = 500
        display.advance(1.0 / 60)
        #expect(display.row == 500, "A jump in the music")
        heard = nil
        display.advance(1.0 / 60)
        #expect(display.row! > 500, "It flies on while nobody knows")

        heard = 500
        display.isFlying = false
        let stop = display.row!
        for _ in 0..<600 where !display.isPaused { display.advance(1.0 / 60) }
        #expect(display.isPaused && display.speed == 0)
        #expect(display.row! > stop && display.row! < stop + 2 * rate)
    }
}
