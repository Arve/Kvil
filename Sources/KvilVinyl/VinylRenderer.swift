import CoreGraphics
import Foundation
import Metal
import MetalKit

/// Everything about one side that does not change while it plays.
public struct VinylSide: Sendable {
    let grooves: VinylGrooves
    let label: CGImage?

    /// Takes a moment for a long side. Not for the main thread.
    public init(_ tracks: [VinylTrack], speed: Double, level: VinylLevel = .unchanged, label: VinylLabel) {
        grooves = VinylGrooves(tracks, speed: speed, level: level)
        self.label = label.image(size: 1024)
    }
}

/// Draws a record from straight above (VIN-001, VIN-002). The picture is square and the record touches
/// its sides.
/// Used from one thread at a time.
public final class VinylRenderer: @unchecked Sendable {
    public static let format = MTLPixelFormat.bgra8Unorm_srgb
    private struct Scene {
        var size: SIMD2<Float>
        var lightAngle: SIMD2<Float>
        var rotation: Float
        var blur: Float
        var rows: Float
        var scale: Float
    }
    public let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private var surface: (profile: any MTLTexture, levels: any MTLTexture, label: any MTLTexture, rows: Int)?

    /// Nil on a Mac without Metal.
    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: VinylShader.source, options: nil)
        else { return nil }
        let description = MTLRenderPipelineDescriptor()
        description.vertexFunction = library.makeFunction(name: "vinylCorner")
        description.fragmentFunction = library.makeFunction(name: "vinylSurface")
        description.colorAttachments[0].pixelFormat = Self.format
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: description) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
    }

    public func show(_ side: VinylSide) {
        let grooves = side.grooves
        guard
            let profile = texture(.rgba32Float, VinylGrooves.radii, 1, grooves.profile),
            let levels = texture(.rg8Unorm, VinylGrooves.columns + 1, grooves.rows, grooves.levels),
            let image = side.label,
            let label = try? MTKTextureLoader(device: device).newTexture(
                cgImage: image, options: [.SRGB: true, .generateMipmaps: true])
        else {
            surface = nil
            return
        }
        surface = (profile, levels, label, grooves.rows)
    }

    private func texture<T>(_ format: MTLPixelFormat, _ width: Int, _ height: Int, _ data: [T]) -> (any MTLTexture)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        description.usage = .shaderRead
        let texture = device.makeTexture(descriptor: description)
        data.withUnsafeBytes {
            texture?.replace(
                region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!,
                bytesPerRow: $0.count / height)
        }
        return texture
    }

    /// - Parameters:
    ///   - turns: How far the record has turned, with the clock.
    ///   - blur: How far it turns while this picture is shown.
    func draw(
        to target: any MTLTexture, turns: Double, blur: Double, light: VinylLight,
        in commands: any MTLCommandBuffer
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }
        guard let surface else { return }
        let size = Float(min(target.width, target.height))
        var scene = Scene(
            size: [Float(target.width), Float(target.height)],
            lightAngle: [Float(light.angle), Float(light.elevation)],
            rotation: Float(-(turns - turns.rounded(.down)) * 2 * .pi), blur: Float(abs(blur)),
            rows: Float(surface.rows), scale: VinylGrooves.edge * 2 / (size - 2))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentTexture(surface.profile, index: 0)
        encoder.setFragmentTexture(surface.levels, index: 1)
        encoder.setFragmentTexture(surface.label, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// A single picture.
    public func image(size: Int, turns: Double = 0, blur: Double = 0, light: VinylLight = .standard) -> CGImage? {
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.format, width: size, height: size, mipmapped: false)
        description.usage = .renderTarget
        description.storageMode = .shared
        guard let target = device.makeTexture(descriptor: description),
            let commands = queue.makeCommandBuffer()
        else { return nil }
        draw(to: target, turns: turns, blur: blur, light: light, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        seconds = commands.gpuEndTime - commands.gpuStartTime
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        target.getBytes(
            &pixels, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let layout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }
    /// How long the last single picture took the graphics processor.
    private(set) var seconds = 0.0
}
