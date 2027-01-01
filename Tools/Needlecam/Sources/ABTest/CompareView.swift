import Observation
import SwiftUI

/// Any number of versions with their names, to look at without giving answers.
public struct CompareView: View {
    private let model: CompareModel

    /// Keep the view, so that everything is only prepared once.
    public init(title: String, names: [String], prepare: @escaping @MainActor () async throws -> (Deck?, [any VersionView])) {
        model = CompareModel(title: title, names: names, prepare: prepare)
    }

    public var body: some View {
        VStack(spacing: 14) {
            Text(model.title).font(.title2.bold())
            ZStack {
                if let problem = model.problem {
                    Text(problem).foregroundStyle(.red)
                } else if model.views.isEmpty {
                    ProgressView()
                } else {
                    Stage(views: model.shown, control: model.control)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                Text("Show, in this order:").foregroundStyle(.secondary)
                ForEach(Array(model.names.enumerated()), id: \.offset) { index, name in
                    Toggle(isOn: Binding { !model.hidden.contains(index) } set: { model.show(index, $0) }) { Text(name).bold() }
                        .toggleStyle(.button)
                        .keyboardShortcut(KeyEquivalent(Character("\((index + 1) % 10)")), modifiers: [])
                }
            }
            .controlSize(.large)
            Transport(control: model.control)
        }
        .padding(20)
        .frame(minWidth: 900, minHeight: 680)
        .preferredColorScheme(.dark)
    }
}

@MainActor
@Observable
final class CompareModel {
    let title: String, names: [String]
    let control = DeckControl()
    private(set) var views: [any VersionView] = []
    private(set) var hidden: Set<Int> = []
    private(set) var problem: String?

    init(title: String, names: [String], prepare: @escaping @MainActor () async throws -> (Deck?, [any VersionView])) {
        (self.title, self.names) = (title, names)
        Task {
            do { (control.deck, views) = try await prepare() } catch { problem = error.localizedDescription }
        }
    }
    var shown: [any VersionView] { views.enumerated().filter { !hidden.contains($0.offset) }.map(\.element) }
    /// One is always left.
    func show(_ index: Int, _ isShown: Bool) {
        if isShown { hidden.remove(index) } else if hidden.count < names.count - 1 { hidden.insert(index) }
    }
}
