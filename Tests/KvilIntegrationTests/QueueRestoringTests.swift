import Foundation
import Testing

@testable import KvilLibrary
@testable import KvilPlayback
@testable import KvilUI

@MainActor private final class NoMedia: MediaCenter {
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) {}
    func show(_ info: MediaInfo?) {}
    func connectSeeking(_ handle: @escaping @MainActor (Double) -> Void) {}
    func showPosition(_ position: MediaPosition?) {}
}

/// Kvil is closed and opened again: a new player and session, with the same library and settings.
@MainActor
@Suite("The queue between launches")
struct QueueRestoringTests {
    private let rig: Rig
    private let defaults: UserDefaults
    private let suite = "kvil-test-\(UUID())"

    init() throws {
        rig = try Rig()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func launch() -> AppSession {
        AppSession(
            model: rig.model,
            player: Player(
                sink: rig.output.sink(), devices: rig.devices, defaults: defaults,
                settleTime: .milliseconds(100)),
            media: NoMedia(), sleep: SleepGuard(), defaults: defaults)
    }

    private func scan(_ titles: [String]) async throws {
        for title in titles {
            for track in 1...3 {
                try rig.level("\(title)/\(track).aiff", 0.1, frames: 300_000, tags(title, track))
            }
        }
        await rig.scan(titles.count * 3)
    }

    private func album(_ title: String) throws -> LibraryAlbum { try #require(rig.albums(title).first) }
    private func titles(_ session: AppSession) -> [String] { session.player.queue.entries.map(\.album.title) }
    private func saved() -> SavedQueue? {
        defaults.data(forKey: "playbackQueue").flatMap { try? JSONDecoder().decode(SavedQueue.self, from: $0) }
    }
    private func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    /// Plays "One" from its second track, with "Two" and "Three" queued.
    private func listen() async throws {
        try await scan(["One", "Two", "Three"])
        rig.output.hold(at: 2_000)  // So that no track ends.
        let session = launch()
        let tracks = await rig.model.tracks(try album("One"))
        await session.play(try album("One"), from: tracks[1].id)
        await session.addToQueue(try album("Two"))
        await session.addToQueue(try album("Three"))
        #expect(await eventually { saved() == SavedQueue(session.player.queue) })
        #expect(saved()?.upcoming.count == 2 && saved()?.track == tracks[1].id)
    }

    @Test("QUE-003: the album, its track and the queued albums are back, and wait for Play")
    func restored() async throws {
        defer { cleanUp() }
        try await listen()
        let session = launch()
        #expect(await eventually { !session.player.queue.entries.isEmpty })
        #expect(titles(session) == ["One", "Two", "Three"])
        #expect(session.player.queue.currentTrack?.title == "Track 2")
        #expect(session.player.state == .stopped && session.player.canPlay)
        session.player.togglePlay()
        #expect(session.player.state == .playing)
        #expect(session.player.queue.currentTrack?.title == "Track 2")
        session.player.next()
        session.player.next()
        #expect(session.player.queue.current?.album.title == "Two")
        #expect(await eventually { saved()?.current?.title == "Two" && saved()?.upcoming.count == 1 })
    }

    @Test("QUE-003: an album whose files are gone is not restored, and a missing track is passed over")
    func gone() async throws {
        defer { cleanUp() }
        try await listen()
        try FileManager.default.removeItem(at: rig.folder.appending(path: "music/Two"))
        try FileManager.default.removeItem(at: rig.folder.appending(path: "music/One/2.aiff"))
        rig.model.rescan()
        #expect(await eventually { rig.albums("Two").isEmpty && rig.albums("One").first?.trackCount == 2 })
        let session = launch()
        #expect(await eventually { !session.player.queue.entries.isEmpty })
        #expect(titles(session) == ["One", "Three"])
        #expect(session.queueNotice.titles == ["Two"])
        #expect(session.queueNotice.text == "“Two” is no longer in the library and was removed from the queue.")
        session.queueNotice.dismiss()
        #expect(session.queueNotice.text == nil && session.queueNotice.titles == ["Two"])
        #expect(session.player.queue.currentTrack?.title == "Track 3")
    }

    @Test("QUE-003: albums of an offline folder, and those that the filters hide, are restored")
    func offline() async throws {
        defer {
            cleanUp()
            rig.model.filter = LibraryFilter()
        }
        try await listen()
        let music = rig.folder.appending(path: "music")
        try FileManager.default.moveItem(at: music, to: rig.folder.appending(path: "away"))
        rig.model.rescan()
        #expect(await eventually { rig.model.snapshot.roots.first?.isOnline == false })
        rig.model.filter.hidesSingles = true
        let session = launch()
        #expect(await eventually { titles(session) == ["One", "Two", "Three"] })
        try await Task.sleep(for: .milliseconds(300))
        #expect(titles(session).count == 3 && session.queueNotice.titles.isEmpty)
    }

    @Test("QUE-003: files that went away while Kvil was closed are noticed after it opens")
    func goneWhileClosed() async throws {
        defer { cleanUp() }
        try await listen()
        try FileManager.default.removeItem(at: rig.folder.appending(path: "music/Two"))
        let session = launch()
        #expect(await eventually { session.queueNotice.titles == ["Two"] })
        #expect(titles(session) == ["One", "Three"])
    }

    @Test("QUE-003: queued albums that are gone leave at once, and the playing one when it stops")
    func goneWhilePlaying() async throws {
        defer { cleanUp() }
        try await scan(["One", "Two", "Three"])
        rig.output.hold(at: 2_000)
        let session = launch()
        await session.play(try album("One"))
        await session.addToQueue(try album("Two"))
        await session.addToQueue(try album("Three"))
        func delete(_ title: String) throws {
            try FileManager.default.removeItem(at: rig.folder.appending(path: "music/\(title)"))
            rig.model.rescan()
        }
        try delete("Two")
        #expect(await eventually { titles(session) == ["One", "Three"] })
        #expect(session.player.state == .playing && session.queueNotice.titles == ["Two"])

        // Together with the playing one: neither is taken out while the music goes on.
        try FileManager.default.removeItem(at: rig.folder.appending(path: "music/Three"))
        try delete("One")
        #expect(await eventually { rig.model.albums.isEmpty && rig.model.snapshot.scan == nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(session.player.state == .playing && titles(session) == ["One", "Three"])
        rig.output.hold(at: .max)
        #expect(await eventually { titles(session).isEmpty })
        #expect(session.player.state == .stopped && session.queueNotice.titles == ["Two", "One", "Three"])
    }

    @Test("QUE-003: albums of a music folder that the user removes leave the queue")
    func removedFolder() async throws {
        defer { cleanUp() }
        try await listen()
        let session = launch()
        #expect(await eventually { titles(session).count == 3 })
        rig.model.removeFolder(try #require(rig.model.snapshot.roots.first))
        #expect(await eventually { titles(session).isEmpty })
        #expect(session.queueNotice.titles == ["One", "Two", "Three"])
        #expect(
            session.queueNotice.text
                == "No longer in the library, and removed from the queue: One, Two, Three.")
        #expect(!session.player.canPlay)
    }

    @Test("QUE-003: what the user plays before the queue is back is kept instead")
    func faster() async throws {
        defer { cleanUp() }
        try await listen()
        let session = launch()
        session.player.play(try await rig.playable("Three"))
        #expect(await eventually { saved()?.current?.title == "Three" })
        #expect(titles(session) == ["Three"])
    }

    @Test("QUE-003: after the last track there is nothing to restore")
    func finished() async throws {
        defer { cleanUp() }
        try rig.level("Short/1.aiff", 0.1, frames: 4_000, tags("Short", 1))
        try rig.level("Short/2.aiff", 0.1, frames: 4_000, tags("Short", 2))
        await rig.scan(2)
        let session = launch()
        await session.play(try album("Short"))
        #expect(await eventually { session.player.state == .stopped })
        #expect(await eventually { saved() != nil && saved()?.current == nil && saved()?.upcoming == [] })
    }
}
