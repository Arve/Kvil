import Foundation
import Metal
import simd

/// Draws northern lights as seen by someone who lies on their back and looks north, just over the horizon
/// (VIS-005), in any shape of picture. The curtains are first drawn as seen from above, and then looked at from
/// the ground, so that folds behind each other add up.
/// Used from one thread at a time.
public final class AuroraRenderer: Scenery, @unchecked Sendable {
    private static let light = MTLPixelFormat.rgba16Float
    private static let above = (width: 1024, height: 320)
    private static let mostLight = 700_000.0

    private struct Scene {
        var size: SIMD4<Float>
        var light: SIMD4<Float>
        var shape: SIMD4<Float>
        var stars: SIMD4<Float>
    }
    public let device: any MTLDevice
    public let queue: any MTLCommandQueue
    let sky: AuroraSky
    /// Seconds. The stars follow the time of day, and not the music.
    private let clock: @Sendable () -> Double
    /// For one turn of the real sky.
    private static let day = 86_164.1
    private let curtains, lights, picture: any MTLRenderPipelineState
    private let map: any MTLTexture
    private var glow: (any MTLTexture)?

    /// Nil on a Mac without Metal. Takes a moment. Not for the main thread.
    public init?(
        _ sky: AuroraSky, clock: @escaping @Sendable () -> Double = { Date().timeIntervalSinceReferenceDate }
    ) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: AuroraShader.source, options: nil)
        else { return nil }
        func pipeline(_ name: String, _ format: MTLPixelFormat) -> (any MTLRenderPipelineState)? {
            let description = MTLRenderPipelineDescriptor()
            description.vertexFunction = library.makeFunction(name: "auroraCorner")
            description.fragmentFunction = library.makeFunction(name: name)
            description.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: description)
        }
        guard let curtains = pipeline("auroraCurtains", Self.light), let lights = pipeline("auroraLight", Self.light),
            let picture = pipeline("auroraPicture", FlightRenderer.format),
            let map = Self.texture(device, Self.above.width, Self.above.height)
        else { return nil }
        (self.device, self.queue, self.sky, self.clock, self.map) = (device, queue, sky, clock, map)
        (self.curtains, self.lights, self.picture) = (curtains, lights, picture)
    }

    private static func texture(_ device: any MTLDevice, _ width: Int, _ height: Int) -> (any MTLTexture)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: light, width: width, height: height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .private
        return device.makeTexture(descriptor: description)
    }

    public func row(track: Int, seconds: Double) -> Double { sky.place(track: track, seconds: seconds) }
    public func rate(at row: Double) -> Double { 1 }

    public func draw(
        to target: any MTLTexture, row: Double, thrust: Double, blur: Double, in commands: any MTLCommandBuffer
    ) {
        // The lights are soft, so half of the pixels each way are enough, or fewer in a large picture.
        let scale = min(0.5, (Self.mostLight / Double(target.width * target.height)).squareRoot())
        let (width, height) = (max(1, Int(Double(target.width) * scale)), max(1, Int(Double(target.height) * scale)))
        if glow?.width != width || glow?.height != height { glow = Self.texture(device, width, height) }
        guard let glow else { return }
        let now = sky.moment(row)
        var (pulses, part) = sky.past(row)
        let time = clock()
        // Against the clock, as in the north.
        let turn = -time.truncatingRemainder(dividingBy: Self.day) / Self.day * 2 * .pi
        let shortest = Float(min(target.width, target.height))
        var scene = Scene(
            size: SIMD4(
                Float(target.width), Float(target.height), Float(target.width) / shortest, Float(target.height) / shortest),
            light: SIMD4(now.level, now.red, now.drift, part), shape: SIMD4(now.shape, 0),
            // Twinkling starts again after a while, which nobody sees.
            stars: SIMD4(Float(time.truncatingRemainder(dividingBy: 1_000)), Float(cos(turn)), Float(sin(turn)), 0))
        func pass(_ target: any MTLTexture, _ pipeline: any MTLRenderPipelineState, from sources: [any MTLTexture]) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
            encoder.setFragmentBytes(&pulses, length: MemoryLayout<SIMD2<Float>>.stride * pulses.count, index: 1)
            for (index, source) in sources.enumerated() { encoder.setFragmentTexture(source, index: index) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        pass(map, curtains, from: [])
        pass(glow, lights, from: [map])
        pass(target, picture, from: [glow])
    }
}

extension Scenery {
    /// A single picture, and how long it took the graphics processor. For tests.
    func pixels(width: Int, height: Int, row: Double, thrust: Double = 1) -> (pixels: [UInt8], seconds: Double)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: FlightRenderer.format, width: width, height: height, mipmapped: false)
        description.usage = .renderTarget
        description.storageMode = .shared
        guard let target = device.makeTexture(descriptor: description), let commands = queue.makeCommandBuffer()
        else { return nil }
        draw(to: target, row: row, thrust: thrust, blur: 0, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return (pixels, commands.gpuEndTime - commands.gpuStartTime)
    }
}
