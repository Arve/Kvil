import Foundation
import Observation

/// Something that the user can change.
public struct Parameter: Equatable, Identifiable, Sendable {
    public var id: String
    /// Parameters with the same group stand together.
    public var group: String
    public var name: String
    public var help: String
    public var range: ClosedRange<Double>
    public var start: Double
    /// Only for looking at the picture. It always begins at its start, and is not a part of the result.
    public var isView: Bool
    /// After the value.
    public var unit = ""
    /// The value is how many times something is halved. It is shown as 1:256.
    public var isHalving = false

    public init(
        _ id: String, group: String, name: String, help: String = "", range: ClosedRange<Double>, start: Double,
        isView: Bool = false, unit: String = "", isHalving: Bool = false
    ) {
        (self.unit, self.isHalving) = (unit, isHalving)
        (self.id, self.group, self.name, self.help) = (id, group, name, help)
        (self.range, self.start, self.isView) = (range, start, isView)
    }
}

/// What is saved.
public struct TuneRecord: Codable, Equatable, Sendable {
    public var test: String
    public var started: Date
    /// Missing if the user has not ended the test.
    public var ended: Date?
    public var values: [String: Double]
    /// What the values were before the user changed them.
    public var start: [String: Double]
}

/// The values the user has chosen. Saved soon after every change, so nothing is lost.
@MainActor
@Observable
public final class Tuning {
    public let parameters: [Parameter]
    public private(set) var values: [String: Double]
    /// Shows the start for a moment, without losing anything.
    public var showsStart = false
    public private(set) var isEnded = false
    /// Why the last change could not be saved.
    public private(set) var problem: String?
    public let location: URL
    private let test: String
    @ObservationIgnored private let started: Date
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// Goes on where a test that was not ended stopped. Values that no longer make sense are left out.
    public init(test: String, parameters: [Parameter], file: URL) {
        (self.test, self.parameters, location) = (test, parameters, file)
        values = Dictionary(uniqueKeysWithValues: parameters.map { ($0.id, $0.start) })
        if let old = SavedFile.read(TuneRecord.self, file), old.ended == nil, old.test == test {
            started = old.started
            for parameter in parameters where !parameter.isView {
                if let value = old.values[parameter.id], parameter.range.contains(value) { values[parameter.id] = value }
            }
        } else {
            started = .now
            SavedFile.keepOld(file)
        }
        save()
    }

    /// What the picture must use now.
    public var shown: [String: Double] {
        guard showsStart else { return values }
        return Dictionary(uniqueKeysWithValues: parameters.map { ($0.id, $0.isView ? values[$0.id] ?? $0.start : $0.start) })
    }
    public func isChanged(_ parameter: Parameter) -> Bool { values[parameter.id] != parameter.start }

    public func set(_ parameter: Parameter, _ value: Double) {
        guard !isEnded, value.isFinite, parameters.contains(parameter) else { return }
        // What the user changes must be seen.
        showsStart = false
        values[parameter.id] = min(parameter.range.upperBound, max(parameter.range.lowerBound, value))
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { save() }
        }
    }
    public func reset() { for parameter in parameters { set(parameter, parameter.start) } }

    public func end() {
        guard !isEnded else { return }
        isEnded = true
        save()
    }

    private func save() {
        saving?.cancel()
        let kept = parameters.filter { !$0.isView }
        problem = SavedFile.write(
            TuneRecord(
                test: test, started: started, ended: isEnded ? .now : nil,
                values: values.filter { value in kept.contains { $0.id == value.key } },
                start: Dictionary(uniqueKeysWithValues: kept.map { ($0.id, $0.start) })), to: location)
    }
}
