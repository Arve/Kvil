import Foundation
import os

/// A device that wants to browse the library for the first time.
public struct DeviceQuestion: Identifiable, Equatable, Sendable {
    /// Made from its hardware address, so that it survives a new network address.
    public var id: String
    public var name: String
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

/// Remembers which devices the user lets browse the library, and asks once about new ones
/// (SRV-003, D-069).
final class DeviceAccess: Sendable {
    typealias Lookup = @Sendable (_ host: String) async -> String?
    /// More at once would only come from somebody making them up.
    static let limit = 5
    private static let key = "sharingAnswers"
    private static let log = Logger(subsystem: "io.github.arve.kvil", category: "server")

    private struct State {
        var answers: [String: Bool]
        var questions: [DeviceQuestion] = []
        /// Changes when all questions are withdrawn.
        var round = 0
    }
    private let locked: OSAllocatedUnfairLock<State>
    private let defaults: OSAllocatedUnfairLock<UserDefaults>
    /// How long a device waits for the user. The question stays when it has given up.
    private let holding: Duration
    private let identify: Lookup
    private let name: Lookup
    private let changed: @Sendable () -> Void

    init(
        defaults: UserDefaults, holding: Duration, identify: @escaping Lookup,
        name: @escaping Lookup, changed: @escaping @Sendable () -> Void
    ) {
        let answers = defaults.dictionary(forKey: Self.key) as? [String: Bool] ?? [:]
        locked = OSAllocatedUnfairLock(initialState: State(answers: answers))
        self.defaults = OSAllocatedUnfairLock(uncheckedState: defaults)
        self.holding = holding
        self.identify = identify
        self.name = name
        self.changed = changed
    }

    var state: (question: DeviceQuestion?, answered: Int) {
        locked.withLock { ($0.questions.first, $0.answers.count) }
    }

    /// Waits for the user if the device is new.
    /// - Parameters:
    ///   - asks: Whether the user may be asked. Otherwise a new device is refused.
    ///   - isKnown: Whether the device may browse without a question.
    func isAllowed(_ host: String, asks: Bool, unless isKnown: @Sendable () async -> Bool) async -> Bool {
        let round = locked.withLock { $0.round }
        let id = await identify(host)
        if let id, let answer = locked.withLock({ $0.answers[id] }) { return answer }
        if await isKnown() { return true }
        // A device that cannot be recognised again cannot be asked about just once.
        guard asks, let id else { return false }
        if !locked.withLock({ $0.questions.contains { $0.id == id } }) {
            let question = DeviceQuestion(id: id, name: await name(host) ?? String(localized: "A device at \(host)"))
            let isNew = locked.withLock { state in
                guard state.round == round, state.answers[id] == nil,
                    state.questions.count < Self.limit,
                    !state.questions.contains(where: { $0.id == id })
                else { return false }
                state.questions.append(question)
                return true
            }
            if isNew {
                Self.log.notice("a new device wants to browse, asking the user")
                changed()
            }
        }
        let end = ContinuousClock.now + holding
        while ContinuousClock.now < end {
            let (answer, isWaiting) = locked.withLock { state in
                (state.answers[id], state.questions.contains { $0.id == id })
            }
            if let answer { return answer }
            guard isWaiting else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    func answer(_ id: String, _ isAllowed: Bool) {
        change { state in
            // Only what was asked. The question may have been withdrawn in the meantime.
            guard state.questions.contains(where: { $0.id == id }) else { return }
            state.questions.removeAll { $0.id == id }
            state.answers[id] = isAllowed
        }
        Self.log.notice("the user \(isAllowed ? "allowed" : "refused", privacy: .public) a device")
    }
    func forget() { change { $0.answers = [:] } }
    func withdraw() {
        change {
            $0.questions = []
            $0.round += 1
        }
    }

    private func change(_ change: @Sendable (inout State) -> Void) {
        let (old, new) = locked.withLock { state in
            let old = state
            change(&state)
            return (old, state)
        }
        if old.answers != new.answers {
            defaults.withLockUnchecked { $0.set(new.answers, forKey: Self.key) }
        }
        if old.answers != new.answers || old.questions != new.questions { changed() }
    }
}
