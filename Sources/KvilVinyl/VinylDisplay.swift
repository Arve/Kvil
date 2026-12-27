import MetalKit

/// The turning record on screen.
@MainActor
public final class VinylDisplay: MTKView, MTKViewDelegate {
    private static let pictures = 60
    /// Another side takes over at the same angle and speed.
    public var renderer: VinylRenderer {
        didSet { if renderer !== oldValue { needsDisplay = true } }
    }
    /// Turns each second.
    private let fullSpeed: Double
    private var turns = 0.0
    private var speed = 0.0
    private var last: CFTimeInterval?
    /// The light glides to where the user wants it.
    private var shownLight: VinylLight

    /// The record speeds up and slows down like a heavy platter.
    public var isTurning = false {
        didSet { if isTurning != oldValue { wake() } }
    }
    public var light: VinylLight {
        didSet { if light != oldValue { wake() } }
    }

    public init(renderer: VinylRenderer, turnsPerMinute: Double, light: VinylLight) {
        self.renderer = renderer
        fullSpeed = turnsPerMinute / 60
        self.light = light
        shownLight = light
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = VinylRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer?.isOpaque = false
        preferredFramesPerSecond = Self.pictures
        delegate = self
        rest()
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    /// Clicks belong to the view around it.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func wake() {
        guard isPaused else { return }
        last = nil
        enableSetNeedsDisplay = false
        isPaused = false
    }
    /// Draws only when asked to, so that a still record costs nothing.
    private func rest() {
        isPaused = true
        enableSetNeedsDisplay = true
        needsDisplay = true
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDisplay = true }

    public func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let time = min(0.1, last.map { now - $0 } ?? 0)
        last = now
        advance(time)
        guard window?.occlusionState.contains(.visible) != false, drawableSize.width >= 1,
            let drawable = currentDrawable, let commands = renderer.queue.makeCommandBuffer()
        else { return }
        renderer.draw(
            to: drawable.texture, turns: turns, blur: speed / Double(Self.pictures), light: shownLight,
            in: commands)
        commands.present(drawable)
        commands.commit()
    }

    private func advance(_ time: Double) {
        guard !isPaused else { return }
        let wanted = isTurning ? fullSpeed : 0
        speed += (wanted - speed) * (1 - exp(-time / 0.45))
        if abs(speed - wanted) < fullSpeed * 0.004 { speed = wanted }
        turns = (turns + speed * time).truncatingRemainder(dividingBy: 1)
        let part = 1 - exp(-time / 0.07)
        let (x, y) = (light.x - shownLight.x, light.y - shownLight.y)
        shownLight = abs(x) + abs(y) < 0.002
            ? light : VinylLight(x: shownLight.x + x * part, y: shownLight.y + y * part)
        if speed == 0, wanted == 0, shownLight == light { rest() }
    }
}
