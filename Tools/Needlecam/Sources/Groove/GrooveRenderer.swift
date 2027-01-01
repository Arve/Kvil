import Foundation
import Metal
import simd

/// What the user can change.
public struct Ride: Equatable, Sendable {
    /// Points are halved this many times.
    public var step: Int
    /// Over the bottom of the groove. 1 is its depth, so the surface of the record.
    public var height: Double
    /// The whole angle from side to side, in degrees.
    public var field: Double
    /// Degrees. Up is more than 0.
    public var tilt: Double
    public init(step: Int = 8, height: Double = 0.6, field: Double = 90, tilt: Double = 0) {
        self.step = min(GrooveSound.steps, max(0, step))
        self.height = height.isFinite ? min(4, max(0.05, height)) : 0.6
        self.field = field.isFinite ? min(160, max(10, field)) : 90
        self.tilt = tilt.isFinite ? min(89, max(-89, tilt)) : 0
    }
}

public final class GrooveRenderer: @unchecked Sendable {  // Never changed after it is made.
    private struct Scene {
        var see: simd_float4x4
        var right, up, ahead, camera, rows: SIMD4<Float>
        var sound: SIMD4<Int32>
    }
    private struct Turn { var first: Int32, part: Float, side: Float, grain: Int32 }

    public static let format = MTLPixelFormat.bgra8Unorm_srgb
    /// A turn of the record at 33⅓ rpm, in seconds.
    static let turn = 1.8
    /// How far a full level moves a wall, before it is rounded off, and the most it can move.
    static let swing = 1.6, most = 0.42
    /// Between two points. This is right for a sample at 44.1 kHz at the outer edge: 0.5 m/s in a groove of 0.05 mm.
    static let spacing = 0.23
    private static let behind = 6.0, points = 420, between = 4, samples = 4
    private static let rows = points * between

