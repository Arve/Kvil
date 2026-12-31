import AppKit
import Observation

@MainActor
@Observable
final class TestModel {
    let session: Session
    private(set) var material: Material?
    private(set) var problem: String?
    private(set) var isPlaying = false
    /// For the line and the text. The pictures get theirs directly.
    private(set) var seconds = 0.0
    var asksToEnd = false
    var volume = 0.5 { didSet { material?.deck?.volume = volume } }
    @ObservationIgnored private let experiment: any Experiment
    /// Where the music was when the user began to scratch.
    @ObservationIgnored private var start: Double?
    /// Where the user points on the line.
    @ObservationIgnored private var target: Double?
    @ObservationIgnored private var place: (group: String, seconds: Double)?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ experiment: any Experiment) {
        self.experiment = experiment
        session = Session(
            test: experiment.name, versions: experiment.versions, trials: experiment.trials, file: experiment.results)
        load()
    }

    var duration: Double { material?.deck?.duration ?? 0 }

    private func load() {
        guard let entry = session.current, !session.isEnded else { return }
        work?.cancel()
        material?.deck?.stop()
        (material, problem, isPlaying, start, target) = (nil, nil, false, nil, nil)
        let from = place?.group == entry.trial.group ? place?.seconds ?? 0 : 0
        seconds = from
        work = Task {
            do {
                let made = try await experiment.prepare(entry.trial, left: entry.left, right: entry.right)
                guard !Task.isCancelled else { return }
                made.deck?.volume = volume
                made.deck?.jump(to: from)
                material = made
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    /// Once for each picture on the screen.
    func tick() {
        guard let material else { return }
        let moment = material.deck?.moment ?? Moment(seconds: 0, speed: 0)
        material.left.show(moment)
        material.right.show(moment)
        if abs(moment.seconds - seconds) > 0.05 { seconds = moment.seconds }
        let plays = material.deck?.isPlaying ?? false
        if plays != isPlaying { isPlaying = plays }
    }

    func togglePlay() { material?.deck?.isPlaying.toggle() }
    func skip(_ by: Double) {
        guard let deck = material?.deck else { return }
        deck.jump(to: deck.moment.seconds + by)
    }
    /// A hand on a picture. One screen point is a hundredth of a second.
    func scratch(_ points: Double) {
        guard let deck = material?.deck else { return }
        let from = start ?? deck.moment.seconds
        start = from
        deck.hold(at: from + points * 0.01)
    }
    /// A hand on the line. Far away, the music is simply there. Near, it is heard on the way.
    func move(to seconds: Double) {
        guard let deck = material?.deck else { return }
        if abs(seconds - deck.moment.seconds) > 2 { deck.jump(to: seconds) }
        deck.hold(at: seconds)
        target = seconds
    }
    func letGo() {
        material?.deck?.release()
        // A quick click lets go before the music has come all the way.
        if let target { material?.deck?.jump(to: target) }
        (start, target) = (nil, nil)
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
        material?.deck?.stop()
        material = nil
    }
}
