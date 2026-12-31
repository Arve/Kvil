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
                Transport(control: model.control)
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
                Stage(views: [material.left, material.right], control: model.control)
                    .id(entry.trial.id)
            } else if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
