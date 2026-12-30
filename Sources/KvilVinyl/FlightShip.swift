import simd

/// A small fighter of flat faces: a narrow hull, four wings in an X, and an engine at each wingtip.
/// `x` is right, `y` is up and `z` is forward.
struct FlightShip {
    struct Vertex {
        /// The last number is how much the face glows by itself.
        var place: SIMD4<Float>
        var normal: SIMD4<Float>
        var colour: SIMD4<Float>
    }
    typealias Point = SIMD3<Float>

    private(set) var vertices: [Vertex] = []
    /// The middle of each nozzle.
    private(set) var nozzles: [Point] = []

    private static let hull = Point(0.30, 0.33, 0.42), dark = Point(0.10, 0.11, 0.16)
    private static let steel = Point(0.46, 0.50, 0.60), stripe = Point(1.0, 0.16, 0.42)
    private static let glass = Point(0.10, 0.75, 0.95), fire = Point(0.45, 0.9, 1.0)

    init() {
        body()
        for (x, y) in [(-1, 1), (1, 1), (-1, -1), (1, -1)] as [(Float, Float)] { wing(x, y) }
    }

    private mutating func body() {
        // From the back to the nose.
        loft(
            [
                ring(z: -0.95, 0.24, 0.20), ring(z: -0.70, 0.40, 0.33), ring(z: 0.25, 0.42, 0.36),
                ring(z: 1.05, 0.30, 0.24), ring(z: 1.55, 0.12, 0.09),
            ], [Self.dark, Self.hull, Self.steel, Self.hull])
        // A cockpit on top, with a window that shines a little.
        loft(
            [
                ring(z: -0.35, 0.10, 0.05, y: 0.36), ring(z: 0.10, 0.23, 0.16, y: 0.38),
                ring(z: 0.70, 0.18, 0.10, y: 0.32), ring(z: 1.05, 0.05, 0.03, y: 0.24),
            ], [Self.dark, Self.glass, Self.glass], glow: [0, 0.35, 0.35])
        box(from: Point(-0.10, -0.05, -1.0), to: Point(0.10, 0.05, -0.93), Self.stripe, glow: 0.9)
    }

    private mutating func wing(_ x: Float, _ y: Float) {
        let tip = Point(1.72 * x, 1.12 * y, -0.25)
        let along = simd_normalize(Point(tip.x, tip.y, 0)), up = Point(-along.y, along.x, 0)
        /// A flat beam that gets narrower outwards.
        func beam(_ from: Float, _ to: Float, _ chord: (Float, Float), _ thickness: (Float, Float), _ colour: Point, glow: Float = 0) {
            func end(_ part: Float, _ chord: Float, _ thickness: Float) -> [Point] {
                let middle = Point(tip.x, tip.y, 0) * part + Point(0, 0, -0.25)
                let across = up * thickness, length = Point(0, 0, chord)
                return [middle + across - length, middle + across + length, middle - across + length, middle - across - length]
            }
            loft([end(from, chord.0, thickness.0), end(to, chord.1, thickness.1)], [colour], glow: [glow])
        }
        beam(0.12, 0.98, (0.66, 0.36), (0.17, 0.07), Self.hull)
        beam(0.20, 0.55, (0.44, 0.32), (0.20, 0.12), Self.steel)
        beam(0.62, 0.72, (0.50, 0.46), (0.12, 0.105), Self.stripe, glow: 0.25)
        // The engine: a casing, a dark ring, and the light inside it.
        func around(_ z: Float, _ radius: Float) -> [Point] { ring(z: z, radius, radius, x: tip.x, y: tip.y) }
        loft(
            [around(-0.95, 0.19), around(-0.72, 0.27), around(0.10, 0.29), around(0.42, 0.20), around(0.62, 0.08)],
            [Self.dark, Self.steel, Self.hull, Self.stripe], glow: [0, 0, 0, 0.1])
        loft([around(-0.99, 0.145), around(-0.94, 0.145)], [Self.fire], glow: [2])
        // A thin gun points forward.
        let gun = tip + Point(0, 0.3 * y, 0)
        box(from: gun - Point(0.03, 0.03, 0.35), to: gun + Point(0.03, 0.03, 0.75), Self.dark)
        nozzles.append(Point(tip.x, tip.y, -1.0))
    }

    // MARK: - Shapes

    private func ring(z: Float, _ width: Float, _ height: Float, x: Float = 0, y: Float = 0) -> [Point] {
        (0..<8).map { corner in
            let angle = (Float(corner) + 0.5) * .pi / 4
            return Point(x + cos(angle) * width, y + sin(angle) * height, z)
        }
    }

    private mutating func box(from: Point, to: Point, _ colour: Point, glow: Float = 0) {
        func end(_ z: Float) -> [Point] {
            [Point(from.x, from.y, z), Point(to.x, from.y, z), Point(to.x, to.y, z), Point(from.x, to.y, z)]
        }
        loft([end(from.z), end(to.z)], [colour], glow: [glow])
    }

    /// Joins outlines with the same number of corners, and closes both ends.
    private mutating func loft(_ rings: [[Point]], _ colours: [Point], glow: [Float] = []) {
        let corners = rings[0].count
        for part in 0..<rings.count - 1 {
            let (a, b) = (rings[part], rings[part + 1])
            let middle = (a + b).reduce(Point.zero, +) / Float(corners * 2)
            let light = glow.isEmpty ? 0 : glow[part]
            for corner in 0..<corners {
                let next = (corner + 1) % corners
                face([a[corner], a[next], b[next], b[corner]], from: middle, colours[part], light)
            }
            if part == 0 { face(a, from: middle, colours[part], light) }
            if part == rings.count - 2 { face(b, from: middle, colours[part], light) }
        }
    }

    /// A flat face that turns away from the middle of its shape.
    private mutating func face(_ corners: [Point], from middle: Point, _ colour: Point, _ glow: Float) {
        for index in 1..<corners.count - 1 {
            let points = [corners[0], corners[index], corners[index + 1]]
            var normal = simd_cross(points[1] - points[0], points[2] - points[0])
            guard simd_length(normal) > 1e-7 else { continue }
            normal = simd_normalize(normal)
            if simd_dot(normal, points[0] - middle) < 0 { normal = -normal }
            vertices += points.map {
                Vertex(place: SIMD4($0, glow), normal: SIMD4(normal, 0), colour: SIMD4(colour, 1))
            }
        }
    }
}
