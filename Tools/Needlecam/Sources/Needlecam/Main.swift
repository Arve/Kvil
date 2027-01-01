import ABTest
import AppKit
import Groove
import MetalKit
import SwiftUI
import os

struct Song: Decodable, Sendable {
    var path, title, artist: String
    var gain: Double
}
/// The app is in the folder of the test.
let folder = Bundle.main.bundleURL.deletingLastPathComponent()
func songs() throws -> [Song] {
    try JSONDecoder().decode([Song].self, from: Data(contentsOf: folder.appending(path: "Data/playlist.json")))
}
let parameters = [
    Parameter(
        "step", group: "Sound", name: "Downsampling",
        help: "How many samples become one point of the groove. 1:1 is every sample at true speed. Each step halves the detail and the speed.",
        range: 0...Double(GrooveSound.steps), start: 8, isHalving: true),
    Parameter(
        "height", group: "Camera", name: "Camera height",
        help: "Over the bottom of the groove. 1 is the surface of the record.", range: 0.05...2, start: 0.6),
    Parameter("field", group: "Camera", name: "Field of view", help: "From side to side.", range: 30...150, start: 90, unit: "°"),
    Parameter("tilt", group: "Camera", name: "Look up or down", help: "Up is more than 0.", range: -80...80, start: 0, unit: "°"),
]
extension Ride {
    init(_ values: [String: Double]) {
        func value(_ id: String) -> Double { values[id] ?? parameters.first { $0.id == id }?.start ?? 0 }
        self.init(step: Int(value("step").rounded()), height: value("height"), field: value("field"), tilt: value("tilt"))
    }
}

/// How the window kept up, for `--measure`.
struct Measured: Sendable { var graphics: [Double] = [], shown: [Double] = [], skipped = 0, surfaces: Set<Int> = [] }
let measured = OSAllocatedUnfairLock(initialState: Measured())

final class RideView: MTKView, TunedView {
    private static let most = 1920.0
    private let renderer: GrooveRenderer
    private let sound: GrooveSound
    private var ride = Ride()
    private var seconds = 0.0
    private var drawn: (seconds: Double, ride: Ride, size: CGSize)?
    private var helpers: (many: any MTLTexture, depth: any MTLTexture)?
    /// Pictures that the graphics processor has not finished.
    private let waiting = OSAllocatedUnfairLock(initialState: 0)

    init(_ renderer: GrooveRenderer, _ sound: GrooveSound) {
        (self.renderer, self.sound) = (renderer, sound)
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = GrooveRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        (isPaused, enableSetNeedsDisplay, autoResizeDrawable) = (true, false, false)
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    func tune(_ values: [String: Double]) { ride = Ride(values) }
    func show(_ moment: Moment) {
        seconds = moment.seconds
        // Only inside the view's own drawing is there a new surface each time.
        draw()
    }
    override func draw(_ area: NSRect) {
        let scale = min(window?.backingScaleFactor ?? 1, Self.most / max(1, bounds.width))
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard size.width >= 1, size.height >= 1 else { return }
        if let drawn, drawn == (seconds, ride, size) { return }
        // If the graphics processor is behind, this picture is left out. Waiting would stop the whole app.
        guard waiting.withLock({ $0 < 2 }) else { return measured.withLock { $0.skipped += 1 } }
        if drawableSize != size || helpers == nil {
            drawableSize = size
            helpers = renderer.helpers(Int(size.width), Int(size.height))
        }
        guard let helpers, let drawable = currentDrawable, let commands = renderer.queue.makeCommandBuffer() else { return }
        renderer.draw(
            sound, ride: ride, seconds: seconds, to: drawable.texture, many: helpers.many, depth: helpers.depth, in: commands)
        waiting.withLock { $0 += 1 }
        let surface = drawable.drawableID
        measured.withLock { if $0.surfaces.count < 10_000 { $0.surfaces.insert(surface) } }
        commands.addCompletedHandler { [waiting] done in
            waiting.withLock { $0 -= 1 }
            let time = done.gpuEndTime - done.gpuStartTime
            measured.withLock { if $0.graphics.count < 10_000 { $0.graphics.append(time) } }
        }
        drawable.addPresentedHandler { shown in
            let time = shown.presentedTime
            measured.withLock { if $0.shown.count < 10_000 { $0.shown.append(time) } }
        }
        commands.present(drawable)
        commands.commit()
        drawn = (seconds, ride, size)
    }
}

@MainActor var latest: (deck: Deck, view: RideView)?
@MainActor func rideTest(_ songs: [Song], results: URL) throws -> TuneView {
    guard let renderer = GrooveRenderer() else { throw CocoaError(.featureUnsupported) }
    return TuneView(
        title: "Needlecam", tuning: Tuning(test: "Needlecam: inside the groove", parameters: parameters, file: results),
        tracks: songs.map { "\($0.artist) – \($0.title)" }, shape: 16.0 / 9
    ) { index in
        let song = songs[index]
        let (deck, sound) = try await Task.detached {
            let deck = try Deck(URL(filePath: song.path), gain: song.gain)
            return (deck, GrooveSound(deck.sound, rate: deck.sampleRate, device: renderer.device))
        }.value
        guard let sound else { throw CocoaError(.fileReadCorruptFile) }
        let view = RideView(renderer, sound)
        latest = (deck, view)
        return (deck, view)
    }
}
@MainActor func window(_ results: URL) -> NSWindow {
    let view: AnyView
    do { view = AnyView(try rideTest(songs(), results: results)) } catch { view = AnyView(Text(error.localizedDescription).padding(40)) }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1600, height: 1000), styleMask: [.titled, .closable, .resizable, .miniaturizable],
        backing: .buffered, defer: false)
    window.title = "Needlecam Test"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    window.center()
    return window
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    private var main: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        main = window(folder.appending(path: "ride.json"))
        main?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

