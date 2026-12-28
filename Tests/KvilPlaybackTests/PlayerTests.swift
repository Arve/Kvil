import Foundation
import Testing

@testable import KvilPlayback

@MainActor
private final class Setup {
    let sink = FakeSink()
    let devices = FakeDevices()
    let suite = "kvil-test-\(UUID())"
    let defaults: UserDefaults
    let player: Player

    init() {
        defaults = UserDefaults(suiteName: suite)!
        player = Player(
            sink: sink, devices: devices, defaults: defaults, settleTime: .milliseconds(100))
    }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    func send(_ kind: SinkEvent.Kind, run: Int = 1) {
        sink.continuation.yield(SinkEvent(run: run, kind: kind))
    }
}

@MainActor
struct PlayerTests {
    @Test("PLAY-004: playing starts at the track and includes the rest of the album")
    func play() {
        let s = Setup()
        s.player.play(album(1, count: 3), at: 1)
        #expect(s.player.state == .playing)
        #expect(
            s.sink.commands == [
                .start(
                    run: 1, titles: ["T1", "T2"],
                    SinkSettings(outputUID: "a", gain: 1, switchesSampleRate: false))
            ])
    }

    @Test("QUE-001 to QUE-003: a queued album follows, and the current track is tracked")
    func queue() async {
        let s = Setup()
        s.player.play(album(1, count: 1))
        #expect(s.player.addToQueue(album(2, count: 2)))
        #expect(!s.player.addToQueue(album(3, count: 1, isSingle: true)))
        #expect(s.sink.commands.last == .append(["T0", "T1"]))
        let entry = s.player.queue.upcoming[0].id
        s.send(.started(.init(entry: entry, track: 1)))
        #expect(await eventually { s.player.queue.currentTrack?.id == 201 })
        s.send(.finished)
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.queue.current == nil)
    }

    @Test("QUE-001: an album queued just as playback ends still plays")
    func lateQueue() async {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.player.addToQueue(album(2, count: 1))
        s.send(.finished)
        #expect(await eventually { s.player.queue.current?.album.id == 2 })
        #expect(s.player.state == .playing)
        #expect(s.player.queue.upcoming.isEmpty)
    }

    @Test("Events from an earlier start are ignored")
    func stale() async throws {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.player.next()
        s.send(.finished, run: 1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.player.state == .playing)
    }

    @Test("Play and pause; Play with only a queue starts the queue")
    func toggle() {
        let s = Setup()
        #expect(!s.player.canPlay)
        s.player.addToQueue(album(1, count: 2))
        s.player.togglePlay()
        #expect(s.player.queue.current?.album.id == 1)
        s.player.togglePlay()
        #expect(s.player.state == .paused)
        s.player.togglePlay()
        #expect(s.sink.commands.suffix(2) == [.pause, .resume])
    }

    @Test("AUD-008, AUD-016: each output has its own remembered volume, at first 100%")
    func volume() {
        let s = Setup()
        #expect(s.player.volume == 1)
        s.player.setVolume(0.5)
        #expect(s.sink.commands.last == .gain(0.25))
        s.player.selectOutput("b")
        #expect(s.player.volume == 1)
        s.player.setVolume(0.2)
        s.player.selectOutput("a")
        #expect(s.player.volume == 0.5)
        s.player.setVolume(7)
        #expect(s.player.volume == 1)

        s.player.selectOutput("b")
        let later = Player(sink: FakeSink(), devices: s.devices, defaults: s.defaults)
        #expect(later.outputID == "b")
        #expect(later.volume == 0.2)
    }

    @Test("AUD-009: sample-rate switching is off by default")
    func rate() {
        #expect(!Setup().player.switchesSampleRate)
    }

    @Test("AUD-014: losing the output stops playback, selects the default and tells the user",
        arguments: [true, false])
    func lost(isChosen: Bool) async throws {
        let s = Setup()
        if isChosen { s.player.selectOutput("b") }
        s.player.play(album(1, count: 2))
        s.devices.set(isChosen ? ["a"] : ["b"], standard: isChosen ? "a" : "b")
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.selectedOutputID == nil)
        #expect(s.player.outputID == (isChosen ? "a" : "b"))
        #expect(s.player.notice?.contains("disconnected") == true)
        #expect(s.sink.commands.last == .stop)
        try await Task.sleep(for: .milliseconds(200))
        #expect(s.sink.commands.last == .stop)  // Does not resume.
    }

    @Test("AUD-014: music does not jump to the speakers while headphones disappear")
    func unplug() async throws {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.devices.set(["a", "b"], standard: "b")  // The default changes first...
        try await Task.sleep(for: .milliseconds(30))
        s.devices.set(["b"], standard: "b")  // ...and then the old output goes.
        #expect(await eventually { s.player.state == .stopped })
        #expect(!s.sink.commands.contains { if case .change = $0 { true } else { false } })
    }

    @Test("AUD-006: following the system default moves with it; a chosen output stays")
    func defaultChanges() async throws {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.devices.set(["a", "b"], standard: "b")
        #expect(await eventually { s.player.outputID == "b" })
        #expect(s.player.state == .playing)
        s.player.selectOutput("a")
        s.devices.set(["a", "b", "c"], standard: "c")
        #expect(await eventually { s.player.outputs.count == 3 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(s.player.outputID == "a")
    }

    @Test("AUD-015: skipped tracks are mentioned, and an unavailable folder stops playback")
    func notices() async {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.send(.skipped(title: "Intro"))
        #expect(await eventually { s.player.notice?.contains("Intro") == true })
        #expect(s.player.state == .playing)
        s.send(.folderUnavailable(name: "Rites"))
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice?.contains("Rites") == true)
    }

    private func timed(_ seconds: Double?) -> PlayableAlbum {
        var result = album(1, count: 2)
        for i in result.tracks.indices { result.tracks[i].duration = seconds }
        return result
    }

    @Test("AUD-015: music on a share stops with one notice when this Mac has no network")
    func noNetwork() async {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.send(.networkUnavailable)
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice == "This Mac lost its network connection. Playback stopped.")
    }

    @Test("PLAY-001: seeking stays in the track, within its length, and keeps the album following")
    func seek() {
        let s = Setup()
        s.player.seek(to: 5)
        #expect(s.sink.commands.isEmpty)  // Nothing to seek in yet
        s.player.play(timed(100))
        s.player.seek(to: 40)
        #expect(s.sink.commands.last == .seek(run: 2, titles: ["T0", "T1"], to: 40))
        #expect(s.player.position == 40)
        s.player.togglePlay()
        s.player.seek(to: 400)
        #expect(s.sink.commands.last == .seek(run: 3, titles: ["T0", "T1"], to: 100))
        #expect(s.player.state == .paused)
        s.player.next()
        #expect(s.player.position == 0)
    }

    @Test("The position follows the output's clock, and ignores another track or an earlier run")
    func position() throws {
        let s = Setup()
        s.player.play(timed(100))
        let entry = try #require(s.player.queue.current?.id)
        func clock(run: Int = 1, track: Int = 0) -> SinkClock {
            SinkClock(run: run, position: .init(entry: entry, track: track), seconds: 12, limit: 1)
        }
        s.sink.clock = clock()
        #expect(s.player.position == 12)
        s.sink.clock = clock(track: 1)
        #expect(s.player.position == 0)
        s.player.seek(to: 30)
        s.sink.clock = clock()
        #expect(s.player.position == 30)
    }

    @Test("The clock moves only while sound plays, and never past the audio that is ready")
    func clock() {
        let start = ContinuousClock.now
        var clock = SinkClock(
            run: 1, position: .init(entry: 1, track: 0), seconds: 10, limit: 0.25)
        clock.set(isRunning: true, at: start)
        #expect(abs(clock.seconds(at: start + .milliseconds(100)) - 10.1) < 0.001)
        #expect(clock.seconds(at: start + .seconds(9)) == 10.25)
        clock.set(isRunning: false, at: start + .milliseconds(100))
        #expect(abs(clock.seconds(at: start + .seconds(9)) - 10.1) < 0.001)
    }

    @Test("PLAY-007: seeking can be turned off, and the choice is kept")
    func seekingOff() {
        let s = Setup()
        s.player.play(timed(100))
        #expect(s.player.canSeek)
        s.player.setAllowsSeeking(false)
        #expect(!s.player.canSeek && s.player.hasPosition)
        s.player.seek(to: 40)
        #expect(s.sink.commands.count == 1)
        #expect(!Player(sink: FakeSink(), devices: s.devices, defaults: s.defaults).allowsSeeking)
        s.player.setAllowsSeeking(true)
        s.player.play(timed(nil))
        #expect(!s.player.canSeek)  // Unknown length
    }

    @Test("PLAY-008: an album that has not started is at 0:00, and starts where the user puts it")
    func seekingBeforeStart() {
        let s = Setup()
        #expect(!s.player.hasPosition)
        s.player.restore(current: timed(100), at: 0, upcoming: [])
        #expect(s.player.hasPosition && s.player.canSeek && s.player.position == 0)
        s.player.seek(to: 40)
        #expect(s.player.state == .stopped && s.player.position == 40 && s.sink.commands.isEmpty)
        s.player.togglePlay()
        #expect(s.player.state == .playing && s.player.position == 40)
        guard case .seek(_, _, let seconds) = s.sink.commands.last else {
            Issue.record("It should start at 40 seconds")
            return
        }
        #expect(seconds == 40)
        // Another track starts from its beginning.
        s.player.play(timed(50))
        #expect(s.player.position == 0)
    }
}

