import Foundation
import MusicaLibrary
import Testing

@testable import MusicaPlayback
@testable import MusicaUI

@MainActor
private final class NoMediaCenter: MediaCenter {
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) {}
    func show(_ info: MediaInfo?) {}
    func connectSeeking(_ handle: @escaping @MainActor (Double) -> Void) {}
    func showPosition(_ position: MediaPosition?) {}
}

@MainActor
struct OrganisingJourneyTests {
    private func setup() async throws -> (Rig, AppSession) {
        let rig = try Rig()
        for name in ["One", "Two"] {
            for i in 1...2 { try rig.level("Jan/\(name)/\(i).aiff", 0.1, tags(name, i)) }
        }
        let session = AppSession(
            model: rig.model, player: rig.player, media: NoMediaCenter(), sleep: SleepGuard())
        await rig.scan(4)
        session.browser.setTree(try #require(await rig.model.folderTree()))
        return (rig, session)
    }

    private func bytes(_ rig: Rig) throws -> [String: Data] {
        let music = rig.folder.appending(path: "music")
        var result: [String: Data] = [:]
        for name in try FileManager.default.subpathsOfDirectory(atPath: music.path)
        where name.hasSuffix(".aiff") {
            result[name] = try Data(contentsOf: music.appending(path: name))
        }
        return result
    }

    @Test("UI-012, UI-014: folders below the selected one are confirmed, joined and set free again")
    func grouping() async throws {
        let (rig, session) = try await setup()
        let before = try bytes(rig)
        let artist = rig.folder.appending(path: "music/Jan").path
        session.group([artist], as: .sameAlbum)
        let request = try #require(session.browser.groupingRequest)
        #expect(request.included.count == 2)
        #expect(rig.model.albums.count == 2)  // Nothing happens before the answer.
        rig.model.group(request)
        #expect(await eventually { rig.model.albums.map(\.trackCount) == [4] })

        let tree = try #require(await rig.model.folderTree())
        #expect(tree.nodes[artist + "/One"]?.mark?.folders.count == 2)
        session.group([artist + "/One", artist + "/Two"], as: nil)  // Selected directly.
        #expect(await eventually { rig.model.albums.count == 2 })
        #expect(try bytes(rig) == before)
    }

    @Test("META-002, UI-013: a track is corrected, shown on its page again, and found in its folder")
    func editing() async throws {
        let (rig, session) = try await setup()
        let before = try bytes(rig)
        let album = try #require(rig.albums("One").first)
        let track = try #require(await rig.model.tracks(album).first)
        let revision = rig.model.revision
        await session.editInfo([track.id])
        let editor = try #require(session.editor)
        editor.setText("Corrected", .title)
        session.saveEditor()
        #expect(session.editor == nil)
        // Only a title changed, so the counts are the same, but pages must load again.
        #expect(await eventually { rig.model.revision > revision })
        #expect(await rig.model.tracks(album).first?.title == "Corrected")

        session.showFolder(of: [track])
        #expect(session.browser.section == .folders)
        let contents = await rig.model.contents(session.browser.selectedFolders)
        #expect(contents.map { $0.album?.title } == ["One"])
        #expect(contents.first?.tracks.count == 2)
        #expect(try bytes(rig) == before)
    }

    @Test("META-002: editing an album also corrects the tracks that the filters hide")
    func hidden() async throws {
        let (rig, session) = try await setup()
        let album = try #require(rig.albums("One").first)
        rig.model.filter = LibraryFilter(hidesLossy: true, hidesSingles: true)
        await session.editInfo(album)
        #expect(session.editor?.tracks.count == 2)
        session.editor?.setText("Folk", .genre)
        session.saveEditor()
        #expect(await eventually { rig.albums("One").first?.genres == ["Folk"] })
    }
}
