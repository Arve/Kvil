import Foundation
import KvilNetwork
import Testing

@testable import KvilPlayback

/// The real player, WiiM output and file server, with a fake WiiM and a fake local output.
@MainActor
private final class Living {
    let wiim: FakeWiiM
    let local = FakeSink()
    let devices = FakeDevices()
    let suite = "kvil-test-\(UUID())"
    let defaults: UserDefaults
    private(set) var player: Player
    let folder = FileManager.default.temporaryDirectory.appending(path: "kvil-\(UUID())/Album")

    /// `lost` is how long a device in use may be silent. Longer than a busy computer needs.
    init(
        selects: Bool = true, lost: Duration = .milliseconds(1_500), slowLoad: Duration = .seconds(2)
    ) async throws {
        wiim = try await FakeWiiM()
        defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        player = Self.makePlayer(local, devices, defaults, wiim, lost: lost, slowLoad: slowLoad)
        if selects {
            player.selectOutput(FakeWiiM.id)
            #expect(await eventually { self.player.isVolumeKnown })
        }
    }
    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    static func makePlayer(
        _ local: FakeSink, _ devices: FakeDevices, _ defaults: UserDefaults, _ wiim: FakeWiiM,
        poll: Duration = .milliseconds(20), stop: Duration = .milliseconds(150),
        lost: Duration = .milliseconds(1_500), slowLoad: Duration = .seconds(2)
    ) -> Player {
        Player(
            sink: local, devices: devices, defaults: defaults, settleTime: .milliseconds(50),
            network: WiiMSink(
                directory: wiim,
                timing: .init(
                    poll: poll, quickPoll: .milliseconds(10),
                    settle: .milliseconds(80), load: .milliseconds(500), slowLoad: slowLoad,
                    stop: stop, lost: lost, idleLost: .milliseconds(1_500))))
    }

    /// The files hold recognisable bytes, because a WiiM gets them as they are.
    func album(_ id: Int64, _ names: [String], loudness: Loudness? = nil) throws -> PlayableAlbum {
        PlayableAlbum(
            id: id, title: "Album \(id)", artist: "Artist",
            tracks: try names.enumerated().map { index, name in
                let url = folder.appending(path: "\(id)-\(name)")
                try Data("content of \(id)-\(name)".utf8).write(to: url)
                return PlayableTrack(
                    id: id * 100 + Int64(index), url: url, title: "\(id)-\(index)", duration: 50)
            }, loudness: loudness)
    }
    func starts(_ album: PlayableAlbum, at index: Int = 0) async -> Bool {
        player.play(album, at: index)
        guard await eventually({ self.wiim.now.status == "play" }) else { return false }
        wiim.change { $0.seconds = 10 }
        return await eventually {
            self.player.queue.currentTrack == album.tracks[index] && self.player.position >= 10
        }
    }
    func settle() async { try? await Task.sleep(for: .milliseconds(200)) }
}

