import SwiftUI

/// Shows a picture with the values of a `Tuning`.
@MainActor
public protocol TunedView: VersionView {
    func tune(_ values: [String: Double])
}

/// One picture with a slider for each parameter, while a playlist plays.
public struct TuneView: View {
    private let model: TuneModel

    /// Keep the view, so that everything is only prepared once.
    /// - Parameters:
    ///   - shape: The width of the picture, where the height is 1.
    ///   - prepare: Makes what is needed for a track.
    public init(
        title: String, tuning: Tuning, tracks: [String], shape: Double,
        prepare: @escaping @MainActor (Int) async throws -> (Deck?, any TunedView)
    ) {
        model = TuneModel(title: title, tuning: tuning, tracks: tracks, shape: shape, prepare: prepare)
    }

    public var body: some View {
        Group {
            if model.tuning.isEnded { ending } else { running }
        }
        .frame(minWidth: 1100, minHeight: 640)
        .preferredColorScheme(.dark)
    }

    private var running: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                Text(model.title).font(.title2.bold())
                ZStack {
                    if let problem = model.problem {
                        Text(problem).foregroundStyle(.red)
                    } else if let view = model.view {
                        Stage(views: [view], control: model.control, shape: model.shape)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Transport(control: model.control)
                playlist
            }
            .padding(20)
            Divider()
            Panel(model: model).frame(width: 340)
        }
        .onChange(of: model.tuning.shown, initial: true) { model.tune() }
    }

    private var playlist: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(model.tracks.enumerated()), id: \.offset) { index, name in
                Button { model.go(to: index) } label: {
                    HStack {
                        Image(systemName: "speaker.wave.2.fill").opacity(index == model.index ? 1 : 0)
                        Text(name).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(index == model.index ? Color.accentColor.opacity(0.3) : .clear, in: .rect(cornerRadius: 5))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == model.index ? .isSelected : [])
            }
        }
    }

    private var ending: some View {
        VStack(spacing: 18) {
            Text("The test has ended").font(.title.bold())
            if let problem = model.tuning.problem {
                Text("The result could not be saved: \(problem)").foregroundStyle(.red)
            } else {
                Text("Saved in \(model.tuning.location.path)").foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(30)
    }
}

private struct Panel: View {
    @Bindable var model: TuneModel
    private var tuning: Tuning { model.tuning }
    private var groups: [String] {
        tuning.parameters.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups, id: \.self) { group in
                        Text(group).font(.headline).padding(.top, 8)
                        ForEach(tuning.parameters.filter { $0.group == group }) { row($0) }
                    }
                }
                .padding(16)
            }
            Divider()
            VStack(spacing: 10) {
                if let problem = tuning.problem { Text("Not saved: \(problem)").foregroundStyle(.red) }
                Toggle("Show the Start Values", isOn: Binding { tuning.showsStart } set: { tuning.showsStart = $0 })
                    .toggleStyle(.button)
                    .keyboardShortcut("s", modifiers: [])
                    .help("Compare with how it was. Your values are kept.")
                HStack {
                    Button("Reset All…") { model.asksToReset = true }
                    Spacer()
                    Button("End Test…") { model.asksToEnd = true }.buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
        }
        .confirmationDialog("Reset all values?", isPresented: $model.asksToReset) {
            Button("Reset All", role: .destructive) { tuning.reset() }
        }
        .confirmationDialog("End the test?", isPresented: $model.asksToEnd) {
            Button("End and Save") { model.end() }
        } message: {
            Text("The values are saved as they are now.")
        }
    }

    private func text(_ parameter: Parameter, _ value: Double) -> String {
        if parameter.isHalving { return "1:\(1 << Int(min(30, max(0, value))))" }
        return value.formatted(.number.precision(.fractionLength(parameter.unit == "°" ? 0 : 2))) + parameter.unit
    }
    private func row(_ parameter: Parameter) -> some View {
        let value = tuning.shown[parameter.id] ?? parameter.start
        return VStack(spacing: 1) {
            HStack {
                Text(parameter.name)
                Spacer()
                if tuning.isChanged(parameter) {
                    Button("Reset \(parameter.name)", systemImage: "arrow.uturn.backward") { tuning.set(parameter, parameter.start) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Text(text(parameter, value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding { value } set: { tuning.set(parameter, parameter.isHalving ? $0.rounded() : $0) }, in: parameter.range) { Text(parameter.name) }
                .labelsHidden().controlSize(.small)
        }
        .help(parameter.help)
    }
}

@MainActor
@Observable
final class TuneModel {
    let title: String, tuning: Tuning, tracks: [String], shape: Double
    let control = DeckControl()
    private(set) var index = 0
    private(set) var view: (any TunedView)?
    private(set) var problem: String?
    var asksToEnd = false
    var asksToReset = false
    @ObservationIgnored private let prepare: @MainActor (Int) async throws -> (Deck?, any TunedView)
    @ObservationIgnored private(set) var work: Task<Void, Never>?

    init(
        title: String, tuning: Tuning, tracks: [String], shape: Double,
        prepare: @escaping @MainActor (Int) async throws -> (Deck?, any TunedView)
    ) {
        (self.title, self.tuning, self.tracks, self.shape, self.prepare) = (title, tuning, tracks, shape, prepare)
        control.ended = { [weak self] in self.map { $0.go(to: $0.index + 1, plays: true) } }
        load(plays: false)
    }

    func tune() { view?.tune(tuning.shown) }

    /// Music that plays goes on with the next track.
    func go(to index: Int, plays: Bool? = nil) {
        guard tracks.indices.contains(index), index != self.index, !tuning.isEnded else { return }
        let plays = plays ?? control.isPlaying
        self.index = index
        load(plays: plays)
    }

    private func load(plays: Bool) {
        work?.cancel()
        control.deck = nil
        control.jump(to: 0)
        (view, problem) = (nil, nil)
        work = Task { [index] in
            do {
                let (deck, made) = try await prepare(index)
                guard !Task.isCancelled else { return }
                control.deck = deck
                view = made
                tune()
                if plays { deck?.isPlaying = true }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    func end() {
        tuning.end()
        work?.cancel()
        control.deck = nil
        view = nil
    }
}
