import QuartzCore
import SwiftUI

/// Playing and moving in the music.
struct Transport: View {
    @Bindable var control: DeckControl

    var body: some View {
        HStack(spacing: 14) {
            Button("Back 5 Seconds", systemImage: "gobackward.5") { control.skip(-5) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button(control.isPlaying ? "Pause" : "Play", systemImage: control.isPlaying ? "pause.fill" : "play.fill") {
                control.togglePlay()
            }
            .keyboardShortcut(.space, modifiers: [])
            Button("Forward 5 Seconds", systemImage: "goforward.5") { control.skip(5) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Toggle("50% Speed, Silent", isOn: $control.isHalfSpeed)
                .toggleStyle(.button)
                .labelStyle(.titleOnly)
                .keyboardShortcut("h", modifiers: [])
                .help("Plays at half speed without sound (H)")
            Text(time(control.seconds)).monospacedDigit()
            line
            Text(time(control.duration)).monospacedDigit()
            Image(systemName: control.isHalfSpeed ? "speaker.slash" : "speaker.wave.2").accessibilityHidden(true)
            Slider(value: $control.volume, in: 0...1) { Text("Volume") }.labelsHidden().frame(width: 100)
        }
        .labelStyle(.iconOnly)
        .disabled(control.deck == nil)
    }

    private var line: some View {
        GeometryReader { area in
            let part = control.duration > 0 ? control.seconds / control.duration : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 6)
                Capsule().fill(.tint).frame(width: area.size.width * part, height: 6)
                Circle().fill(.white).frame(width: 14).offset(x: area.size.width * part - 7)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { control.move(to: $0.location.x / max(1, area.size.width) * control.duration) }
                    .onEnded { _ in control.letGo() })
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(time(control.seconds))
    }

    private func time(_ seconds: Double) -> String {
        let seconds = Int(max(0, seconds))
        return "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)"
    }
}

/// The pictures side by side, as large as they can be, drawn from one clock.
struct Stage: View {
    let views: [any VersionView]
    let control: DeckControl
    /// The width of each picture, where the height is 1.
    var shape = 1.0

    var body: some View {
        Pictures(views: views, control: control, shape: shape)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { control.scratch($0.translation.width) }
                    .onEnded { _ in control.letGo() })
            .help("Drag sideways to scratch")
    }
}

private struct Pictures: NSViewRepresentable {
    let views: [any VersionView]
    let control: DeckControl
    let shape: Double

    final class Area: NSView {
        var views: [any VersionView] = [] {
            didSet {
                for old in oldValue where !views.contains(where: { $0 === old }) { old.removeFromSuperview() }
                for view in views where view.superview !== self { addSubview(view) }
                needsLayout = true
            }
        }
        private let control: DeckControl
        private let shape: Double
        private var link: CADisplayLink?

        init(_ control: DeckControl, _ shape: Double) {
            (self.control, self.shape) = (control, shape)
            super.init(frame: .zero)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// Dragging belongs to the view around it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            for (view, frame) in zip(views, Arrangement.frames(views.count, in: bounds.size, shape: shape)) { view.frame = frame }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            link = displayLink(target: self, selector: #selector(refresh(_:)))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func refresh(_ link: CADisplayLink) { control.tick(views, at: CACurrentMediaTime()) }
    }

    func makeNSView(context: Context) -> Area {
        let area = Area(control, shape)
        area.views = views
        return area
    }
    func updateNSView(_ area: Area, context: Context) { area.views = views }
}

enum Arrangement {
    static let gap = 16.0

    /// Pictures of the same shape, squares if nothing else is said, in the number of rows that makes them largest. The first is at the top left.
    static func frames(_ count: Int, in area: CGSize, shape: Double = 1) -> [CGRect] {
        guard count > 0 else { return [] }
        func size(_ rows: Int) -> Double {
            let columns = Double((count + rows - 1) / rows), rows = Double(rows)
            return min((area.width - gap * (columns - 1)) / columns / shape, (area.height - gap * (rows - 1)) / rows)
        }
        let rows = (1...count).max { size($0) < size($1) }!
        let columns = (count + rows - 1) / rows
        let side = max(1, size(rows).rounded(.down))
        let long = (side * shape).rounded(.down)
        let height = Double(rows) * side + Double(rows - 1) * gap
        return (0..<count).map { index in
            let row = index / columns
            let inRow = min(columns, count - row * columns)
            let width = Double(inRow) * long + Double(inRow - 1) * gap
            return CGRect(
                x: ((area.width - width) / 2 + Double(index % columns) * (long + gap)).rounded(),
                y: ((area.height + height) / 2 - side - Double(row) * (side + gap)).rounded(), width: long, height: side)
        }
    }
}
