import AppKit
import KvilPlayback
import SwiftUI

/// Shows and changes the position in the track. Only shows it when seeking is off (PLAY-007).
///
/// It moves all the time, and in SwiftUI every step would lay out the whole window again, at 15 to
/// 20 % of a processor core (D-073). So AppKit moves it, without any layout.
struct PositionSlider: View {
    let player: Player
    /// With a knob and times, or else a thin line.
    let isLarge: Bool

    var body: some View {
        if player.hasPosition, let track = player.queue.currentTrack, let duration = track.duration {
            Control(
                player: player, isLarge: isLarge,
                values: .init(
                    track: track.id, duration: duration, canSeek: player.canSeek,
                    isPlaying: player.state == .playing, jumps: player.positionJumps))
        }
    }

    private struct Control: NSViewRepresentable {
        let player: Player
        let isLarge: Bool
        let values: PositionControl.Values

        func makeNSView(context: Context) -> PositionControl {
            PositionControl(player: player, isLarge: isLarge, values: values)
        }
        func updateNSView(_ view: PositionControl, context: Context) { view.values = values }
        static func dismantleNSView(_ view: PositionControl, coordinator: ()) { view.stop() }
        func sizeThatFits(
            _ proposal: ProposedViewSize, nsView: PositionControl, context: Context
        ) -> CGSize? {
            CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: nsView.height)
        }
    }
}

/// Sliders are not coloured, because the knob says enough (UI-039).
enum SliderColor {
    static let native = NSColor.secondaryLabelColor
}

final class PositionControl: NSView {
    struct Values: Equatable {
        var track: Int64
        var duration: Double
        var canSeek: Bool
        var isPlaying: Bool
        /// Changes when the position jumps, so that it shows at once.
        var jumps: Int
    }
    var values: Values {
        didSet {
            guard values != oldValue else { return }
            if values.isPlaying != oldValue.isPlaying { start() }
            apply()
        }
    }

    private let player: Player
    private let slider: Slider?
    private let track = CALayer()
    let fill = CALayer()
    private var timer: Timer?
    private var shown = -1.0
    /// Where the user has dragged to, and in which track.
    private(set) var drag: (track: Int64, seconds: Double)?

    private static let font = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
    private static let textHeight = ceil(font.ascender - font.descender + font.leading)

