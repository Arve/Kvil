import Foundation
import Testing

@testable import KvilPlayback

/// What the player tells about how albums are listened to.
@MainActor
private final class Setup {
    let sink = FakeSink()
    let devices = FakeDevices()
    let suite = "kvil-test-\(UUID())"
    let player: Player
    var reports: [Listen] = []
    private var run: Int { sink.commands.count { if case .start = $0 { true } else { false } } }

    init() {
        player = Player(
            sink: sink, devices: devices, defaults: UserDefaults(suiteName: suite)!,
            settleTime: .milliseconds(100))
        player.onListen = { [unowned self] in reports.append($0) }
    }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    /// The last state of each listen, in order.
    var listens: [Listen] {
        reports.reduce(into: []) { all, new in
            if let index = all.firstIndex(where: { $0.id == new.id }) { all[index] = new } else { all.append(new) }
        }
    }
    var summary: [String] {
        listens.map {
            "\($0.track) \($0.start) \($0.firstIndex)-\($0.lastIndex)/\($0.trackCount) "
                + "\($0.finishedTracks) \($0.end?.rawValue ?? "-")"
        }
    }
    func reaches(_ track: Int, entry: Int? = nil) async {
        let entry = entry ?? player.queue.current!.id
        sink.continuation.yield(
            SinkEvent(run: run, kind: .started(.init(entry: entry, track: track))))
        _ = await eventually {
            self.player.queue.current?.id == entry && self.player.queue.trackIndex == track
        }
        // A start of the track that is current already changes nothing that can be waited for.
        try? await Task.sleep(for: .milliseconds(30))
    }
    func send(_ kind: SinkEvent.Kind) { sink.continuation.yield(SinkEvent(run: run, kind: kind)) }
}

@MainActor
@Suite("How albums are listened to")
struct ListenTests {
    @Test("REC-015: an album left during its first song is told about")
    func leftAtFirst() async {
        let s = Setup()
        s.player.play(album(1, count: 9))
        await s.reaches(0)
        #expect(s.summary == ["100 chosen 0-0/9 0 -"])
        s.player.play(album(2, count: 3))
        #expect(s.summary == ["100 chosen 0-0/9 0 left", "200 chosen 0-0/3 0 -"])
    }

    @Test("REC-015: songs that ended are counted, and those skipped are not")
    func leftAtThird() async {
        let s = Setup()
        s.player.play(album(1, count: 9))
        await s.reaches(0)
        await s.reaches(1)
        s.player.next()
        s.player.togglePlay()  // Paused, and never continued.
        s.player.play(album(2, count: 3), at: 1)
        #expect(s.summary == ["100 chosen 0-2/9 1 left", "201 chosen 1-1/3 0 -"])
    }

    @Test("Another song of the same album is the same listen, and so is a pause")
    func sameAlbum() async {
        let s = Setup()
        s.player.play(album(1, count: 9))
        await s.reaches(0)
        s.player.togglePlay()
        s.player.togglePlay()
        s.player.play(album(1, count: 9), at: 5)
        s.player.previous()
        #expect(s.summary == ["100 chosen 0-4/9 0 -"])
    }

    @Test("An album that plays to its end is finished, and the queued one begins")
    func finished() async {
        let s = Setup()
        s.player.play(album(1, count: 2))
        s.player.addToQueue(album(2, count: 2))
        await s.reaches(0)
        await s.reaches(1)
        await s.reaches(0, entry: s.player.queue.upcoming[0].id)
        #expect(s.summary == ["100 chosen 0-1/2 2 finished", "200 queue 0-0/2 0 -"])
        await s.reaches(1)
        s.send(.finished)
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.summary.last == "200 queue 0-1/2 2 finished")
        // The same album once more is a new listen.
        s.player.play(album(2, count: 2))
        #expect(s.listens.count == 3)
    }

    @Test("Skipping past the last song leaves the album")
    func skipped() {
        let s = Setup()
        s.player.play(album(1, count: 1))
        s.player.addToQueue(album(2, count: 1))
        s.player.next()
        s.player.next()
        #expect(s.player.state == .stopped)
        #expect(s.summary == ["100 chosen 0-0/1 0 left", "200 queue 0-0/1 0 left"])
    }

    @Test("Something that the user did not choose is an interruption, and Play goes on with a new listen",
        arguments: [SinkEvent.Kind.takenOver, .stopped, .folderUnavailable(name: "Music"), .networkUnavailable])
    func interrupted(_ kind: SinkEvent.Kind) async {
        let s = Setup()
        s.player.play(album(1, count: 3))
        await s.reaches(1)
        s.send(kind)
        #expect(await eventually { s.player.state == .stopped })
        s.player.togglePlay()
        #expect(s.summary == ["100 chosen 0-1/3 0 interrupted", "101 continued 1-1/3 0 -"])
    }

    @Test("A queue from before Kvil was closed is no listen until Play")
    func restored() {
        let s = Setup()
        s.player.restore(current: album(1, count: 4), at: 2, upcoming: [])
        #expect(s.reports.isEmpty)
        s.player.togglePlay()
        #expect(s.summary == ["102 continued 2-2/4 0 -"])
    }

    @Test("VIN-010: turning the record is the same listen")
    func sides() async {
        let s = Setup()
        s.player.sideEnds = { _ in [1] }
        s.player.setPausesBetweenSides(true)
        s.player.play(album(1, count: 4))
        await s.reaches(0)
        await s.reaches(1)
        s.send(.finished)
        #expect(await eventually { s.player.isWaitingToTurn })
        s.player.turnOver()
        #expect(s.summary == ["100 chosen 0-2/4 2 -"])
    }
}
