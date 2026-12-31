import AppKit
import Testing

@testable import KvilVinyl

struct VinylLayoutTests {
    @Test("VIN-010: up to 25 minutes is 45 RPM, more is 33⅓, and long albums need more discs")
    func layout() {
        #expect(VinylLayout(durations: [600, 900]).speed == 45)
        #expect(abs(VinylLayout(durations: [600, 901]).speed - 33.333) < 0.001)
        #expect(VinylLayout(durations: [Double](repeating: 300, count: 10)).sides == [0..<5, 5..<10])
        #expect(VinylLayout(durations: [Double](repeating: 300, count: 12)).sides.count == 4)
        // Even sides, and tracks stay whole.
        #expect(VinylLayout(durations: [900, 200, 200, 300]).sides == [0..<1, 1..<4])
        #expect(VinylLayout(durations: [4000]).sides == [0..<1])
        #expect(VinylLayout(durations: []).sides.isEmpty)
        let layout = VinylLayout(durations: (0..<57).map { Double(100 + $0 * 37 % 200) })
        #expect(layout.sides.flatMap { Array($0) } == Array(0..<57) && layout.sides.allSatisfy { !$0.isEmpty })
        #expect(layout.side(of: 0) == 0 && layout.side(of: 56) == layout.sides.count - 1 && layout.side(of: 57) == nil)
    }
}

struct VinylLightTests {
    @Test("VIN-012: the angle gives the direction, and the distance how low the light is")
    func light() {
        #expect(abs(VinylLight(x: -0.5, y: 0.5).angle - .pi * 0.75) < 0.0001)
        let heights = [0.1, 0.4, 0.6, 0.8, 1.0].map { VinylLight(x: 0, y: -$0).elevation * 180 / .pi }
        #expect(zip(heights, heights.dropFirst()).allSatisfy { $0 > $1 })
        #expect(heights.first! <= 70 && heights.last! > 5 && heights.last! < 15)
        // Outside the record counts as its edge.
        let far = VinylLight(x: 30, y: 40)
        #expect(abs(far.x - 0.6) < 0.0001 && abs(far.y - 0.8) < 0.0001)
        #expect(VinylLight(x: .nan, y: 0) == VinylLight(x: 0, y: 0))
    }
}

struct VinylGroovesTests {
    static func track(_ seconds: Double, _ level: UInt8) -> VinylTrack {
        VinylTrack(duration: seconds, levels: Data(repeating: level, count: Int(seconds * 20) * 2))
    }

    @Test("VIN-006, VIN-007: the runout is wide, however long the side is")
    func runout() {
        for (tracks, speed) in [([Self.track(200, 200)], 45.0), ([Self.track(1500, 255)], 100.0 / 3), ([Self.track(4000, 255)], 100.0 / 3)] {
            let grooves = VinylGrooves(tracks, speed: speed)
            #expect(grooves.musicEnd >= VinylGrooves.label + VinylGrooves.runout - 0.01)
            #expect(grooves.musicEnd - VinylGrooves.label > 1.9 * (VinylGrooves.edge - VinylGrooves.musicStart))
            #expect(grooves.profile.allSatisfy { $0.x.isFinite && $0.x <= Float(grooves.rows) && $0.z.isFinite })
        }
    }

    @Test("VIN-011: louder music takes more room, about as on a real record")
    func spacing() {
        func pitch(_ level: Float) -> Float { VinylGrooves.width(level / 255, speed: 100 / 3) }
        // The quietest and loudest track on side A of a pressing of "MCMXC a.D.", in millimetres.
        #expect(abs(pitch(65) - 0.070) < 0.003 && abs(pitch(140) - 0.117) < 0.003)
    }

    @Test("VIN-007: a side of ordinary length fills the record, and a short one leaves more")
    func filling() {
        let end = VinylGrooves.label + VinylGrooves.runout
        #expect(abs(VinylGrooves([Self.track(1200, 130)], speed: 100 / 3).musicEnd - end) < 0.01)
        #expect(abs(VinylGrooves([Self.track(1500, 220)], speed: 100 / 3).musicEnd - end) < 0.01)
        #expect(VinylGrooves([Self.track(400, 130)], speed: 100 / 3).musicEnd > end + 30)
    }