    init(player: Player, isLarge: Bool, values: Values) {
        self.player = player
        self.values = values
        slider = isLarge ? Slider() : nil
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = String(localized: "Position")
        if let slider {
            slider.trackFillColor = SliderColor.native
            slider.target = self
            slider.action = #selector(slid)
            slider.onDrag = { [weak self] in self?.dragging($0) }
            slider.setAccessibilityLabel(String(localized: "Position"))
            addSubview(slider)
        } else {
            for part in [track, fill] { layer?.addSublayer(part) }
        }
        start()
        apply()
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    private var sliderHeight: CGFloat { slider?.intrinsicContentSize.height ?? 0 }
    var height: CGFloat { slider == nil ? 10 : sliderHeight + 2 + Self.textHeight }

    // MARK: - Moving

    private func start() {
        timer?.invalidate()
        // While paused, only a WiiM can still correct its position a little.
        let timer = Timer(timeInterval: values.isPlaying ? 0.25 : 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func stop() {
        timer?.invalidate()
        timer = nil
    }
    private func tick() {
        guard let window, window.occlusionState.contains(.visible) else { return }
        show()
    }

    private func apply() {
        slider?.maxValue = values.duration
        slider?.isEnabled = values.canSeek
        shown = -1
        show()
    }

    var seconds: Double { min(values.duration, max(0, drag?.seconds ?? player.position)) }

    func show() {
        let seconds = seconds
        guard seconds != shown else { return }
        if let slider {
            // While the user drags, the slider itself knows best.
            if drag == nil { slider.doubleValue = seconds }
            slider.setAccessibilityValueDescription(PlaybackText.duration(seconds))
            if PlaybackText.duration(seconds) != PlaybackText.duration(shown) || shown < 0 {
                setNeedsDisplay(times)
            }
        } else {
            placeLine(seconds)
        }
        shown = seconds
    }

    private func placeLine(_ seconds: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let thickness: CGFloat = drag == nil ? 3 : 5
        let line = CGRect(x: 0, y: (bounds.height - thickness) / 2, width: bounds.width, height: thickness)
        track.frame = line
        fill.frame = line
        fill.frame.size.width = values.duration > 0 ? line.width * seconds / values.duration : 0
        for part in [track, fill] { part.cornerRadius = min(thickness, part.frame.width) / 2 }
        CATransaction.commit()
    }

    // MARK: - Appearance

    override func layout() {
        super.layout()
        slider?.frame = CGRect(x: 0, y: 0, width: bounds.width, height: sliderHeight)
        if slider == nil { placeLine(seconds) } else { needsDisplay = true }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { slider == nil }
    override func updateLayer() {
        // As faint as SwiftUI draws lines on glass.
        track.backgroundColor = NSColor.labelColor.withAlphaComponent(0.045).cgColor
        fill.backgroundColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
    }

    private var times: CGRect {
        CGRect(x: 0, y: sliderHeight + 2, width: bounds.width, height: Self.textHeight)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard slider != nil else { return }
        let style: [NSAttributedString.Key: Any] = [
            .font: Self.font, .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let (now, all) = (PlaybackText.duration(seconds), PlaybackText.duration(values.duration))
        now.draw(at: times.origin, withAttributes: style)
        let width = all.size(withAttributes: style).width
        all.draw(at: CGPoint(x: bounds.width - width, y: times.minY), withAttributes: style)
    }

    // MARK: - Dragging

    private func begin(at seconds: Double) { drag = (values.track, seconds) }

    /// The music moves when the user lets go, unless another track has started meanwhile.
    private func end() {
        let drag = drag
        self.drag = nil
        if let drag, drag.track == player.queue.currentTrack?.id { player.seek(to: drag.seconds) }
        apply()
    }

    private func dragging(_ isDragging: Bool) {
        if isDragging { begin(at: slider?.doubleValue ?? 0) } else { end() }
    }
    @objc private func slid() {
        guard let slider else { return }
        if drag == nil {
            player.seek(to: slider.doubleValue)  // With the keyboard or VoiceOver.
        } else {
            drag?.seconds = slider.doubleValue
            show()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard slider == nil, values.canSeek else { return super.mouseDown(with: event) }
        begin(at: seconds)
        mouseDragged(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard slider == nil, drag != nil else { return super.mouseDragged(with: event) }
        let x = convert(event.locationInWindow, from: nil).x
        drag?.seconds = min(1, max(0, x / max(1, bounds.width))) * values.duration
        show()
    }
    override func mouseUp(with event: NSEvent) {
        guard slider == nil, drag != nil else { return super.mouseUp(with: event) }
        end()
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Accessibility of the thin line. The slider has its own.

    override func isAccessibilityElement() -> Bool { slider == nil }
    override func accessibilityRole() -> NSAccessibility.Role? { slider == nil ? .slider : .group }
    override func accessibilityLabel() -> String? { slider == nil ? String(localized: "Position") : nil }
    override func accessibilityValue() -> Any? { slider == nil ? PlaybackText.duration(seconds) : nil }
    override func isAccessibilityEnabled() -> Bool { values.canSeek }
    override func accessibilityPerformIncrement() -> Bool { step(0.1) }
    override func accessibilityPerformDecrement() -> Bool { step(-0.1) }
    private func step(_ part: Double) -> Bool {
        guard slider == nil, values.canSeek else { return false }
        player.seek(to: min(values.duration, max(0, seconds + part * values.duration)))
        return true
    }

    /// Tells when the user takes and lets go of the knob.
    private final class Slider: NSSlider {
        var onDrag: ((Bool) -> Void)?
        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            onDrag?(true)
            super.mouseDown(with: event)  // Returns when the user lets go.
            onDrag?(false)
        }
    }
}
