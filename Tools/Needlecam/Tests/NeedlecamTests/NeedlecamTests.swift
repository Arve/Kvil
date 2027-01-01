import AVFAudio
import Foundation
import Testing

@testable import ABTest
@testable import Groove

/// Synthetic sound only.
struct GrooveTests {
    private let renderer = GrooveRenderer()!
    private let rate = 44_100.0
    private func tone(_ hz: Double, _ level: Double = 0.4, seconds: Double = 10) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(level * sin(Double($0) * 2 * .pi * hz / rate)) }
    }
    private func sound(_ channels: [[Float]]) throws -> GrooveSound {
        try #require(GrooveSound(channels, rate: rate, device: renderer.device))
    }
    private func pixels(_ sound: GrooveSound, _ ride: Ride, at seconds: Double = 5) throws -> [UInt8] {
        try #require(renderer.pixels(sound, ride: ride, seconds: seconds, width: 320, height: 180)).pixels
    }
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } }

    @Test("Each step halves the points, and keeps only what the new points can hold")
    func downsampling() throws {
        let low = try sound([tone(40)]), high = try sound([tone(5000)])
        func swing(_ sound: GrooveSound, _ step: Int) -> Double {
            (100..<300).map { abs(sound.point($0, step: step).x) }.max() ?? 0
        }
        for step in 1...GrooveSound.steps { #expect(low.levels[step].count == (low.levels[step - 1].count + 1) / 2) }
        // 1:256 is 172 points a second, so it can hold 40 Hz but not 5 kHz.
        #expect(swing(low, 8) > 0.25)
        #expect(swing(high, 8) < 0.01)
    }

    @Test("A sound stays at its moment, however few the points", arguments: 0...GrooveSound.steps)
    func moment(step: Int) throws {
        // A soft push with its middle at 5 seconds, wider than the points.
        let width = max(0.01, 1.5 * Double(1 << step) / rate)
        let push = (0..<441_000).map { i in Float(0.8 * exp(-pow((Double(i) / rate - 5) / width, 2))) }
        let made = try sound([push])
        let level = made.levels[step]
        var sum = 0.0, moment = 0.0
        for i in 0..<level.count {
            let value = made.point(i, step: step).x
            sum += value
            moment += value * (Double(i) + 0.5) * Double(1 << step) / rate
        }
        #expect(abs(moment / sum - 5) < 0.002)
        let middle = made.place(5, step: step)
        #expect(made.walls(middle, step: step).x >= made.walls(middle + 1, step: step).x)
        #expect(made.walls(middle, step: step).x >= made.walls(middle - 1, step: step).x)
    }

    @Test("The camera stays between the walls, whatever the sound")
    func between() throws {
        var random = SystemRandomNumberGenerator()
        let wild = (0..<2).map { _ in (0..<100_000).map { _ in Float.random(in: -1...1, using: &random) } }
        let made = try sound(wild)
        for step in [0, 3, 8] {
            for _ in 0..<300 {
                let seconds = Double.random(in: 0...2.2, using: &random)
                let walls = made.walls(made.place(seconds, step: step), step: step)
                let camera = GrooveRenderer.camera(made, Ride(step: step, height: 0.3), seconds: seconds)
                // The walls go up at 45 degrees from the bottom.
                let bottom = -(0.5 + (walls.y - walls.x) / 2), middle = (walls.x + walls.y) / 2
                #expect(camera.y > bottom && abs(camera.x - middle) < camera.y - bottom)
            }
        }
    }

    @Test("Every value changes the picture, and so does each channel")
    func values() throws {
        let both = try sound([tone(40), tone(55)]), start = try pixels(both, Ride())
        for ride in [Ride(step: 4), Ride(height: 0.3), Ride(height: 1.8), Ride(field: 50), Ride(tilt: 30), Ride(tilt: -30)] {
            #expect(difference(start, try pixels(both, ride)) > 100_000, "\(ride)")
        }
        #expect(difference(start, try pixels(sound([tone(40), tone(1, 0)]), Ride())) > 50_000)
        #expect(difference(start, try pixels(sound([tone(1, 0), tone(55)]), Ride())) > 50_000)
        #expect(difference(start, try pixels(both, Ride(), at: 5.01)) > 50_000)
    }

    @Test("Looking up shows more light, and looking down less")
    func tilt() throws {
        let made = try sound([tone(40)])
        func light(_ tilt: Double) throws -> Int { try pixels(made, Ride(tilt: tilt)).reduce(0) { $0 + Int($1) } }
        #expect(try light(60) > light(0) && light(0) > light(-60))
    }

    @Test("Strange values and places do not crash")
    func strange() throws {
        #expect(GrooveSound([], rate: rate, device: renderer.device) == nil)
        #expect(GrooveSound([[]], rate: rate, device: renderer.device) == nil)
        for rate in [0, -1, .nan, .infinity, 1e12] { #expect(GrooveSound([[0]], rate: rate, device: renderer.device) == nil) }
        let made = try sound([[.nan, .infinity, -.infinity, 1e30, 0]])
        for seconds in [-5, 0, 1e9, .nan, .infinity] {
            for step in [-3, 0, 12, 99] { _ = try pixels(made, Ride(step: step, height: .nan, field: 1e9, tilt: -.infinity), at: seconds) }
        }
    }
}

struct PlaybackTests {
    private let rate = 44_100.0
    private let sound: [[Float]] = [(0..<441_000).map { Float(0.5 * sin(Double($0) * 0.05)) }]
    private func render(_ platter: inout Platter, seconds: Double) -> [Float] {
        var output = [Float](repeating: 0, count: Int(seconds * rate))
        output.withUnsafeMutableBufferPointer { platter.render(sound, rate: rate, volume: 1, to: [$0]) }
        return output
    }

    @Test("Half speed moves half as far, without a sound")
    func half() {
        var platter = Platter()
        (platter.isPlaying, platter.pace) = (true, 0.5)
        _ = render(&platter, seconds: 0.5)
        let from = platter.position
        let output = render(&platter, seconds: 1)
        #expect(abs((platter.position - from) / rate - 0.5) < 0.001)
        #expect(output.allSatisfy { $0 == 0 })
    }

    @Test("The sound goes off and on again softly")
    func soft() {
        var platter = Platter()
        platter.isPlaying = true
        var output = render(&platter, seconds: 0.5)
        #expect(output.suffix(4000).contains { abs($0) > 0.45 })
        platter.pace = 0.5
        output += render(&platter, seconds: 0.5)
        platter.pace = 1
        output += render(&platter, seconds: 0.5)
        #expect(output.suffix(4000).contains { abs($0) > 0.45 })
        // The tone itself moves at most 0.025 between two samples.
        #expect(zip(output, output.dropFirst()).allSatisfy { abs($0 - $1) < 0.03 })
    }

    @Test("The pictures move evenly when the sound reports unevenly, and follow a jump at once")
    func even() {
        for speed in [1.0, 0.5] {
            var clock = SmoothClock()
            var shown: [Double] = []
            for i in 0..<600 {
                let time = Double(i) / 60
                let uneven = i % 2 == 0 ? 0.002 : -0.002
                shown.append(clock.step(Moment(seconds: time * speed + uneven, speed: speed), at: time).seconds)
            }
            let steps = zip(shown.dropFirst(), shown).map { $0 - $1 }
            #expect(steps.suffix(300).allSatisfy { abs($0 - speed / 60) < 0.0005 })
            #expect(abs(shown.last! - 599.0 / 60 * speed) < 0.003)
            #expect(clock.step(Moment(seconds: 90, speed: speed), at: 10).seconds == 90)
            #expect(clock.step(Moment(seconds: 90.01, speed: 0), at: 10.016).seconds == 90.01)
        }
    }
}
