import SwiftUI

/// The whole window of a test.
public struct TestView: View {
    private let model: TestModel

    /// Keep the view, so that the test is only begun once.
    public init(_ experiment: any Experiment) { model = TestModel(experiment) }

    public var body: some View {
        Group {
            if model.session.isEnded { Outcome(session: model.session) } else { Running(model: model) }
        }
        .frame(minWidth: 900, minHeight: 680)
        .preferredColorScheme(.dark)
    }
}

private struct Running: View {
    @Bindable var model: TestModel
    private var session: Session { model.session }

    var body: some View {
        VStack(spacing: 14) {
            if let entry = session.current {
                VStack(spacing: 4) {
                    Text("Test \(session.index + 1) of \(session.record.entries.count) · \(entry.trial.title)")
                        .foregroundStyle(.secondary)
                    Text(entry.trial.question).font(.title2.bold())
                }
                pictures(entry)
                transport
                answers(entry)
                overview
            }
            if let problem = session.problem { Text("The answer could not be saved: \(problem)").foregroundStyle(.red) }
        }
        .padding(20)
        .confirmationDialog("End the test?", isPresented: $model.asksToEnd) {
            Button("End and Show the Result") { model.end() }
        } message: {
            Text("\(session.answered) of \(session.record.entries.count) are answered. Answers cannot be changed afterwards.")
        }
    }

    private func pictures(_ entry: Record.Entry) -> some View {
        ZStack {
            if let material = model.material {
                Stage(material: material, tick: model.tick)
                    .id(entry.trial.id)
                    .contentShape(.rect)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { model.scratch($0.translation.width) }
                            .onEnded { _ in model.letGo() })
                    .help("Drag sideways to scratch")
            } else if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var transport: some View {
        HStack(spacing: 14) {
            Button("Back 5 Seconds", systemImage: "gobackward.5") { model.skip(-5) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button(model.isPlaying ? "Pause" : "Play", systemImage: model.isPlaying ? "pause.fill" : "play.fill") {
                model.togglePlay()
            }
            .keyboardShortcut(.space, modifiers: [])
            Button("Forward 5 Seconds", systemImage: "goforward.5") { model.skip(5) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Text(time(model.seconds)).monospacedDigit()
            line
            Text(time(model.duration)).monospacedDigit()
            Image(systemName: "speaker.wave.2").accessibilityHidden(true)
            Slider(value: $model.volume, in: 0...1) { Text("Volume") }.labelsHidden().frame(width: 100)
        }
        .labelStyle(.iconOnly)
        .disabled(model.material?.deck == nil)
    }

    private var line: some View {
        GeometryReader { area in
            let part = model.duration > 0 ? model.seconds / model.duration : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 6)
                Capsule().fill(.tint).frame(width: area.size.width * part, height: 6)
                Circle().fill(.white).frame(width: 14).offset(x: area.size.width * part - 7)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { model.move(to: $0.location.x / max(1, area.size.width) * model.duration) }
                    .onEnded { _ in model.letGo() })
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(time(model.seconds))
    }

    private func answers(_ entry: Record.Entry) -> some View {
        HStack(spacing: 12) {
            choice("Left", .left, "1", entry)
            choice("No Difference", .noDifference, "2", entry)
            choice("Right", .right, "3", entry)
        }
    }
    private func choice(_ text: String, _ answer: Answer, _ key: KeyEquivalent, _ entry: Record.Entry) -> some View {
        Button { session.answer(answer) } label: {
            Label("\(text)  (\(String(key.character)))", systemImage: entry.answer == answer ? "checkmark.circle.fill" : "circle")
                .frame(maxWidth: .infinity)
        }
        .controlSize(.extraLarge)
        .tint(entry.answer == answer ? .green : nil)
        .buttonStyle(.bordered)
        .keyboardShortcut(key, modifiers: [])
        .disabled(model.material == nil)
        .accessibilityAddTraits(entry.answer == answer ? .isSelected : [])
    }

    private var overview: some View {
        HStack(spacing: 10) {
            Button("Previous Test", systemImage: "chevron.left") { model.go(to: session.index - 1) }
                .keyboardShortcut(.upArrow, modifiers: []).disabled(session.index == 0)
            HStack(spacing: 5) {
                ForEach(Array(session.record.entries.enumerated()), id: \.element.trial.id) { index, entry in
                    Button { model.go(to: index) } label: {
                        Text("\(index + 1)").font(.caption).monospacedDigit().frame(width: 24, height: 20)
                            .background(
                                entry.answer == nil ? Color.gray.opacity(0.25) : .green.opacity(0.45), in: .rect(cornerRadius: 5))
                            .overlay {
                                if index == session.index { RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: 2) }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Test \(index + 1), \(entry.answer == nil ? "not answered" : "answered")")
                }
            }
            Button("Next Test", systemImage: "chevron.right") { model.go(to: session.index + 1) }
                .keyboardShortcut(.downArrow, modifiers: []).disabled(session.index + 1 == session.record.entries.count)
            Spacer()
            Button("End Test…") { model.asksToEnd = true }
        }
    }

    private func time(_ seconds: Double) -> String {
        let seconds = Int(max(0, seconds))
        return "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)"
    }
}

private struct Outcome: View {
    let session: Session

    var body: some View {
        VStack(spacing: 18) {
            Text("The test has ended").font(.title.bold())
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    ForEach(session.record.versions, id: \.self) { Text($0).bold() }
                    Text("No difference").bold()
                    Text("Not answered").bold()
                }
                ForEach(session.counts, id: \.kind) { kind, counts in
                    GridRow {
                        Text(kind)
                        ForEach(session.record.versions + ["noDifference", "unanswered"], id: \.self) {
                            Text("\(counts[$0] ?? 0)").monospacedDigit()
                        }
                    }
                }
            }
            if let problem = session.problem {
                Text("The result could not be saved: \(problem)").foregroundStyle(.red)
            } else {
                Text("Saved in \(session.location.path)").foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(30)
    }
}

/// The two pictures, drawn from one clock.
private struct Stage: NSViewRepresentable {
    let material: Material
    let tick: () -> Void

    final class Pair: NSView {
        private let sides: [NSView]
        private let tick: () -> Void
        private var link: CADisplayLink?

        init(_ material: Material, tick: @escaping () -> Void) {
            sides = [material.left, material.right]
            self.tick = tick
            super.init(frame: .zero)
            for side in sides { addSubview(side) }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// Dragging belongs to the view around it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            let gap = 16.0
            let size = max(1, min((bounds.width - gap) / 2, bounds.height).rounded(.down))
            for (index, side) in sides.enumerated() {
                let x = index == 0 ? bounds.midX - gap / 2 - size : bounds.midX + gap / 2
                side.frame = NSRect(x: x, y: (bounds.midY - size / 2).rounded(), width: size, height: size)
            }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            link = displayLink(target: self, selector: #selector(refresh(_:)))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func refresh(_ link: CADisplayLink) { tick() }
    }

    func makeNSView(context: Context) -> Pair { Pair(material, tick: tick) }
    func updateNSView(_ view: Pair, context: Context) {}
}
