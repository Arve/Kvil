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
        #expect(land.rows.count == 200)
        #expect(land.rows[50].x > land.rows[50].y * 3)
        #expect(land.rows[50].x > land.rows[150].x * 3)
        var levels = [UInt8](repeating: 120, count: 400)
        levels[200] = 255
        let peak = FlightLand([track(10, levels)]).rows
        #expect(peak[50].x > peak[49].x * 2 && peak[50].y < peak[50].x / 2, "A sudden sound stands out")
    }

    @Test("VIN-016: the ship is where the music is, across tracks")
    func place() {
        let land = FlightLand([steady(10, 100, 100), steady(5, 100, 100)])
        #expect(land.row(track: 0, seconds: 2.5) == 25)
        #expect(land.row(track: 1, seconds: 1) == 110)
        for (track, seconds) in [(-1, 0), (2, 0), (0, .nan), (0, .infinity)] as [(Int, Double)] {
            #expect(land.row(track: track, seconds: seconds) == 0)
        }
        #expect(land.row(track: 0, seconds: -5) == 0)
        #expect(land.row(track: 0, seconds: 1e300) <= Double(FlightLand.limit))
    }

    @Test("VIN-016: missing, short and impossible groove data gives a calm valley")
    func malformed() {
        let land = FlightLand([track(3, []), track(.nan, [1]), track(-4, [1, 2, 3]), track(2, [255, 255, 9])])
        #expect(land.rows.count == 30 + 1 + 1 + 20)
        #expect(land.rows[..<30].allSatisfy { $0 == FlightLand.calm })
        #expect(land.rows.allSatisfy { $0.x >= 0 && $0.x <= 1.2 && $0.y >= 0 && $0.y <= 1.2 })
        #expect(land.window(from: -3, count: 5)[0] == FlightLand.calm && land.window(from: 9_999, count: 2).count == 2)
        #expect(FlightLand([track(360_000, []), track(360_000, [])]).rows.count == FlightLand.limit)
        #expect(FlightLand([]).row(track: 0, seconds: 1) == 0)
        let slice = Data([9, 9, 255, 0, 255, 0]).dropFirst(2)
        #expect(FlightLand([VinylTrack(duration: 0.1, levels: slice)]).rows[0].x > 0.5, "Data that does not start at 0")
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
        for _ in 0..<600 {
            let before = try #require(display.row)
            heard = heard! + 10.0 / 60
            display.advance(1.0 / 60)
            #expect(try #require(display.row) >= before)
        }
        #expect(abs(display.row! - heard!) < 0.5, "\(display.row!) \(heard!)")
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
        #expect(display.row! > stop && display.row! < stop + 15)
    }
}
