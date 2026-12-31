import MetalKit

/// A picture that follows the music, on screen.
@MainActor
public final class FlightDisplay: MTKView, MTKViewDelegate {
    /// Another album takes over where it is asked to be.
    public var renderer: any Scenery {
        didSet {
            guard renderer !== oldValue else { return }
            row = nil
            needsDisplay = true
        }
    }
    /// The row that is heard now, or nil while nobody knows.
    public var heard: () -> Double?
    /// The ship speeds up and slows down softly.
    public var isFlying = false {
        didSet { if isFlying != oldValue { wake() } }
    }
    private(set) var row: Double?
    /// Rows for each second.
    private(set) var speed = 0.0
    private var last: CFTimeInterval?

    public init(renderer: any Scenery, heard: @escaping () -> Double?) {
        self.renderer = renderer
        self.heard = heard
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = FlightRenderer.format
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = 60
        delegate = self
        autoResizeDrawable = false
        rest()
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    /// A large display has several times the pixels that anyone sees in a moving picture. macOS scales it up.
    static let mostPixels = 4_000_000.0
    static func pixels(_ size: CGSize) -> CGSize {
        guard size.width >= 1, size.height >= 1 else { return .zero }
        let part = min(1, (mostPixels / (size.width * size.height)).squareRoot())
        return CGSize(width: (size.width * part).rounded(.down), height: (size.height * part).rounded(.down))
    }
    private func fit() {
        let size = Self.pixels(convertToBacking(bounds.size))
        if size != drawableSize { drawableSize = size }
    }
    public override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fit()
    }
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fit()
    }

    /// Clicks belong to the view around it.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows where the music is, also when the ship stands still.
    public func jump() {
        row = nil
        needsDisplay = true
    }

    private func wake() {
        guard isPaused else { return }
        last = nil
        enableSetNeedsDisplay = false
        isPaused = false
    }
    /// Draws only when asked to, so that a still picture costs nothing.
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
        let usual = renderer.rate(at: row ?? 0)
        renderer.draw(
            to: drawable.texture, row: row ?? 0, thrust: min(1, speed / usual), blur: speed / Double(preferredFramesPerSecond),
            in: commands)
        commands.present(drawable)
        commands.commit()
    }

    func advance(_ time: Double) {
        let heard = heard()
        // After a jump in the music, the ship is simply there.
        let usual = renderer.rate(at: row ?? heard ?? 0)
        guard var row, heard.map({ abs($0 - row) < usual * 4 }) != false else {
            row = heard
            return
        }
        guard !isPaused else { return }
        let wanted = isFlying ? usual : 0
        speed += (wanted - speed) * (1 - exp(-time / 0.6))
        if abs(speed - wanted) < usual * 0.004 { speed = wanted }
        var step = speed * time
        // It drifts back to the music without ever flying backwards.
        if isFlying, let heard { step = max(0, step + (heard - row - step) * (1 - exp(-time / 0.8))) }
        row += step
        self.row = row
        if speed == 0, wanted == 0 { rest() }
    }
}
