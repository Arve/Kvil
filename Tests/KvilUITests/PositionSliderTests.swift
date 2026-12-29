import AppKit
import SwiftUI
import Testing

@testable import KvilPlayback
@testable import KvilUI

/// Says where the music is, and notes where it is asked to go. No sound.
private final class StillSink: OutputSink, @unchecked Sendable {
    let capabilities = SinkCapabilities(
        decodesLocally: true, appliesGain: true, switchesSampleRate: true)
    let events = AsyncStream<SinkEvent> { _ in }
    // Only used on the main thread.
    var clock: SinkClock?
    var seeks: [Double] = []

    func place(_ seconds: Double) { clock?.seconds = seconds }
    func start(run: Int, items: [SinkItem], settings: SinkSettings) {
        clock = SinkClock(run: run, position: items[0].position, seconds: 0, limit: 1000, since: nil)
    }
    func seek(run: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings) {
        seeks.append(seconds)
        clock = SinkClock(
            run: run, position: items[0].position, seconds: seconds, limit: 1000, since: nil)
    }
    func append(run: Int, items: [SinkItem]) {}
    func change(_ settings: SinkSettings) {}
    func setGain(_ gain: Float) {}
    func pause() {}
    func resume() {}
    func stop() {}
}

private struct NoDevices: AudioDeviceSource {
    func outputs() -> [AudioOutput] { [AudioOutput(id: "a", name: "A")] }
    func defaultOutputID() -> String? { "a" }
    func changes() -> AsyncStream<Void> { AsyncStream { _ in } }
}

