import Foundation
import Observation

/// One comparison of the two versions.
public struct Trial: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// Trials about the same thing, such as a track, come right after each other.
    public var group: String
    /// Results are counted for each kind.
    public var kind: String
    public var question: String
    /// Shown above the question.
    public var title: String
    /// Saved with the answer, to see what a preference may depend on.
    public var facts: [String: Double]

    public init(id: String, group: String, kind: String, question: String, title: String, facts: [String: Double] = [:]) {
        (self.id, self.group, self.kind) = (id, group, kind)
        (self.question, self.title, self.facts) = (question, title, facts)
    }
}

public enum Answer: String, Codable, CaseIterable, Sendable { case left, right, noDifference }

/// What is saved. `preferred` says it without having to look up the sides.
public struct Record: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var trial: Trial
        public var left: String
        public var right: String
        public var answer: Answer?
        /// The version, or "noDifference". Missing if there is no answer.
        public var preferred: String?
        public var answeredAt: Date?
        /// How many times the answer was changed.
        public var changes = 0
    }
    public var test: String
    public var versions: [String]
    public var started: Date
    /// Missing if the test was not ended by the user.
    public var ended: Date?
    public var entries: [Entry]
}

/// The order, the hidden sides and the answers. Saved after every change, so nothing is lost.
@MainActor
@Observable
public final class Session {
    public private(set) var record: Record
    public private(set) var index = 0
    /// Why the last change could not be saved.
    public private(set) var problem: String?
    @ObservationIgnored private let file: URL

    /// Goes on with a test that was not ended, if it has the same trials.
    public init(test: String, versions: (String, String), trials: [Trial], file: URL) {
        self.file = file
        if let old = SavedFile.read(Record.self, file), old.ended == nil, old.test == test, old.versions == [versions.0, versions.1],
            old.entries.map(\.trial).sorted(by: { $0.id < $1.id }) == trials.sorted(by: { $0.id < $1.id })
        {
            record = old
            index = old.entries.firstIndex { $0.answer == nil } ?? 0
            return
        }
        var generator = SystemRandomNumberGenerator()
        record = Record(
            test: test, versions: [versions.0, versions.1], started: .now,
            entries: Self.arrange(trials, versions, using: &generator))
        SavedFile.keepOld(file)
        save()
    }

    /// Groups in random order. Each version is on the left in half of the trials of each kind.
    static func arrange(
        _ trials: [Trial], _ versions: (String, String), using generator: inout some RandomNumberGenerator
    ) -> [Record.Entry] {
        var isSwapped: [String: Bool] = [:]
        for (_, same) in Dictionary(grouping: trials, by: \.kind).sorted(by: { $0.key < $1.key }) {
            let odd = Bool.random(using: &generator)
            for (place, trial) in same.shuffled(using: &generator).enumerated() {
                isSwapped[trial.id] = place.isMultiple(of: 2) == odd
            }
        }
        let groups = Dictionary(grouping: trials, by: \.group).sorted { $0.key < $1.key }.map(\.value)
        return groups.shuffled(using: &generator).flatMap { $0.shuffled(using: &generator) }.map { trial in
            let sides = isSwapped[trial.id] == true ? (versions.1, versions.0) : versions
            return Record.Entry(trial: trial, left: sides.0, right: sides.1)
        }
    }

    public var current: Record.Entry? { record.entries.indices.contains(index) ? record.entries[index] : nil }
    public var isEnded: Bool { record.ended != nil }
    public var answered: Int { record.entries.count { $0.answer != nil } }
    public var location: URL { file }

    /// Only this counts as an answer. Moving between trials and in the music never does.
    public func answer(_ answer: Answer) {
        guard !isEnded, record.entries.indices.contains(index), record.entries[index].answer != answer else { return }
        if record.entries[index].answer != nil { record.entries[index].changes += 1 }
        record.entries[index].answer = answer
        record.entries[index].answeredAt = .now
        record.entries[index].preferred =
            switch answer {
            case .left: record.entries[index].left
            case .right: record.entries[index].right
            case .noDifference: Answer.noDifference.rawValue
            }
        save()
    }

    public func go(to index: Int) {
        guard !isEnded, record.entries.indices.contains(index) else { return }
        self.index = index
    }

    /// The sides are only told after this.
    public func end() {
        guard !isEnded else { return }
        record.ended = .now
        save()
    }

    /// The number of answers for each version, "noDifference" and "unanswered", for each kind.
    public var counts: [(kind: String, counts: [String: Int])] {
        Dictionary(grouping: record.entries, by: \.trial.kind).sorted { $0.key < $1.key }.map { kind, entries in
            (kind, Dictionary(grouping: entries) { $0.preferred ?? "unanswered" }.mapValues(\.count))
        }
    }

    private func save() { problem = SavedFile.write(record, to: file) }
}
