import CoreGraphics
import Foundation
import Metal
import simd

/// Draws the flight through the valley, in any shape of picture.
/// Used from one thread at a time.
public final class FlightRenderer: Scenery, @unchecked Sendable {
    static let format = MTLPixelFormat.bgra8Unorm_srgb, depth = MTLPixelFormat.depth32Float
    static let samples = 4
    /// Of the land. Some rows are behind the ship, where the camera is.
    static let rows = 112, behind = 3, columns = 48
    /// The small shapes repeat after this many rows, some minutes.
    static let period = 4096
    /// How the ground curves away. The horizon is 140 away, and what is seen above it is higher.
    static let round: Float = height / (140 * 140)
    private static let height: Float = 4.5

    private struct Row {
        var walls: SIMD4<Float>
        var shape: SIMD4<Float>
    }
    private struct Scene {
        var camera: simd_float4x4
        var ship: simd_float4x4
        var place: SIMD4<Float>
        var course: SIMD4<Float>
        var view: SIMD4<Float>
    }
    public let device: any MTLDevice
    public let queue: any MTLCommandQueue
    public let land: FlightLand
    private let sky, ground, ship, flames: any MTLRenderPipelineState
    private let solid, open: any MTLDepthStencilState
    private let corners: any MTLBuffer
    private let cornerCount: Int
    private let nozzles: [SIMD4<Float>]
    private var buffers: (colour: any MTLTexture, depth: any MTLTexture)?