@MainActor
struct PositionSliderTests {
    private let sink = StillSink()
    private let player: Player
    private let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless,
        backing: .buffered, defer: true)

    init() throws {
        let name = "PositionSliderTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        player = Player(sink: sink, devices: NoDevices(), defaults: defaults)
        let tracks = (1...2).map {
            PlayableTrack(
                id: $0, url: URL(filePath: "/none/\($0)"), title: "T\($0)", duration: 100)
        }
        player.play(PlayableAlbum(id: 1, title: "A", tracks: tracks))
    }

    private func control(isLarge: Bool) -> PositionControl {
        let control = PositionControl(
            player: player, isLarge: isLarge,
            values: .init(
                track: 1, duration: 100, canSeek: player.canSeek, isPlaying: true, jumps: 0))
        control.frame = CGRect(x: 0, y: 0, width: 200, height: control.height)
        window.contentView?.addSubview(control)
        control.layoutSubtreeIfNeeded()
        return control
    }

    private func mouse(_ type: NSEvent.EventType, _ x: Double) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: 5), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
    }

    @Test("The position moves without laying out the window", arguments: [false, true])
    func noLayout(isLarge: Bool) throws {
        final class Counter { var count = 0 }
        struct Counting: Layout {
            let counter: Counter
            func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
                proposal.replacingUnspecifiedDimensions()
            }
            func placeSubviews(
                in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
            ) {
                counter.count += 1
                for view in subviews { view.place(at: bounds.origin, proposal: proposal) }
            }
        }
        let counter = Counter()
        let host = NSHostingView(
            rootView: Counting(counter: counter) { PositionSlider(player: player, isLarge: isLarge) })
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> PositionControl? {
            view as? PositionControl ?? view.subviews.lazy.compactMap(find).first
        }
        let control = try #require(find(host))
        let before = counter.count
        #expect(before > 0)
        for seconds in [10.0, 20, 30] {
            sink.place(seconds)
            control.show()
            #expect(control.seconds == seconds)
            #expect(!host.needsLayout && !control.needsLayout)
            host.layoutSubtreeIfNeeded()
        }
        #expect(counter.count == before)
        control.stop()
    }

    @Test("The thin line is as long as the part that has been played")
    func line() {
        let control = control(isLarge: false)
        sink.place(25)
        control.show()
        #expect(abs(control.fill.frame.width - 50) < 0.01)
        control.stop()
    }

    @Test("PLAY-001: the music moves when the user lets go of the line")
    func dragging() throws {
        let control = control(isLarge: false)
        control.mouseDown(with: try mouse(.leftMouseDown, 20))
        control.mouseDragged(with: try mouse(.leftMouseDragged, 100))
        #expect(control.seconds == 50 && sink.seeks.isEmpty)
        control.mouseDragged(with: try mouse(.leftMouseDragged, 900))
        #expect(control.seconds == 100)
        control.mouseDragged(with: try mouse(.leftMouseDragged, 60))
        control.mouseUp(with: try mouse(.leftMouseUp, 60))
        #expect(sink.seeks == [30] && control.drag == nil)
        control.stop()
    }

    @Test("Letting go after another track has started moves nothing")
    func trackChanges() throws {
        let control = control(isLarge: false)
        control.mouseDown(with: try mouse(.leftMouseDown, 20))
        player.next()
        control.mouseUp(with: try mouse(.leftMouseUp, 20))
        #expect(sink.seeks.isEmpty && control.drag == nil)
        control.stop()
    }

    @Test("PLAY-007: without seeking, the line stays but does not react")
    func noSeeking() throws {
        player.setAllowsSeeking(false)
        let control = control(isLarge: false)
        control.mouseDown(with: try mouse(.leftMouseDown, 100))
        control.mouseUp(with: try mouse(.leftMouseUp, 100))
        #expect(!control.accessibilityPerformIncrement())
        #expect(sink.seeks.isEmpty)
        control.stop()
    }

    @Test("UI-039: the position slider and the volume have no colour", arguments: [NSAppearance.Name.aqua, .darkAqua])
    func monochrome(appearance: NSAppearance.Name) throws {
        let control = control(isLarge: true)
        let slider = try #require(control.subviews.first as? NSSlider)
        #expect(slider.trackFillColor == SliderColor.native)
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            #expect(SliderColor.native.usingColorSpace(.sRGB)?.saturationComponent == 0)
        }
        control.stop()
    }

    @Test("VoiceOver can read and move the line")
    func accessibility() {
        let control = control(isLarge: false)
        sink.place(25)
        #expect(control.accessibilityValue() as? String == "0:25")
        #expect(control.accessibilityPerformIncrement())
        #expect(sink.seeks == [35])
        control.stop()
    }

    @Test("PLAY-001, UI-039: the large slider moves with the music, seeks, and shows both times")
    func large() throws {
        let control = control(isLarge: true)
        let slider = try #require(control.subviews.first as? NSSlider)
        sink.place(25)
        control.show()
        #expect(slider.doubleValue == 25 && slider.maxValue == 100 && slider.isEnabled)
        // What the keyboard and VoiceOver do.
        slider.doubleValue = 60
        #expect(slider.sendAction(slider.action, to: slider.target))
        #expect(sink.seeks == [60])
        // The line is for the small one, so mice and VoiceOver go to the slider.
        #expect(!control.isAccessibilityElement() && !control.accessibilityPerformDecrement())
        #expect(control.accessibilityRole() == .group && control.accessibilityLabel() == nil)
        #expect(control.accessibilityValue() == nil && control.drag == nil && !control.mouseDownCanMoveWindow)

        func picture() throws -> Data {
            let bitmap = try #require(control.bitmapImageRepForCachingDisplay(in: control.bounds))
            control.cacheDisplay(in: control.bounds, to: bitmap)
            return try #require(bitmap.tiffRepresentation)
        }
        let before = try picture()
        sink.place(95)
        control.show()
        #expect(try picture() != before)
        control.values.canSeek = false
        #expect(!slider.isEnabled)
        control.stop()
    }

    @Test("VoiceOver moves the line back too, and never past the start")
    func backwards() {
        let control = control(isLarge: false)
        #expect(control.accessibilityRole() == .slider && control.accessibilityLabel() == "Position")
        sink.place(25)
        #expect(control.accessibilityPerformDecrement() && sink.seeks == [15])
        sink.place(4)
        #expect(control.accessibilityPerformDecrement() && sink.seeks == [15, 0])
        control.stop()
    }
}
