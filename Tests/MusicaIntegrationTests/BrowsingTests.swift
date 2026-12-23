import Foundation
import MusicaLibrary
import Testing

@testable import MusicaPlayback
@testable import MusicaUI

@MainActor
private final class FakeMediaCenter: MediaCenter {
    var send: (@MainActor (MediaCommand) -> Void)?
    var shown: [MediaInfo?] = []
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) { send = handle }
    func show(_ info: MediaInfo?) { shown.append(info) }
}

@MainActor
struct BrowsingTests {
    private func setup() async throws -> (Rig, AppSession, FakeMediaCenter) {
        let rig = try Rig()
        for i in 1...3 { try rig.level("One/\(i).aiff", 0.1, tags("One", i)) }
        for i in 1...2 { try rig.level("Two/\(i).aiff", 0.2, tags("Two", i, albumArtist: "Eva")) }
        let media = FakeMediaCenter()
        let session = AppSession(
            model: rig.model, player: rig.player, media: media, sleep: SleepGuard())
        await rig.scan(5)
        return (rig, session, media)
    }

    @Test("UI-003, UI-023: an album is recently played once a track has played to its end")
    func recentlyPlayed() async throws {
        let (rig, session, _) = try await setup()
        rig.output.hold(at: 10_000)  // Partway into the first track
        await session.play(try #require(rig.albums("One").first))
        #expect(await eventually { rig.output.left.count >= 10_000 })
        rig.player.next()
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.albums("One").first?.lastPlayed == nil)

        rig.output.hold(at: .max)
        await rig.waitForEnd()
        #expect(await eventually { rig.albums("One").first?.lastPlayed != nil })
        #expect(rig.albums("Two").first?.lastPlayed == nil)
    }

    @Test("PLAY-003: playing from the grid opens the album")
    func playOpens() async throws {
        let (rig, session, _) = try await setup()
        let album = try #require(rig.albums("Two").first)
        session.browser.isNowPlaying = true
        await session.play(album)
        #expect(session.browser.path == [.album(album.id)])
        #expect(!session.browser.isNowPlaying)
        #expect(rig.player.queue.current?.album.title == "Two")
    }

    @Test("SRCH-002, SRCH-004: choosing a track opens its album, plays nothing and is remembered")
    func search() async throws {
        let (rig, session, _) = try await setup()
        session.browser.searchText = "track 2"
        let results = try await rig.model.search("track 2")
        #expect(results.tracks.count == 2)
        let hit = results.tracks[1]
        guard case .track(let track) = hit else {
            Issue.record("Expected a track")
            return
        }
        session.choose(hit)
        #expect(session.browser.path == [.album(track.albumID!, track: track.id)])
        #expect(rig.player.state == .stopped && rig.player.queue.upcoming.isEmpty)
        for _ in 0..<100 where try await rig.model.search("track 2").top != hit {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await rig.model.search("track 2").top == hit)
    }

    @Test("AUD-010, KEY-003, PLAY-001: media keys control the player, and Control Center follows")
    func mediaKeys() async throws {
        let (rig, session, media) = try await setup()
        rig.output.hold(at: 1_000)
        media.send?(.togglePlay)
        #expect(rig.player.state == .stopped)  // Nothing to play yet
        await session.play(try #require(rig.albums("One").first))
        #expect(
            await eventually {
                media.shown.last
                    == MediaInfo(title: "Track 1", artist: "Jan", album: "One", isPlaying: true)
            })
        media.send?(.play)
        #expect(rig.player.state == .playing)
        media.send?(.pause)
        #expect(await eventually { media.shown.last??.isPlaying == false })
        media.send?(.next)
        #expect(await eventually { media.shown.last??.title == "Track 2" })
        media.send?(.previous)
        #expect(rig.player.queue.trackIndex == 0)
        rig.output.hold(at: .max)
        await rig.waitForEnd()
        #expect(await eventually { media.shown.last == .some(nil) })
    }

    @Test("Space, volume keys and typing reach the right place")
    func keys() async throws {
        let (rig, session, _) = try await setup()
        #expect(!session.handle(" ", isEditing: false))
        rig.output.hold(at: 1_000)
        await session.play(try #require(rig.albums("One").first))
        #expect(session.handle(" ", isEditing: false))
        #expect(rig.player.state == .paused)
        #expect(!session.handle(" ", isEditing: true))
        session.browser.isNowPlaying = true
        #expect(session.handle("\u{F701}", isEditing: false))
        #expect(abs(rig.player.volume - 0.95) < 0.0001)
        rig.player.next()
    }

    @Test("LIB-010, LIB-011: hidden music disappears from albums, search and playback")
    func filters() async throws {
        let (rig, _, _) = try await setup()
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/Audio/cover.mp3")
        for i in 1...2 {
            try FileManager.default.copyItem(at: fixture, to: rig.file("Lossy/0\(i) Song.mp3"))
        }
        rig.model.rescan()
        #expect(await eventually { rig.model.albums.count == 3 })
        rig.model.filter.hidesLossy = true
        #expect(await eventually { rig.model.albums.count == 2 })
        #expect(try await rig.model.search("song").isEmpty)
        rig.model.filter.hidesLossy = false
        #expect(await eventually { rig.model.albums.count == 3 })
    }

    @Test("UI-004, UI-001: albums are grouped by artist and genre, unknown last")
    func groups() async throws {
        let (rig, _, _) = try await setup()
        #expect(AlbumGroup.artists(rig.model.albums).map(\.name) == ["Eva", "Jan"])
        #expect(AlbumGroup.genres(rig.model.albums).map(\.name) == ["No genre"])
        let album = try #require(rig.albums("One").first)
        rig.model.setFavorite(album, true)
        #expect(await eventually { rig.albums("One").first?.isFavorite == true })
    }
}