    /// Nil on a Mac without Metal. Takes a moment. Not for the main thread.
    public init?(_ land: FlightLand) {
        let model = FlightShip()
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: FlightShader.source, options: nil),
            let corners = device.makeBuffer(
                bytes: model.vertices, length: MemoryLayout<FlightShip.Vertex>.stride * model.vertices.count)
        else { return nil }
        func pipeline(_ name: String, isLight: Bool = false) -> (any MTLRenderPipelineState)? {
            let description = MTLRenderPipelineDescriptor()
            description.vertexFunction = library.makeFunction(name: name + "Corner")
            description.fragmentFunction = library.makeFunction(name: name + "Colour")
            description.rasterSampleCount = Self.samples
            description.depthAttachmentPixelFormat = Self.depth
            let colour = description.colorAttachments[0]!
            colour.pixelFormat = Self.format
            colour.isBlendingEnabled = isLight
            colour.destinationRGBBlendFactor = .one
            colour.destinationAlphaBlendFactor = .one
            return try? device.makeRenderPipelineState(descriptor: description)
        }
        func depth(writes: Bool) -> (any MTLDepthStencilState)? {
            let description = MTLDepthStencilDescriptor()
            description.depthCompareFunction = .lessEqual
            description.isDepthWriteEnabled = writes
            return device.makeDepthStencilState(descriptor: description)
        }
        guard let sky = pipeline("sky"), let ground = pipeline("land"), let ship = pipeline("ship"), let flames = pipeline("flame", isLight: true),
            let solid = depth(writes: true), let open = depth(writes: false)
        else { return nil }
        (self.device, self.queue, self.land, self.corners) = (device, queue, land, corners)
        (self.sky, self.ground, self.ship, self.flames) = (sky, ground, ship, flames)
        (self.solid, self.open) = (solid, open)
        cornerCount = model.vertices.count
        nozzles = model.nozzles.map { SIMD4($0, 1) }
    }

    public func row(track: Int, seconds: Double) -> Double { land.row(track: track, seconds: seconds) }
    public func rate(at row: Double) -> Double { land.rate(at: row) }

    // MARK: - Drawing

    /// - Parameters:
    ///   - row: Where the ship is. Everything follows from it, so a ship that stands still is a still picture.
    ///   - thrust: From 0 to 1.
    ///   - blur: How many rows pass while this picture is shown.
    public func draw(
        to target: any MTLTexture, row: Double, thrust: Double, blur: Double = 0, in commands: any MTLCommandBuffer
    ) {
        guard let buffers = buffers(target.width, target.height) else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = buffers.colour
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = buffers.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }

        let row = row.isFinite ? min(max(0, row), 1e9) : 0
        let course = course(row)
        let loud = (land[Int(row)].walls + land[Int(row) + 1].walls).sum() / 4
        var (scene, eye) = scene(
            row, course, blur: Float(blur), thrust: Float(thrust), loud: min(1, loud), width: Float(target.width), height: Float(target.height))
        let size = MemoryLayout<Scene>.stride
        encoder.setVertexBytes(&scene, length: size, index: 0)
        encoder.setFragmentBytes(&scene, length: size, index: 0)

        encoder.setDepthStencilState(open)
        encoder.setRenderPipelineState(sky)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encoder.setDepthStencilState(solid)
        encoder.setRenderPipelineState(ship)
        encoder.setVertexBuffer(corners, offset: 0, index: 1)
        encoder.setFragmentBytes(&eye, length: 16, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: cornerCount)

        encoder.setRenderPipelineState(ground)
        encoder.setVertexBytes(course.rows, length: MemoryLayout<Row>.stride * course.rows.count, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Self.rows * Self.columns * 6)

        encoder.setDepthStencilState(open)
        encoder.setRenderPipelineState(flames)
        encoder.setVertexBytes(nozzles, length: 16 * nozzles.count, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: nozzles.count)
    }

    private func buffers(_ width: Int, _ height: Int) -> (colour: any MTLTexture, depth: any MTLTexture)? {
        if let buffers, buffers.colour.width == width, buffers.colour.height == height { return buffers }
        func texture(_ format: MTLPixelFormat) -> (any MTLTexture)? {
            let description = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false)
            description.textureType = .type2DMultisample
            description.sampleCount = Self.samples
            description.usage = .renderTarget
            // Apple's graphics processors keep it only while they draw.
            description.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
            return device.makeTexture(descriptor: description)
        }
        buffers = nil
        if let colour = texture(Self.format), let depth = texture(Self.depth) { buffers = (colour, depth) }
        return buffers
    }

    // MARK: - Where everything is

    /// The rows around the ship, seen along the valley where the ship is, and how much it turns there.
    private func course(_ row: Double) -> (rows: [Row], slope: Float, turn: Float) {
        let whole = Int(row), part = Float(row - row.rounded(.down))
        let (here, next) = (land[whole].heading, land[whole + 1].heading)
        let slope = here + (next - here) * part
        // From the ship to each row, forwards and backwards.
        var sides = [Float](repeating: 0, count: Self.rows + 1)
        sides[Self.behind] = -part * (here + slope) / 2
        sides[Self.behind + 1] = (1 - part) * (slope + next) / 2
        func half(_ index: Int) -> Float { land[whole - Self.behind + index].heading / 2 }
        for index in Self.behind + 2...Self.rows { sides[index] = sides[index - 1] + half(index - 1) + half(index) }
        for index in (0..<Self.behind).reversed() { sides[index] = sides[index + 1] - half(index + 1) - half(index) }
        let rows = sides.indices.map { index in
            let row = land[whole - Self.behind + index]
            let ahead = Float(index - Self.behind) - part
            return Row(
                walls: SIMD4(row.walls.x, row.walls.y, (sides[index] - slope * ahead) * FlightLand.length, 0),
                shape: SIMD4(row.shape, 0))
        }
        let turn = (next - land[whole - 1].heading) * (1 - part) + (land[whole + 2].heading - here) * part
        return (rows, slope, turn / 2)
    }

    private func scene(
        _ row: Double, _ course: (rows: [Row], slope: Float, turn: Float), blur: Float, thrust: Float, loud: Float, width: Float, height: Float
    ) -> (Scene, eye: SIMD4<Float>) {
        let local = row.truncatingRemainder(dividingBy: Double(Self.period))
        // The ship leans into the bends, and floats a little from side to side.
        let turn = 2 * Double.pi / Double(Self.period)
        let sway = Float(sin(local * turn * 14)), lift = Float(sin(local * turn * 23))
        let lean = tanh(-course.turn * 70 - Float(cos(local * turn * 14)) * 0.08) * 0.35
        let middle = SIMD3<Float>(sway * 0.7, 2.9 + lift * 0.25, 0)
        let ship = Self.move(middle) * Self.turn(z: lean) * Self.turn(x: 0.04 * lift)

        let eye = SIMD3<Float>(sway * 0.35, Self.height, -8)
        let (pitch, zoom) = (Float(0.13), Float(1.4))
        let (near, far) = (Float(0.3), Float(900))
        // Half the picture, where the shortest side is 1.
        let size = min(width, height)
        let view = SIMD2(width, height) / size
        let lens = simd_float4x4(rows: [
            SIMD4(zoom / view.x, 0, 0, 0), SIMD4(0, zoom / view.y, 0, 0),
            SIMD4(0, 0, far / (far - near), -near * far / (far - near)), SIMD4(0, 0, 1, 0),
        ])
        let camera = lens * Self.turn(x: pitch) * Self.move(-eye)
        return (
            Scene(
                camera: camera, ship: ship,
                place: SIMD4(Float(local - local.rounded(.down)), Float(local.rounded(.down)), thrust, loud),
                course: SIMD4(blur, course.slope, zoom * tan(pitch - 2 * Self.height / 140), size),
                view: SIMD4(view.x, view.y, 0, 0)),
            SIMD4(eye, 1)
        )
    }
    private static func move(_ by: SIMD3<Float>) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(by, 1)
        return matrix
    }
    private static func turn(x angle: Float) -> simd_float4x4 {
        let (c, s) = (cos(angle), sin(angle))
        return simd_float4x4(rows: [SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1)])
    }
    private static func turn(z angle: Float) -> simd_float4x4 {
        let (c, s) = (cos(angle), sin(angle))
        return simd_float4x4(rows: [SIMD4(c, -s, 0, 0), SIMD4(s, c, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)])
    }

    // MARK: - A single picture

    /// For tests.
    func pixels(size: Int, row: Double, thrust: Double = 1, blur: Double = 0) -> [UInt8]? {
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.format, width: size, height: size, mipmapped: false)
        description.usage = .renderTarget
        description.storageMode = .shared
        guard let target = device.makeTexture(descriptor: description), let commands = queue.makeCommandBuffer()
        else { return nil }
        draw(to: target, row: row, thrust: thrust, blur: blur, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        seconds = commands.gpuEndTime - commands.gpuStartTime
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        target.getBytes(&pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return pixels
    }
    /// How long the last single picture took the graphics processor.
    private(set) var seconds = 0.0
}