    @Test("VIN-015: there is no gap where the music goes on without a pause")
    func gapless() {
        func gaps(_ first: VinylTrack, _ second: VinylTrack) -> Int {
            let grooves = VinylGrooves([first, second], speed: 100 / 3)
            let smooth = grooves.profile.enumerated().filter {
                let r = Float($0.offset) * VinylGrooves.reach / Float(VinylGrooves.radii - 1)
                return r > grooves.musicEnd + 0.1 && r < VinylGrooves.musicStart - 0.1 && $0.element.y == 1
            }
            return smooth.count
        }
        let loud = Self.track(300, 150)
        var fading = loud
        fading.levels.replaceSubrange((fading.levels.count - 60)..., with: Data(repeating: 3, count: 60))
        #expect(gaps(loud, loud) == 0)
        // A quiet join without a pause, and a loud start after a moment of silence.
        #expect(gaps(Self.track(300, 21), loud) == 0)
        var late = loud
        late.levels.replaceSubrange(..<4, with: Data(repeating: 0, count: 4))
        #expect(gaps(loud, late) > 0)
        #expect(gaps(fading, loud) > 0)
        #expect(gaps(loud, VinylTrack(duration: 300, levels: Data())) > 0)
    }

    @Test("VIN-011: loud and quiet music are in their places, with a smooth gap between the tracks")
    func levels() throws {
        var quiet = Self.track(300, 60)
        quiet.levels.replaceSubrange((quiet.levels.count - 10)..., with: Data(repeating: 0, count: 10))
        let grooves = VinylGrooves([quiet, Self.track(300, 240)], speed: 100 / 3)
        #expect(grooves.rows == 334)
        #expect(grooves.levels.first == 60 && grooves.levels.last == 240)
        #expect(grooves.levels.count == grooves.rows * (VinylGrooves.columns + 1) * 2)
        let inMusic = grooves.profile.enumerated().filter { Float($0.offset) * VinylGrooves.reach / 4095 > grooves.musicEnd + 0.1 && Float($0.offset) * VinylGrooves.reach / 4095 < VinylGrooves.musicStart - 0.1 }.map(\.element)
        // Seen from the centre: loud, gap, quiet.
        let (inner, outer) = (try #require(inMusic.first), try #require(inMusic.last))
        #expect(inner.w > 0.9 && outer.w < 0.3)
        #expect(inMusic.contains { $0.y == 1 })
        // Not measured, or shorter than expected.
        #expect(VinylGrooves([VinylTrack(duration: 100, levels: Data())], speed: 45).rows == 75)
        #expect(VinylGrooves([VinylTrack(duration: 100, levels: Data([1, 2]))], speed: 45).rows == 75)
        #expect(VinylGrooves([], speed: 45).rows == 1)
    }

    @Test("A length that makes no sense counts as none", arguments: [
        .infinity, -.infinity, .nan, 1e300, 1e19, 1e10, -5,
    ] as [Double])
    func impossibleLength(_ seconds: Double) {
        #expect(VinylLayout(durations: [300, seconds, 300]) == VinylLayout(durations: [300, 0, 300]))
        let grooves = VinylGrooves([Self.track(100, 130), VinylTrack(duration: seconds, levels: Data())], speed: 45)
        #expect(grooves.rows == 76)
    }
}

struct VinylLevelTests {
    /// Points are the square root of the level, so 12 dB is a factor of 2.
    private static func factor(_ decibels: Double) -> Float { Float(pow(10, decibels / 40)) }

    @Test("VIN-017: an album is drawn at −16 LUFS, but its true peak never goes above 0 dBTP", arguments: [
        (-16, 0, 0), (-6, 0, -10), (-28, -20, 12), (-28, -5, 5), (-20, 0, 0), (-20, 1.5, -1.5), (-8, 3, -8),
    ] as [(Double, Double, Double)])
    func gain(loudness: Double, truePeak: Double, gain: Double) {
        let level = VinylLevel(loudness: loudness, peak: pow(10, truePeak / 20))
        #expect(abs(level.factor - Self.factor(gain)) < 0.0001)
    }

    @Test("VIN-017: values that make no sense change nothing", arguments: [
        (.nan, 1), (.infinity, 1), (-.infinity, 1), (1e300, 1), (-1e300, 1), (-10, .nan), (-10, .infinity), (-10, 0),
        (-10, -1), (-10, 1e300), (-10, 1e-300),
    ] as [(Double, Double)])
    func meaningless(loudness: Double, peak: Double) {
        #expect(VinylLevel(loudness: loudness, peak: peak) == .unchanged)
        #expect(VinylLevel.unchanged.factor == 1)
    }