    public let device: any MTLDevice
    public let queue: any MTLCommandQueue
    private let surface, sky: any MTLRenderPipelineState
    private let near, always: any MTLDepthStencilState
    private let indices: any MTLBuffer

    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        var list: [UInt32] = []
        list.reserveCapacity(Self.rows * 24)
        for row in 0..<UInt32(Self.rows) {
            for part in stride(from: UInt32(0), to: 8, by: 2) {
                let a = row * 8 + part
                list += [a, a + 1, a + 8, a + 1, a + 9, a + 8]
            }
        }
        guard let indices = device.makeBuffer(bytes: list, length: list.count * 4, options: .storageModeShared) else { return nil }
        func depth(_ compare: MTLCompareFunction, _ writes: Bool) -> (any MTLDepthStencilState)? {
            let description = MTLDepthStencilDescriptor()
            (description.depthCompareFunction, description.isDepthWriteEnabled) = (compare, writes)
            return device.makeDepthStencilState(descriptor: description)
        }
        guard let near = depth(.less, true), let always = depth(.always, false) else { return nil }
        do {
            let library = try device.makeLibrary(source: GrooveShader.source, options: nil)
            func pipeline(_ name: String) throws -> any MTLRenderPipelineState {
                let description = MTLRenderPipelineDescriptor()
                description.vertexFunction = library.makeFunction(name: name + "Corner")
                description.fragmentFunction = library.makeFunction(name: name + "Surface")
                description.colorAttachments[0].pixelFormat = Self.format
                description.depthAttachmentPixelFormat = .depth32Float
                description.rasterSampleCount = Self.samples
                return try device.makeRenderPipelineState(descriptor: description)
            }
            (surface, sky) = (try pipeline("groove"), try pipeline("sky"))
        } catch {
            print(error)
            return nil
        }
        (self.device, self.queue, self.near, self.always, self.indices) = (device, queue, near, always, indices)
    }

    /// Where the camera is, across and up, and where the groove goes ahead of it.
    static func camera(_ sound: GrooveSound, _ ride: Ride, seconds: Double) -> (x: Double, y: Double, turned: Double) {
        let now = sound.place(seconds, step: ride.step)
        func middle(_ place: Double) -> (x: Double, deep: Double) {
            let walls = sound.walls(place, step: ride.step)
            return ((walls.x + walls.y) / 2, 0.5 + (walls.y - walls.x) / 2)
        }
        // Like a needle, it follows the bottom of the groove.
        let here = middle(now)
        let aims = (4...16).map { middle(now + Double($0)).x }
        let side = aims.reduce(0, +) / Double(aims.count) - here.x
        return (here.x, -here.deep * (1 - ride.height), atan2(side, 10 * spacing))
    }

    public func draw(
        _ sound: GrooveSound, ride: Ride, seconds: Double, to target: any MTLTexture, many: any MTLTexture,
        depth: any MTLTexture, in commands: any MTLCommandBuffer
    ) {
        let pass = MTLRenderPassDescriptor()
        let colour = pass.colorAttachments[0]!
        (colour.texture, colour.resolveTexture) = (many, target)
        (colour.loadAction, colour.storeAction) = (.dontCare, .multisampleResolve)
        pass.depthAttachment.texture = depth
        (pass.depthAttachment.loadAction, pass.depthAttachment.storeAction, pass.depthAttachment.clearDepth) = (.clear, .dontCare, 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }

        let longest = Double(sound.levels[0].count) / sound.rate
        let seconds = seconds.isFinite ? min(longest, max(0, seconds)) : 0
        let level = sound.levels[ride.step]
        let (x, y, turned) = Self.camera(sound, ride, seconds: seconds)
        let tilt = ride.tilt * .pi / 180
        let ahead = SIMD3(sin(turned) * cos(tilt), sin(tilt), cos(turned) * cos(tilt))
        let right = SIMD3(cos(turned), 0, -sin(turned))
        let up = SIMD3(-sin(turned) * sin(tilt), cos(tilt), -cos(turned) * sin(tilt))
        let across = tan(ride.field * .pi / 360), high = across * Double(target.height) / Double(max(1, target.width))
        let place = SIMD3(x, y, 0), first = 0.02, last = 400.0
        func row(_ v: SIMD3<Double>, _ scale: Double) -> SIMD4<Float> {
            SIMD4(Float(v.x * scale), Float(v.y * scale), Float(v.z * scale), Float(-simd_dot(v, place) * scale))
        }
        let k = last / (last - first)
        var far = row(ahead, k)
        far.w -= Float(k * first)
        func wide(_ v: SIMD3<Double>, _ w: Double) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(w)) }
        var scene = Scene(
            see: simd_float4x4(rows: [row(right, 1 / across), row(up, 1 / high), far, row(ahead, 1)]),
            right: wide(right, across), up: wide(up, high), ahead: wide(ahead, 0),
            camera: wide(place, 26),
            rows: [Float(-Self.behind), 1 / Float(Self.between), Float(Self.spacing), Float(Self.swing * level.boost)],
            sound: [Int32(level.start), Int32(level.count), 0, 0])
        // The turns beside this one are seen from over the surface. Without them nothing is missing from below.
        let turns = (y > -0.02 ? Array(-5...5) : [0]).map { turn -> Turn in
            let at = sound.place(seconds - Double(turn) * Self.turn, step: ride.step), whole = at.rounded(.down)
            return Turn(first: Int32(whole), part: Float(at - whole), side: Float(turn) * 2.4, grain: Int32(Int(whole) & 0xfff))
        }
        encoder.setRenderPipelineState(sky)
        encoder.setDepthStencilState(always)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.setRenderPipelineState(surface)
        encoder.setDepthStencilState(near)
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setVertexBuffer(sound.buffer, offset: 0, index: 1)
        encoder.setVertexBytes(turns, length: MemoryLayout<Turn>.stride * turns.count, index: 2)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: Self.rows * 24, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0,
            instanceCount: turns.count)
    }

    /// Only used while a picture is drawn, so they take no memory of their own.
    public func helpers(_ width: Int, _ height: Int) -> (many: any MTLTexture, depth: any MTLTexture)? {
        func make(_ format: MTLPixelFormat) -> (any MTLTexture)? {
            let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            (description.textureType, description.sampleCount) = (.type2DMultisample, Self.samples)
            (description.usage, description.storageMode) = (.renderTarget, .memoryless)
            return device.makeTexture(descriptor: description)
        }
        guard let many = make(Self.format), let depth = make(.depth32Float) else { return nil }
        return (many, depth)
    }

    /// For checks without a screen: blue, green, red and alpha.
    public func pixels(_ sound: GrooveSound, ride: Ride, seconds: Double, width: Int, height: Int) -> (pixels: [UInt8], time: Double)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        (description.usage, description.storageMode) = (.renderTarget, .shared)
        guard let target = device.makeTexture(descriptor: description), let (many, depth) = helpers(width, height),
            let commands = queue.makeCommandBuffer()
        else { return nil }
        draw(sound, ride: ride, seconds: seconds, to: target, many: many, depth: depth, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return (pixels, commands.gpuEndTime - commands.gpuStartTime)
    }
}