@MainActor
struct WiiMTests {
    @Test("WIIM-008, WIIM-009, WIIM-020, AUD-003: original files, as one playlist")
    func playsAlbum() async throws {
        let s = try await Living()
        s.player.setNormalization(.init(mode: .integratedLoudness))
        s.player.setCovers { Data("cover \($0)".utf8) }
        let album = try s.album(1, ["a.flac", "b.m4a"], loudness: .init(loudest: -6, peak: 0))
        #expect(await s.starts(album))
        #expect(s.wiim.now.track?.content == Data("content of 1-a.flac".utf8))
        #expect(s.wiim.now.list.last?.content == Data("content of 1-b.m4a".utf8))
        #expect(s.wiim.now.track?.album == "Album 1")
        let cover = try #require(s.wiim.now.track?.cover.flatMap(URL.init(string:)))
        #expect(try await URLSession.shared.data(from: cover).0 == Data("cover 1".utf8))
        #expect(!s.local.commands.contains { if case .start = $0 { true } else { false } })

        s.wiim.finishTrack()
        #expect(await eventually { s.player.queue.trackIndex == 1 })
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { s.player.position > 48 })
        s.wiim.finishTrack()
        #expect(await eventually { s.player.state == .stopped && s.player.queue.current == nil })
        #expect(s.wiim.now.commands == ["list 1-0,1-1", "play 1"])
        #expect(s.player.notice == nil)
    }

    @Test("VIN-010: the WiiM gets one side at a time, also when the setting changes")
    func sides() async throws {
        let s = try await Living()
        s.player.sideEnds = { _ in [0] }
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.player.setPausesBetweenSides(true)
        #expect(await eventually { s.wiim.now.list.map(\.title) == ["1-0"] })
        // It goes on where it was.
        #expect(await eventually { s.wiim.now.commands.last?.hasPrefix("seek") == true && s.player.position >= 10 })
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { s.player.position > 48 })
        s.wiim.finishTrack()
        #expect(await eventually { s.player.isWaitingToTurn })
        await s.settle()
        #expect(s.player.state == .paused && s.wiim.now.status == "stop")
        s.player.turnOver()
        #expect(await eventually { s.wiim.now.status == "play" && s.wiim.now.track?.title == "1-1" })
        #expect(s.player.queue.trackIndex == 1)
    }

    @Test("AUD-003: a moment of silence between tracks is not a stop")
    func pauseBetweenTracks() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.wiim.change { ($0.seconds, $0.status) = (49, "play") }
        #expect(await eventually { s.player.position > 48 })
        s.wiim.change { $0.status = "stop" }
        try await Task.sleep(for: .milliseconds(80))
        s.wiim.finishTrack()
        #expect(await eventually { s.player.queue.trackIndex == 1 })
        await s.settle()
        #expect(s.player.state == .playing)
        #expect(s.wiim.now.commands == ["list 1-0,1-1", "play 1"])
    }

    @Test("PLAY-001, PLAY-004: moving within an album keeps the playlist")
    func jumping() async throws {
        let s = try await Living()
        let album = try s.album(1, ["a.flac", "b.flac", "c.flac"])
        #expect(await s.starts(album, at: 1))
        s.player.previous()
        #expect(await eventually { s.wiim.now.commands.last == "play 1" })
        await s.settle()
        #expect(s.player.queue.trackIndex == 0 && s.player.state == .playing)
        s.player.next()
        s.player.next()
        #expect(await eventually { s.wiim.now.commands.last == "play 3" })
        await s.settle()
        #expect(s.player.queue.trackIndex == 2 && s.player.notice == nil)
        // The remote control can go anywhere too.
        s.wiim.change { $0.play(0) }
        #expect(await eventually { s.player.queue.trackIndex == 0 })
        #expect(s.wiim.now.commands.filter { $0.hasPrefix("list") } == ["list 1-0,1-1,1-2"])
    }

    @Test("QUE-003: going back from a queued album restarts that album")
    func backIntoOldAlbum() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac"])))
        s.player.addToQueue(try s.album(2, ["a.flac"]))
        #expect(await eventually { s.wiim.now.list.count == 2 })
        await s.settle()
        s.wiim.finishTrack()
        #expect(await eventually { s.player.queue.current?.album.id == 2 })
        s.wiim.change { $0.play(0) }
        #expect(await eventually { s.wiim.now.commands.last == "play 2" })
        await s.settle()
        #expect(s.player.queue.current?.album.id == 2 && s.wiim.now.track?.title == "2-0")
    }

    @Test("QUE-002: a device set to repeat does not start over")
    func noRepeat() async throws {
        let s = try await Living()
        s.wiim.change { $0.repeats = true }
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"]), at: 1))
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { s.player.position > 48 })
        s.wiim.finishTrack()
        #expect(await eventually { s.player.state == .stopped && s.player.queue.current == nil })
        #expect(s.wiim.now.commands.last == "stop")
    }

    @Test("WIIM-007: without an address, the title tells which track plays")
    func noAddress() async throws {
        let s = try await Living()
        s.wiim.change { $0.hidesAddress = true }
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.wiim.finishTrack()
        #expect(await eventually { s.player.queue.trackIndex == 1 })
    }

    @Test("QUE-001: an album queued while playing is added to the playlist", arguments: [false, true])
    func queued(refuses: Bool) async throws {
        let s = try await Living()
        s.wiim.change { $0.refusesMore = refuses }
        #expect(await s.starts(try s.album(1, ["a.flac"])))
        s.player.addToQueue(try s.album(2, ["a.flac"]))
        if refuses {
            await s.settle()
        } else {
            #expect(await eventually { s.wiim.now.commands.last == "add 2-0" })
        }
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { s.player.position > 48 })
        s.wiim.finishTrack()
        #expect(await eventually {
            s.player.queue.current?.album.id == 2 && s.wiim.now.track?.title == "2-0"
        })
    }

    @Test("AUD-003: a queued album that the device did not take starts without a long wait")
    func refusedAlbum() async throws {
        let s = try await Living(selects: false)
        s.wiim.change { $0.refusesMore = true }
        let player = Living.makePlayer(s.local, s.devices, s.defaults, s.wiim, stop: .seconds(20))
        player.selectOutput(FakeWiiM.id)
        #expect(await eventually { player.isVolumeKnown })
        player.play(try s.album(1, ["a.flac"]))
        #expect(await eventually { player.state == .playing && s.wiim.now.status == "play" })
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { player.position >= 49 })
        player.addToQueue(try s.album(2, ["a.flac", "b.flac"]))
        await s.settle()
        s.wiim.finishTrack()
        #expect(await eventually { s.wiim.now.track?.title == "2-0" && s.wiim.now.status == "play" })
        #expect(player.state == .playing)
    }

    @Test("AUD-003, WIIM-007: a track that ends between two answers from the device has ended")
    func endsBetweenAnswers() async throws {
        let s = try await Living()
        s.wiim.change { $0.refusesMore = true }
        #expect(await s.starts(try s.album(1, ["a.flac"])))
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { s.player.position >= 49 })
        s.player.addToQueue(try s.album(2, ["a.flac"]))
        await s.settle()
        s.wiim.change { $0.endsAfterStatus = true }
        #expect(await eventually { s.wiim.now.track?.title == "2-0" && s.wiim.now.status == "play" })
        #expect(s.player.state == .playing)
    }

    @Test("WIIM-011, WIIM-012, WIIM-015: the volume is read from the device and followed")
    func volume() async throws {
        let s = try await Living(selects: false)
        s.wiim.change { $0.isGone = true }
        s.player.selectOutput(FakeWiiM.id)
        #expect(!s.player.isVolumeKnown)
        s.player.setVolume(0.9)
        s.wiim.change { $0.isGone = false }
        #expect(await eventually { s.player.isVolumeKnown })
        #expect(s.player.volume == 0.25)
        s.wiim.change { $0.volume = 40 }
        #expect(await eventually { s.player.volume == 0.4 })
        s.player.setVolume(0.3)
        #expect(await eventually { s.wiim.now.volume == 30 })
        await s.settle()
        #expect(s.player.volume == 0.3)
        #expect(s.wiim.now.commands == ["volume 30"])
        s.player.selectOutput(nil)
        #expect(s.player.isVolumeKnown && s.player.volume == 1)
    }

    @Test("WIIM-013, WIIM-025: the maximum holds, and is applied when music starts")
    func maximum() async throws {
        let s = try await Living()
        #expect(s.player.maximumVolume == 1)
        s.player.setMaximumVolume(0.5, of: FakeWiiM.id)
        s.player.setVolume(0.8)
        #expect(await eventually { s.wiim.now.volume == 50 })
        s.wiim.change { $0.volume = 70 }
        #expect(await eventually { s.player.volume == 0.7 })
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        #expect(s.wiim.now.commands.prefix(3) == ["volume 50", "volume 50", "list 1-0,1-1"])
        // Somebody turns it up on the device. That is left alone, also for the next track.
        s.wiim.change { $0.volume = 60 }
        #expect(await eventually { s.player.volume == 0.6 })
        s.player.next()
        #expect(await eventually { s.wiim.now.track?.title == "1-1" })
        await s.settle()
        #expect(s.wiim.now.volume == 60)
        let again = Living.makePlayer(s.local, s.devices, s.defaults, s.wiim)
        #expect(again.maximumVolume(of: FakeWiiM.id) == 0.5)
    }

    @Test("WIIM-007: pausing, resuming and stopping on the device show in Kvil")
    func remoteControl() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        await s.settle()
        s.wiim.change { $0.status = "pause" }
        #expect(await eventually { s.player.state == .paused })
        s.wiim.change { $0.status = "play" }
        #expect(await eventually { s.player.state == .playing })
        await s.settle()
        s.wiim.change {
            $0.status = "stop"
            $0.track = nil
        }
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.queue.currentTrack?.title == "1-0")
        #expect(s.wiim.now.commands == ["list 1-0,1-1", "play 1"])
    }

    @Test("PLAY-001: pausing, seeking and skipping from Kvil")
    func transport() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.player.togglePlay()
        #expect(await eventually { s.wiim.now.status == "pause" })
        await s.settle()
        #expect(s.player.state == .paused)
        s.player.togglePlay()
        #expect(await eventually { s.wiim.now.status == "play" })
        s.player.seek(to: 30.7)
        #expect(await eventually { s.wiim.now.commands.last == "seek 00:00:30" })
        #expect(s.player.position >= 30)
        s.player.next()
        #expect(await eventually { s.wiim.now.track?.title == "1-1" && s.wiim.now.status == "play" })
        await s.settle()
        #expect(s.player.queue.trackIndex == 1 && s.player.state == .playing)
        #expect(s.wiim.now.commands.filter { $0.hasPrefix("list") } == ["list 1-0,1-1"])
    }

    @Test("WIIM-007: a pause so long that the device lets go continues at the same place")
    func longPause() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac"])))
        s.player.togglePlay()
        #expect(await eventually { s.wiim.now.status == "pause" })
        await s.settle()
        s.wiim.change { ($0.status, $0.track) = ("stop", nil) }
        await s.settle()
        #expect(s.player.state == .paused)
        s.player.togglePlay()
        #expect(await eventually { s.wiim.now.commands.last == "seek 00:00:10" })
    }

    @Test("WIIM-016, WIIM-026: another source is shown and never interrupted", arguments: [false, true])
    func takenOver(keepsAddress: Bool) async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        await s.settle()
        let commands = s.wiim.now.commands
        s.wiim.takeOver(mode: 31, keepsAddress: keepsAddress)
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice?.contains("Living Room") == true)
        #expect(await eventually { s.player.otherPlayback?.artist == "Them" })
        if !keepsAddress { #expect(s.player.otherPlayback?.title == "Their Song") }
        if !keepsAddress {
            await s.player.shutDown()
            #expect(s.wiim.now.commands == commands)
        }
    }

    @Test("WIIM-010, WIIM-024: a format the device does not play is skipped", arguments: [false, true])
    func unsupported(skipsByItself: Bool) async throws {
        let s = try await Living()
        s.wiim.change { ($0.unplayable, $0.skipsUnplayable) = (["caf"], skipsByItself) }
        s.player.play(try s.album(1, ["a.caf", "b.flac"]))
        #expect(await eventually { s.player.notice?.contains("1-0") == true })
        #expect(await eventually { s.player.queue.trackIndex == 1 && s.wiim.now.status == "play" })
        #expect(s.wiim.now.track?.content == Data("content of 1-b.flac".utf8))
    }

    @Test("If nothing at all starts, Kvil gives up")
    func nothingPlays() async throws {
        let s = try await Living()
        s.wiim.change { $0.unplayable = ["flac"] }
        s.player.play(try s.album(1, (0..<9).map { "\($0).flac" }))
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice?.contains("could not be started") == true)
    }

    @Test("AUD-015: a missing folder stops, a missing file is skipped")
    func missing() async throws {
        let s = try await Living()
        let album = try s.album(1, ["a.flac", "b.flac"])
        try FileManager.default.removeItem(at: album.tracks[0].url)
        s.player.play(album)
        #expect(await eventually { s.wiim.now.track?.title == "1-1" })
        try FileManager.default.removeItem(at: s.folder)
        s.player.previous()
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice?.contains("not available") == true)
    }

    @Test("WIIM-027: a device that is slow to start, but answers questions, is not lost",
        arguments: ["CreateQueue", "PlayQueueWithIndex"])
    func slowStart(_ action: String) async throws {
        let s = try await Living(slowLoad: .seconds(20))
        s.wiim.change { $0.stuck = [action] }
        s.player.play(try s.album(1, ["a.flac", "b.flac"]))
        // Longer than a device may be silent, and than Kvil waits for one answer.
        try await Task.sleep(for: .seconds(4))
        #expect(s.player.state == .playing && s.player.notice == nil)
        #expect(s.player.outputID == FakeWiiM.id)
        s.wiim.change { $0.stuck = [] }
        #expect(await eventually { s.wiim.now.status == "play" })
        s.wiim.change { $0.seconds = 10 }
        #expect(await eventually { s.player.position >= 10 })
        // The files are still there for it, and nothing was started twice.
        #expect(s.wiim.now.track?.content == Data("content of 1-a.flac".utf8))
        #expect(s.wiim.now.commands.filter { $0 == "play 1" }.count == 1)
        if action == "PlayQueueWithIndex" { #expect(s.wiim.now.commands == ["list 1-0,1-1", "play 1"]) }
    }

    @Test("WIIM-027: a device that never starts, but answers questions, is not called lost",
        arguments: ["CreateQueue", "PlayQueueWithIndex"])
    func neverStarts(_ action: String) async throws {
        let s = try await Living()
        s.wiim.change { $0.stuck = [action] }
        s.player.play(try s.album(1, ["a.flac", "b.flac"]))
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice == "Living Room could not be started. Playback stopped.")
        #expect(s.player.outputID == FakeWiiM.id)
        s.wiim.change { $0.stuck = [] }
    }

    @Test("WIIM-027: a device that disappears while it is slow to start is lost")
    func goneWhileStarting() async throws {
        let s = try await Living(slowLoad: .seconds(60))
        s.wiim.change { $0.stuck = ["PlayQueueWithIndex"] }
        s.player.play(try s.album(1, ["a.flac"]))
        #expect(await eventually { s.wiim.now.stuckRequests == 1 })
        s.wiim.change { $0.isGone = true }
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice == "Living Room stopped responding. Playback stopped.")
        s.wiim.change { $0.stuck = [] }
    }

    @Test("WIIM-027: a device that disappears is a lost output")
    func lost() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac"])))
        // Bonjour alone losing sight of it changes nothing.
        s.wiim.list([])
        await s.settle()
        #expect(s.player.state == .playing && s.player.outputID == FakeWiiM.id)
        s.wiim.change { $0.isGone = true }
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.outputID == "a" && s.player.selectedOutputID == nil)
        #expect(s.player.notice == "Living Room stopped responding. Playback stopped.")
    }

    @Test("WIIM-027: without a network, the notice blames the network and not the WiiM")
    func noNetwork() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.wiim.change { ($0.isGone, $0.hasNetwork) = (true, false) }
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.outputID == "a" && s.player.selectedOutputID == nil)
        #expect(s.player.notice == "This Mac lost its network connection. Playback stopped.")
    }

    @Test("WIIM-007: a change that the device reports shows at once, without asking all the time")
    func reports() async throws {
        let s = try await Living(selects: false)
        let player = Living.makePlayer(s.local, s.devices, s.defaults, s.wiim, poll: .seconds(2))
        player.selectOutput(FakeWiiM.id)
        #expect(await eventually { player.volume == 0.25 && !s.wiim.now.listeners.isEmpty })
        await s.settle()
        let questions = s.wiim.now.questions
        s.wiim.change { $0.volume = 40 }
        let start = ContinuousClock.now
        await s.wiim.notify()
        #expect(await eventually { player.volume == 0.4 })
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(s.wiim.now.questions == questions + 1)
    }

    @Test("WIIM-027: a short loss of the network while nothing plays is not a lost device")
    func shortLoss() async throws {
        // Shorter than the loss below, which a device in use would not survive.
        let s = try await Living(lost: .milliseconds(200))
        s.wiim.change { $0.isGone = true }
        try await Task.sleep(for: .milliseconds(300))
        #expect(s.player.outputID == FakeWiiM.id)
        s.wiim.change { ($0.isGone, $0.volume) = (false, 33) }
        #expect(await eventually { s.player.volume == 0.33 })
        s.wiim.change { $0.isGone = true }
        #expect(await eventually { s.player.outputID == "a" })
        #expect(s.player.notice == "Living Room stopped responding.")
    }

    @Test("WIIM-005: changing between a WiiM and this Mac continues at the same place")
    func switching() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.player.selectOutput("b")
        #expect(await eventually { s.wiim.now.commands.last == "stop" })
        guard case .seek(_, let titles, let seconds)? = s.local.commands.last else {
            Issue.record("Not continued on this Mac")
            return
        }
        #expect(titles == ["1-0", "1-1"] && seconds >= 10 && seconds < 15)
        s.player.selectOutput(FakeWiiM.id)
        #expect(await eventually { s.wiim.now.commands.last?.hasPrefix("seek") == true })
        #expect(s.wiim.now.commands.contains { $0.hasPrefix("seek 00:00:1") })
        #expect(s.local.commands.last == .stop)
    }

    @Test("WIIM-026: choosing a WiiM while paused does not disturb it")
    func switchingWhilePaused() async throws {
        let s = try await Living(selects: false)
        s.wiim.takeOver(mode: 31)
        s.player.play(try s.album(1, ["a.flac"]))
        s.player.togglePlay()
        s.player.selectOutput(FakeWiiM.id)
        #expect(await eventually { s.player.otherPlayback?.title == "Their Song" })
        #expect(s.player.state == .paused && s.wiim.now.commands.isEmpty)
        s.player.togglePlay()
        #expect(await eventually { s.wiim.now.track?.title == "1-0" })
    }

    @Test("WIIM-028: quitting stops the music")
    func quitting() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac"])))
        await s.player.shutDown()
        #expect(s.wiim.now.commands.last == "stop")
    }

    @Test("The WiiM used last is chosen again when it is found, unless music has started")
    func remembered() async throws {
        let s = try await Living()
        s.wiim.list([])
        let found = [FoundWiiM(id: FakeWiiM.id, name: "Living Room")]
        let second = Living.makePlayer(s.local, s.devices, s.defaults, s.wiim)
        #expect(second.outputID == "a")
        s.wiim.list(found)
        // The first player reads the same list of changes, so ask until one of them gets it.
        #expect(await eventually {
            s.wiim.list(found)
            return second.outputID == FakeWiiM.id
        })
    }

    @Test("WIIM-030: on an unknown network the user asks for a search, and choosing a WiiM remembers it")
    func unknownNetwork() async throws {
        let s = try await Living(selects: false)
        let found = s.wiim.devices
        s.wiim.change { $0.search = .waiting }
        s.wiim.list([])
        #expect(await eventually { s.player.deviceSearch == .waiting && s.player.networkOutputs.isEmpty })
        s.player.scanForDevices()
        s.wiim.list(found)
        #expect(await eventually {
            s.player.deviceSearch == .requested && s.player.networkOutputs.count == 1
        })
        #expect(!s.wiim.now.isRemembered)
        s.player.selectOutput(FakeWiiM.id)
        #expect(await eventually { s.wiim.now.isRemembered })
    }

    @Test("WIIM-027: a paused WiiM is let go when this Mac joins another network")
    func anotherNetwork() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac"])))
        s.player.togglePlay()
        #expect(await eventually { s.wiim.now.status == "pause" })
        // macOS changes addresses for a moment while it joins a network.
        s.wiim.change { $0.hasMoved = true }
        await s.settle()
        s.wiim.change { $0.hasMoved = false }
        try await Task.sleep(for: .seconds(2))
        #expect(s.player.state == .paused && s.player.outputID == FakeWiiM.id)
        // Even if something at the same address still answers.
        s.wiim.change { $0.hasMoved = true }
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.networkOutputs.isEmpty && s.player.outputID == "a")
        #expect(s.player.notice == "This Mac lost its network connection. Playback stopped.")
    }
}

