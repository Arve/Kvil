import Foundation
import Testing

@testable import KvilNetwork
@testable import KvilPlayback

/// What happens on a fake WiiM when the system ends the server that lends it the files.
@MainActor
struct WiiMServerLossTests {
    @Test("WIIM-008: the files can be fetched again under the same addresses, or are given anew")
    func loss() async throws {
        let wiim = try await FakeWiiM()
        let server = MediaServer()
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "kvil-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.flac")
        try Data("content".utf8).write(to: file)
        let player = Player(
            sink: FakeSink(), devices: FakeDevices(), defaults: UserDefaults(suiteName: suite)!,
            settleTime: .milliseconds(50),
            network: WiiMSink(
                directory: wiim, server: server,
                timing: .init(
                    poll: .milliseconds(20), quickPoll: .milliseconds(10), settle: .milliseconds(80),
                    load: .milliseconds(500), slowLoad: .seconds(2), stop: .milliseconds(150),
                    lost: .milliseconds(1_500), idleLost: .milliseconds(1_500))))
        player.selectOutput(FakeWiiM.id)
        #expect(await eventually { player.isVolumeKnown })
        player.play(PlayableAlbum(
            id: 1, title: "Album", artist: "Artist",
            tracks: [PlayableTrack(id: 1, url: file, title: "One", duration: 50)]))
        #expect(await eventually { wiim.now.status == "play" })
        wiim.change { $0.seconds = 10 }
        #expect(await eventually { player.position >= 10 })
        let address = try #require(wiim.now.track.flatMap { URL(string: $0.address) })
        let commands = wiim.now.commands

        let old = try #require(server.server.listener)
        old.cancel()
        // The output looks after it all the time.
        #expect(await eventually { server.server.listener.map { $0 !== old } == true })
        #expect(try await HTTPClient().request(address).body == Data("content".utf8))
        #expect(player.state == .playing && wiim.now.commands == commands, "The WiiM is left in peace")

        // Another port. The next thing the user does gives the WiiM addresses that work.
        server.stop()
        #expect(await eventually { server.server.listener != nil })
        try await Task.sleep(for: .milliseconds(100))
        #expect(player.state == .playing && wiim.now.commands == commands)
        player.seek(to: 20)
        #expect(await eventually { wiim.now.track.map { URL(string: $0.address) != address } == true })
        #expect(wiim.now.track?.content == Data("content".utf8) && player.notice == nil)
    }
}