@main
struct Main {
    @MainActor static func main() throws {
        let arguments = CommandLine.arguments
        let out = arguments.count > 2 ? URL(filePath: arguments[2]) : folder
        switch arguments.count > 1 ? arguments[1] : "" {
        case "--pictures": return try pictures(out)
        case "--measure": return measure(out)
        case let other where other.hasPrefix("--"): return print("unknown:", other)
        default: break
        }
        let delegate = Delegate()
        NSApplication.shared.delegate = delegate
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.run()
    }

    /// The whole window with a real track. A timer takes the place of the sound output, so nothing is heard.
    @MainActor static func measure(_ out: URL) {
        NSApplication.shared.setActivationPolicy(.accessory)
        Deck.pretends = true
        let window = window(out.appending(path: "measure-\(UUID()).json"))
        window.level = .floating
        window.orderFrontRegardless()
        typealias Make = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
        func capture() -> CGImage? {
            symbol.flatMap { unsafeBitCast($0, to: Make.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() }
        }
        /// The middle of the picture, as the window really shows it.
        func middle() -> Data? {
            guard let all = capture() else { return nil }
            let part = CGRect(x: all.width / 4, y: all.height / 4, width: all.width / 4, height: all.height / 4)
            return all.cropping(to: part).flatMap { NSBitmapImageRep(cgImage: $0).tiffRepresentation }
        }
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        let limit = Date().addingTimeInterval(20)
        while latest == nil, Date() < limit { wait(0.05) }
        wait(1)
        guard let (deck, view) = latest else { return print("no track") }
        let visible = window.occlusionState.contains(.visible)
        print("visible:", visible, "screen:", window.screen?.frame.size ?? .zero, window.screen?.maximumFramesPerSecond ?? 0, "Hz")
        for (name, values) in [
            ("start", [:]), ("1:1", ["step": 0]), ("1:4096", ["step": 12]), ("over the record", ["height": 2, "tilt": -20]), ("half speed", [:]),
        ] as [(String, [String: Double])] {
            view.tune(values)
            deck.isHalfSpeed = name == "half speed"
            deck.jump(to: 40)
            deck.isPlaying = true
            wait(0.3)
            measured.withLock { $0 = Measured() }
            let from = deck.moment.seconds
            var seen: [Data] = []
            for _ in 0..<8 {
                wait(0.5)
                if let now = middle() { seen.append(now) }
            }
            let changes = zip(seen.dropFirst(), seen).count { $0 != $1 }
            let moved = deck.moment.seconds - from
            let got = measured.withLock { $0 }
            let times = got.shown.filter { $0 > 0 }.sorted(), gaps = zip(times.dropFirst(), times).map { $0 - $1 }.sorted()
            let graphics = got.graphics.sorted()
            func ms(_ value: Double?) -> String { value.map { String(format: "%.1f ms", $0 * 1000) } ?? "none" }
            print(
                name, "| moved", String(format: "%.2f s", moved), "| drawn", graphics.count / 4, "a second | on the screen", times.count / 4,
                "a second, worst gap", ms(gaps.last), "| graphics", ms(graphics.isEmpty ? nil : graphics[graphics.count / 2]), "worst",
                ms(graphics.last), "| left out", got.skipped, "| surfaces", got.surfaces.count, "| WINDOW CHANGED", changes, "of", max(0, seen.count - 1), "| size", view.drawableSize)
        }
        if let image = capture() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: out.appending(path: "ride-window.png"))
        }
    }

    /// Without a window or a sound.
    static func pictures(_ out: URL) throws {
        guard let renderer = GrooveRenderer() else { return print("no renderer") }
        let song = try songs()[5], deck = try Deck(URL(filePath: song.path), gain: song.gain)
        let began = ContinuousClock.now
        guard let sound = GrooveSound(deck.sound, rate: deck.sampleRate, device: renderer.device) else { return }
        print("points made in", ContinuousClock.now - began)
        let width = 800, height = 450
        let rides: [Ride] = [
            Ride(step: 0), Ride(step: 4), Ride(step: 8), Ride(step: 11), Ride(height: 0.25), Ride(height: 1.6, tilt: -15), Ride(field: 130), Ride(tilt: 40),
        ]
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width * 2, pixelsHigh: height * 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 8, bitsPerPixel: 32)!
        for (index, ride) in rides.enumerated() {
            guard let made = renderer.pixels(sound, ride: ride, seconds: deck.duration * 0.45, width: width, height: height) else { return print("failed") }
            for y in 0..<height {
                for x in 0..<width {
                    let from = (y * width + x) * 4, to = ((y + index / 2 * height) * width * 2 + x + index % 2 * width) * 4
                    for (c, d) in [(2, 0), (1, 1), (0, 2), (3, 3)] { image.bitmapData![to + d] = made.pixels[from + c] }
                }
            }
        }
        try image.representation(using: .png, properties: [:])!.write(to: out.appending(path: "ride.png"))
    }
}
