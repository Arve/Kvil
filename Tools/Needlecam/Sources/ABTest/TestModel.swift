import AppKit
import Observation

@MainActor
@Observable
final class TestModel {
    let session: Session
    private(set) var material: Material?
    private(set) var problem: String?
    let control = DeckControl()
    var asksToEnd = false
    @ObservationIgnored private let experiment: any Experiment
    @ObservationIgnored private var place: (group: String, seconds: Double)?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ experiment: any Experiment) {
        self.experiment = experiment
        session = Session(
            test: experiment.name, versions: experiment.versions, trials: experiment.trials, file: experiment.results)
        load()
    }

    private func load() {
        guard let entry = session.current, !session.isEnded else { return }
        work?.cancel()
        control.deck = nil
        (material, problem) = (nil, nil)
        let from = place?.group == entry.trial.group ? place?.seconds ?? 0 : 0
        control.jump(to: from)
        work = Task {
            do {
                let made = try await experiment.prepare(entry.trial, left: entry.left, right: entry.right)
                guard !Task.isCancelled else { return }
                control.deck = made.deck
                control.jump(to: from)
                material = made
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    func go(to index: Int) {
        guard index != session.index, session.record.entries.indices.contains(index) else { return }
        // The other test of the same track goes on from the same place.
        if let entry = session.current { place = (entry.trial.group, material?.deck?.moment.seconds ?? 0) }
        session.go(to: index)
        load()
    }
    func end() {
        session.end()
        work?.cancel()
        control.deck = nil
        material = nil
    }
}
