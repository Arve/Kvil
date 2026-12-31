import Metal

/// A picture that follows the music through a whole album, drawn by `FlightDisplay`.
public protocol Scenery: AnyObject, Sendable {
    var device: any MTLDevice { get }
    var queue: any MTLCommandQueue { get }
    /// The place in the picture that belongs to a moment in the music.
    func row(track: Int, seconds: Double) -> Double
    /// How far the place moves each second.
    func rate(at row: Double) -> Double
    /// - Parameters:
    ///   - row: Everything follows from it, so that a place that stands still is a still picture.
    ///   - thrust: From 0 to 1. How fast the place moves, compared with the usual.
    ///   - blur: How far the place moves while this picture is shown.
    func draw(to target: any MTLTexture, row: Double, thrust: Double, blur: Double, in commands: any MTLCommandBuffer)
}