/// What the device may do that it seldom does.
@MainActor
struct OddWiiMTests {
    @Test("WIIM-024: tracks that the device passes over during an album are told")
    func passedOver() async throws {
        let s = try await Living()
        s.wiim.change { ($0.unplayable, $0.skipsUnplayable) = (["caf"], true) }
        #expect(await s.starts(try s.album(1, ["a.flac", "b.caf", "c.flac"])))
        s.wiim.change { $0.seconds = 49 }
        #expect(await eventually { s.player.position > 48 })
        s.wiim.finishTrack()
        #expect(await eventually { s.player.queue.trackIndex == 2 })
        #expect(await eventually { s.player.notice?.contains("1-1") == true })
        #expect(s.player.state == .playing)
    }

    @Test("PLAY-004: pressing Next twice on the device is not a broken track")
    func nextTwice() async throws {
        let s = try await Living()
        #expect(await s.starts(try s.album(1, ["a.flac", "b.flac", "c.flac"])))
        s.wiim.change { $0.play(2) }
        #expect(await eventually { s.player.queue.trackIndex == 2 })
        await s.settle()
        #expect(s.player.notice == nil && s.player.state == .playing)
    }

    @Test("WIIM-024, AUD-015: if the folder is gone when a track does not start, that is the reason given")
    func folderGone() async throws {
        let s = try await Living()
        s.wiim.change { $0.unplayable = ["caf"] }
        s.player.play(try s.album(1, ["a.caf"]))
        #expect(await eventually { s.wiim.now.commands.last == "play 1" })
        try FileManager.default.removeItem(at: s.folder)
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice?.contains("not available") == true)
    }

    @Test("WIIM-027: a device that refuses the playlist is told as not started, and is not lost")
    func refused() async throws {
        let s = try await Living()
        s.wiim.change { $0.refusesLists = true }
        s.player.play(try s.album(1, ["a.flac"]))
        #expect(await eventually { s.player.state == .stopped })
        #expect(s.player.notice?.contains("could not be started") == true)
        #expect(s.player.outputID == FakeWiiM.id && s.wiim.now.commands.isEmpty)
        // It works again as soon as the device wants to.
        s.wiim.change { $0.refusesLists = false }
        #expect(await s.starts(try s.album(1, ["a.flac"])))
    }
}