    @Test("VIN-017: a loud album gets shallower and narrower grooves, and its tracks keep their difference")
    func grooves() {
        let tracks = [VinylGroovesTests.track(200, 200), VinylGroovesTests.track(200, 100)]
        let plain = VinylGrooves(tracks, speed: 45)
        let turnedDown = VinylGrooves(tracks, speed: 45, level: VinylLevel(loudness: -4, peak: 1))
        #expect(turnedDown.levels.first! == 100 && turnedDown.levels.last! == 50)
        #expect(turnedDown.musicEnd > plain.musicEnd && turnedDown.rows == plain.rows)
        // Turned up, as far as a point goes.
        let turnedUp = VinylGrooves(tracks, speed: 45, level: VinylLevel(loudness: -28, peak: 0.1))
        #expect(turnedUp.levels.first! == 255 && abs(Int(turnedUp.levels.last!) - 200) <= 1)
    }

    @Test("VIN-017: what is not measured looks as before, and so do the gaps")
    func untouched() {
        let level = VinylLevel(loudness: -4, peak: 1)
        let empty = [VinylTrack(duration: 200, levels: Data())]
        #expect(VinylGrooves(empty, speed: 45, level: level) == VinylGrooves(empty, speed: 45))
        // Just loud enough to go on without a pause, but not after it is turned down (VIN-015).
        let quiet = [VinylGroovesTests.track(200, 21), VinylGroovesTests.track(200, 21)]
        let grooves = VinylGrooves(quiet, speed: 45, level: level)
        #expect(grooves.levels.first! < VinylGrooves.silence)
        let step = VinylGrooves.reach / Float(VinylGrooves.radii - 1)
        #expect(!grooves.profile.enumerated().contains {
            let r = Float($0.offset) * step
            return r > grooves.musicEnd + 0.1 && r < VinylGrooves.musicStart - 0.1 && $0.element.y == 1
        })
    }
}

struct VinylPictureTests {
    private static func pixels(_ image: CGImage) -> (Int, Int) -> (Double, Double) {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return { x, y in
            guard let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0) }
            return (Double(colour.redComponent + colour.greenComponent + colour.blueComponent) / 3, Double(colour.alphaComponent))
        }
    }

    @Test("VIN-004, VIN-005, VIN-012: the streak is where the light is, and grooves show everywhere")
    func picture() throws {
        let renderer = try #require(VinylRenderer(), "The shader must compile")
        let side = VinylSide(
            [VinylGroovesTests.track(1200, 180)], speed: 100 / 3,
            label: VinylLabel(title: "Title", artist: "Artist", upper: .init(0, 0.5, 0), lower: .init(0.9, 0.5, 0)))
        renderer.show(side)
        /// Mean brightness of the music at an angle, against the clock from the right.
        func music(_ image: CGImage, _ angle: Double) -> Double {
            let at = Self.pixels(image)
            let values = (0..<60).map { step in
                let r = 100.0 + Double(step)
                return at(Int(200 + r * cos(angle * .pi / 180)), Int(200 - r * sin(angle * .pi / 180))).0
            }
            return values.reduce(0, +) / Double(values.count)
        }
        for angle in [0.0, 135, 250] {
            let light = VinylLight(x: 0.8 * cos(angle * .pi / 180), y: 0.8 * sin(angle * .pi / 180))
            let image = try #require(renderer.image(size: 400, turns: 0.3, light: light))
            let (near, far, beside) = (music(image, angle), music(image, angle + 180), music(image, angle + 90))
            #expect(near > far * 1.2 && far > beside * 1.2)
            // Nearly black, but not quite.
            #expect(beside > 0.01 && beside < 0.12)
            let at = Self.pixels(image)
            #expect(at(2, 2).1 == 0 && at(200, 20).1 == 1)
        }
    }

    @Test("VIN-014: the cover is the label, and text and stripes are only for albums without one")
    func label() throws {
        let context = try #require(CGContext(
            data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // Blue above red, with green at the sides, which are cut off.
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 40, y: 0, width: 120, height: 50))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 40, y: 50, width: 120, height: 50))
        let cover = try #require(context.makeImage())
        var label = VinylLabel(
            cover: cover, title: "Title", artist: "Artist", upper: .init(1, 1, 1), lower: .init(1, 1, 1))
        func colour(_ x: Int, _ y: Int) throws -> [Int] {
            let image = try #require(label.image(size: 256))
            let colour = try #require(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            return [colour.redComponent, colour.greenComponent, colour.blueComponent].map { Int($0.rounded()) }
        }
        for x in [5, 128, 250] {
            #expect(try colour(x, 60) == [0, 0, 1] && colour(x, 128 + 60) == [1, 0, 0])
        }
        label.cover = nil
        #expect(try colour(5, 60) == [1, 1, 1])
        label.title = String(repeating: "Very long ", count: 40)
        #expect(label.image(size: 256)?.width == 256)
    }
}
