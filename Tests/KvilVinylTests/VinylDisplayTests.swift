import AppKit
import Testing

@testable import KvilVinyl

/// The view alone. It is in no window, so nothing is put on the screen.
@MainActor
struct VinylDisplayTests {
    @Test("VIN-004, VIN-012: a still record rests, and wakes when it turns or the light moves")
    func resting() async throws {
        let renderer = try #require(VinylRenderer())
        let label = VinylLabel(title: "A", artist: "B", upper: .init(0.9, 0.9, 0.9), lower: .init(0.8, 0.8, 0.8))
        renderer.show(VinylSide([VinylGroovesTests.track(20, 200)], speed: 45, label: label))
        let display = VinylDisplay(renderer: renderer, turnsPerMinute: 45, light: VinylLight(x: 0, y: 0))
        display.autoResizeDrawable = false
        display.drawableSize = CGSize(width: 64, height: 64)
        #expect(display.isPaused && display.hitTest(.zero) == nil)
        display.draw(in: display)
        #expect(display.isPaused, "Drawing a still record does not start it")

        /// Draws like the screen would, until the record rests.
        func rests(within pictures: Int) async throws -> Bool {
            for _ in 0..<pictures {
                display.draw(in: display)
                if display.isPaused { return true }
                try await Task.sleep(for: .milliseconds(16))
            }
            return false
        }
        display.light = VinylLight(x: 0.5, y: 0.5)
        #expect(!display.isPaused)
        #expect(try await rests(within: 300), "The light has arrived")

        display.isTurning = true
        #expect(try await !rests(within: 20))
        display.isTurning = false
        #expect(!display.isPaused, "It slows down first")
        #expect(try await rests(within: 600))

        display.needsDisplay = false
        let other = try #require(VinylRenderer())
        display.renderer = other
        #expect(display.renderer === other && display.isPaused)
    }
}
