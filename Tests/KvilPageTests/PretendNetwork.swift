import Foundation
import KvilNetwork
import os

@testable import KvilPlayback
@testable import KvilUI

/// WiiM devices that exist only in the test (TEST-001).
final class PretendNetwork: NetworkOutput, @unchecked Sendable {
    struct State {
        var outputs: [AudioOutput] = []
        var isBlocked = false
        var search = DeviceSearch.automatic
        var scans = 0
        var volumes: [Double] = []
        var maximum: Double?
        var isStopped = false
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    private let changed = AsyncStream.makeStream(of: Void.self)
    private let told = AsyncStream.makeStream(of: RendererReport.self)
    let events = AsyncStream<SinkEvent> { _ in }
    var reports: AsyncStream<RendererReport> { told.stream }

    init(_ change: @Sendable (inout State) -> Void = { _ in }) { state.withLock { change(&$0) } }
    func set(_ change: @Sendable (inout State) -> Void) {
        state.withLock { change(&$0) }
        changed.continuation.yield()
    }
    func tell(_ report: RendererReport) { told.continuation.yield(report) }

    var outputs: [AudioOutput] { state.withLock { $0.outputs } }
    var isBlocked: Bool { state.withLock { $0.isBlocked } }
    var search: DeviceSearch { state.withLock { $0.search } }
    func scan() { set { $0.scans += 1; $0.search = .requested } }
    func addresses() async -> [String: String] { [:] }
    var hasLostNetwork: Bool { false }
    func changes() -> AsyncStream<Void> { changed.stream }
    func select(_ id: String?) {}
    func setVolume(_ volume: Double) { state.withLock { $0.volumes.append(volume) } }
    func setMaximumVolume(_ volume: Double) { state.withLock { $0.maximum = volume } }
    func setCovers(_ covers: @escaping @Sendable (Int64) async -> Data?) {}
    func setEarlier(_ items: [SinkItem]) {}
    func shutDown() async {}

    let capabilities = SinkCapabilities(decodesLocally: false, appliesGain: false, switchesSampleRate: false)
    var clock: SinkClock? { nil }
    func start(run: Int, items: [SinkItem], settings: SinkSettings) {}
    func seek(run: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings) {}
    func append(run: Int, items: [SinkItem]) {}
    func change(_ settings: SinkSettings) {}
    func setGain(_ gain: Float) {}
    func pause() {}
    func resume() {}
    func stop() { state.withLock { $0.isStopped = true } }
}

/// Sharing that only remembers what it was told.
final class PretendSharing: LibrarySharing, Sendable {
    private let now: OSAllocatedUnfairLock<SharingState>
    private let paused = OSAllocatedUnfairLock(initialState: false)
    private let stream = AsyncStream.makeStream(of: Void.self)
    init(_ state: SharingState) { now = OSAllocatedUnfairLock(initialState: state) }
    var state: SharingState { now.withLock { $0 } }
    func set(_ change: @Sendable (inout SharingState) -> Void) {
        now.withLock { change(&$0) }
        stream.continuation.yield()
    }
    func changes() -> AsyncStream<Void> { stream.stream }
    func setOn(_ isOn: Bool) { now.withLock { $0.isOn = isOn } }
    func setPaused(_ isPaused: Bool) { paused.withLock { $0 = isPaused } }
    var isPaused: Bool { paused.withLock { $0 } }
    func answer(_ device: DeviceQuestion.ID, isAllowed: Bool) { now.withLock { $0.answered += 1 } }
    func forgetAnswers() { now.withLock { $0.answered = 0 } }
}

/// Notifications that only the test sees.
@MainActor
final class PretendNotices: NoticeCenter {
    var current = NoticePermission.notAsked
    /// What the user answers.
    var answer = NoticePermission.allowed
    var asked = 0
    var shown: [String] = []
    var removed = 0
    func permission() async -> NoticePermission { current }
    func askForPermission() async {
        asked += 1
        if current == .notAsked { current = answer }
    }
    func show(_ title: String, _ text: String) { shown.append(title) }
    func remove() { removed += 1 }
}