/// VIN-010, with sides of two tracks.
@MainActor
struct SideTests {
    private func setup(pauses: Bool = true) -> Setup {
        let s = Setup()
        s.player.sideEnds = { Set(stride(from: 1, to: $0.tracks.count - 1, by: 2)) }
        s.player.setPausesBetweenSides(pauses)
        return s
    }
    private func titles(_ command: FakeSink.Command?) -> [String]? {
        switch command {
        case .start(_, let titles, _), .seek(_, let titles, _), .append(let titles): titles
        default: nil
        }
    }

    @Test("VIN-010: without the setting, the next side follows by itself")
    func offByDefault() {
        #expect(!Setup().player.pausesBetweenSides)
        let s = setup(pauses: false)
        s.player.play(album(1, count: 4))
        #expect(titles(s.sink.commands.last) == ["T0", "T1", "T2", "T3"])
    }

    @Test("VIN-010: playback waits after a side, until the record is turned")
    func waits() async {
        let s = setup()
        var played: [Int64] = []
        s.player.onTrackPlayed = { played.append($0.id) }
        s.player.play(album(1, count: 4))
        #expect(titles(s.sink.commands.last) == ["T0", "T1"])
        let entry = s.player.queue.current!.id
        s.send(.started(.init(entry: entry, track: 1)))
        s.send(.finished)
        #expect(await eventually { s.player.isWaitingToTurn })
        #expect(s.player.state == .paused && s.player.queue.trackIndex == 1 && played == [101])
        s.player.turnOver()
        #expect(!s.player.isWaitingToTurn && s.player.state == .playing)
        #expect(titles(s.sink.commands.last) == ["T2", "T3"])
        // The last side ends as always.
        s.send(.finished, run: 2)
        #expect(await eventually { s.player.state == .stopped })
        #expect(!s.player.isWaitingToTurn)
    }

