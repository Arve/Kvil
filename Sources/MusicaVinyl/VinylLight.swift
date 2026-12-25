import Foundation

/// Where the spotlight comes from, chosen by pointing at the record (VIN-012). The direction is the
/// one pointed at. The further out, the lower the light. That is an indication of the wanted look and
/// not a real position.
public struct VinylLight: Equatable, Sendable, Codable {
    /// From the centre of the record, where its edge is at 1. Up is positive.
    public private(set) var x: Double
    public private(set) var y: Double

    public static let standard = VinylLight(x: 0.5, y: 0.5)

    public init(x: Double, y: Double) {
        let distance = (x * x + y * y).squareRoot()
        guard distance.isFinite, distance > 0 else {
            (self.x, self.y) = (0, 0)
            return
        }
        let scale = min(1, 1 / distance)
        (self.x, self.y) = (x * scale, y * scale)
    }

    /// Radians, counted from the right and against the clock.
    var angle: Double { x == 0 && y == 0 ? .pi / 4 : atan2(y, x) }

    /// Radians above the record. Never straight above or quite flat, where the grooves would vanish.
    var elevation: Double {
        let distance = (x * x + y * y).squareRoot()
        // The label is one third of the way. Beyond it, most room is given to low light, where a
        // small change shows most.
        let place = min(1, max(0, (distance - 0.2) / 0.8))
        return (70 - 60 * pow(place, 0.6)) * .pi / 180
    }
}
