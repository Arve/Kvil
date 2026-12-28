import AppKit
import KvilLibrary
import SwiftUI
import Testing

@testable import KvilPlayback
@testable import KvilUI

@MainActor
private final class NoMediaCenter: MediaCenter {
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) {}
    func show(_ info: MediaInfo?) {}
    func connectSeeking(_ handle: @escaping @MainActor (Double) -> Void) {}
    func showPosition(_ position: MediaPosition?) {}
}

@MainActor
struct PlaybackBarTests {
    @Test("UI-037: the album in the playback bar is in the same place whether it plays or not", arguments: [false, true])
    func place(hasQueue: Bool) async throws {
        let rig = try Rig()
        for i in 1...3 { try rig.level("One/\(i).aiff", 0.1, tags("One", i)) }
        for i in 1...2 { try rig.level("Two/\(i).aiff", 0.2, tags("Two", i)) }
        let session = AppSession(
            model: rig.model, player: rig.player, media: NoMediaCenter(), sleep: SleepGuard())
        await rig.scan(5)
        let (one, two) = (try #require(rig.albums("One").first), try #require(rig.albums("Two").first))
        let current = PlaybackText.playable(one, await rig.model.tracks(one))
        let next = PlaybackText.playable(two, await rig.model.tracks(two))

        rig.player.restore(current: current, at: 0, upcoming: hasQueue ? [next] : [])
        let stopped = try #require(await Self.leftOfAlbumArt(session))
        #expect(rig.player.state == .stopped)
        rig.output.hold(at: 1_000)
        rig.player.togglePlay()
        #expect(await eventually { rig.player.state == .playing && rig.player.hasPosition })
        let playing = try #require(await Self.leftOfAlbumArt(session))
        #expect(stopped < 400)  // It was in the middle of the bar before.
        #expect(stopped == playing, "stopped at \(stopped), playing at \(playing)")
    }

    @Test("PLAY-008: Play starts where the position slider was moved to, and the next track from its start")
    func movedBeforePlay() async throws {
        let rig = try Rig()
        try rig.level("One/1.aiff", 0.1, tags("One", 1))  // Half a second each.
        try rig.level("One/2.aiff", 0.2, tags("One", 2))
        await rig.scan(2)
        let album = try #require(rig.albums("One").first)
        rig.player.restore(current: PlaybackText.playable(album, await rig.model.tracks(album)), at: 0, upcoming: [])
        rig.player.seek(to: 0.4)
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.player.state == .stopped && rig.output.starts == 0)
        rig.player.togglePlay()
        #expect(rig.player.state == .playing)
        await rig.waitForEnd()
        let first = rig.output.left.filter { abs($0 - 0.1) < 0.01 }.count
        let second = rig.output.left.filter { abs($0 - 0.2) < 0.01 }.count
        #expect(abs(first - 4_410) < 50, "\(first) frames of the first track")
        #expect(abs(second - 22_050) < 50, "\(second) frames of the second track")
    }

    /// The first colour from the left. Everything else to the left of the title is grey.
    private static func leftOfAlbumArt(_ session: AppSession) async -> Int? {
        for _ in 0..<100 {
            if let left = drawnLeft(session) { return left }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    /// Nil also when macOS has not made the glass ready yet. Then nothing is drawn.
    private static func drawnLeft(_ session: AppSession) -> Int? {
        let renderer = ImageRenderer(content: PlaybackBar(session: session).frame(width: 1000))
        guard let image = renderer.cgImage else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        let row = bitmap.pixelsHigh / 2
        return (0..<bitmap.pixelsWide).first { x in
            guard let color = bitmap.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { return false }
            return color.alphaComponent > 0.9 && color.saturationComponent > 0.2
        }
    }
}
