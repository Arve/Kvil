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

@MainActor
struct ListenJourneyTests {
    @Test("REC-015: the library knows which album was left early, and which played to its end")
    func journey() async throws {
        let rig = try Rig()
        for i in 1...3 {
            try rig.level("One/\(i).aiff", 0.1, frames: 300_000, tags("One", i))
            try rig.level("Two/\(i).aiff", 0.1, tags("Two", i))
        }
        await rig.scan(6)
        let session = AppSession(model: rig.model, player: rig.player, media: NoMedia(), sleep: SleepGuard())
        rig.output.hold(at: 2_000)  // So that no track ends.
        await session.play(try #require(rig.albums("One").first))
        #expect(await eventually { rig.output.left.count >= 2_000 })
        await session.play(try #require(rig.albums("Two").first))
        rig.output.hold(at: .max)
        await rig.waitForEnd()

        let store = try LibraryStore(path: rig.folder.appending(path: "db/Library.sqlite").path)
        var listens: [AlbumListen] = []
        for _ in 0..<500 where listens.last?.ending == nil {
            try await Task.sleep(for: .milliseconds(10))
            listens = try await store.listens()
        }
        #expect(listens.map(\.album) == ["One", "Two"].map { rig.albums($0).first?.id })
        #expect(listens.map(\.ending) == ["left", "finished"])
        #expect(listens.map(\.finishedTracks) == [0, 3])
    }
}