    @Test("VIN-010: Play turns the record too, and Previous does not")
    func otherButtons() async {
        let s = setup()
        s.player.play(album(1, count: 4), at: 1)
        s.send(.finished)
        #expect(await eventually { s.player.isWaitingToTurn })
        s.player.togglePlay()
        #expect(titles(s.sink.commands.last) == ["T2", "T3"])
        s.player.play(album(1, count: 4), at: 1)
        s.send(.finished, run: 3)
        #expect(await eventually { s.player.isWaitingToTurn })
        s.player.previous()
        #expect(!s.player.isWaitingToTurn)
        #expect(titles(s.sink.commands.last) == ["T0", "T1"])
    }

    @Test("VIN-010: a track that cannot be played at the end of a side does not hide the end")
    func skipped() async {
        let s = setup()
        s.player.play(album(1, count: 4))
        s.send(.skipped(title: "T1"))
        s.send(.finished)
        #expect(await eventually { s.player.isWaitingToTurn })
        s.player.turnOver()
        #expect(titles(s.sink.commands.last) == ["T2", "T3"])
    }

    @Test("VIN-010: a queued album follows the last side, up to its own first side")
    func queue() {
        let s = setup()
        s.player.play(album(1, count: 4))
        let count = s.sink.commands.count
        s.player.addToQueue(album(2, count: 3))
        #expect(s.sink.commands.count == count)
        s.player.next()
        s.player.next()
        #expect(titles(s.sink.commands.last) == ["T2", "T3", "T0", "T1"])
        s.player.play(album(3, count: 2))
        #expect(titles(s.sink.commands.last) == ["T0", "T1", "T0", "T1"])
        // It stops within the queued album, so nothing more is sent.
        let sent = s.sink.commands.count
        s.player.addToQueue(album(4, count: 1))
        #expect(s.sink.commands.count == sent)
    }

    @Test("VIN-010: the setting also applies to what is playing")
    func changing() async {
        let s = setup(pauses: false)
        s.player.play(album(1, count: 4))
        s.player.setPausesBetweenSides(true)
        #expect(s.sink.commands.last == .seek(run: 2, titles: ["T0", "T1"], to: 0))
        s.player.setPausesBetweenSides(false)
        #expect(s.sink.commands.last == .append(["T2", "T3"]))
        #expect(Player(sink: FakeSink(), devices: s.devices, defaults: s.defaults).pausesBetweenSides == false)
    }

    @Test("VIN-010: another output or level while waiting starts nothing")
    func stillWaiting() async {
        let s = setup()
        s.player.play(album(1, count: 4))
        s.send(.finished)
        #expect(await eventually { s.player.isWaitingToTurn })
        s.player.selectOutput("b")
        s.player.setNormalization(.init(mode: .integratedLoudness))
        s.player.setPausesBetweenSides(false)
        #expect(s.player.isWaitingToTurn)
        #expect(!s.sink.commands.contains { if case .seek = $0 { true } else { false } })
        s.player.turnOver()
        #expect(titles(s.sink.commands.last) == ["T2", "T3"])
    }
}
