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
struct NormalizationJourneyTests {
    /// "Loud" has values from an earlier log, "New" has none.
    private func setup() async throws -> (Rig, AppSession) {
        let rig = try Rig()
        for i in 1...2 { try rig.level("Loud/\(i).aiff", 0.4, tags("Loud", i)) }
        try rig.level("New/1.aiff", 0.4, tags("New", 1))
        try rig.level("New/2.aiff", 0.4, tags("New", 2))
        try Data(
            "FILE IL (LUFS) LRA (LU) MAXTP (dBTP)\n1.aiff -10.0 1.0 +1.0\n2.aiff -12.0 1.0 -3.0\n".utf8
        ).write(to: rig.file("Loud/Loud.r128x.log"))
        let session = AppSession(
            model: rig.model, player: rig.player, media: NoMediaCenter(), sleep: SleepGuard())
        await rig.scan(4)
        return (rig, session)
    }

    /// The level heard in the middle of what was played.
    private func level(_ rig: Rig) -> Float { rig.output.left[rig.output.left.count / 2] }

    @Test("Section 8.4: an album plays at one gain for all of its tracks")
    func gain() async throws {
        let (rig, session) = try await setup()
        rig.player.setNormalization(Normalization(mode: .integratedLoudness, target: -16))
        await session.play(try #require(rig.albums("Loud").first))
        await rig.waitForEnd()
        // The loudest track is at −10, so everything is 6 dB down.
        let expected = 0.4 * Float(pow(10, -6.0 / 20))
        let heard = rig.output.left
        #expect(heard.count >= 44_100)
        #expect(abs(heard[10_000] - expected) < 0.001 && abs(heard[35_000] - expected) < 0.001)
        #expect(rig.player.notice == nil)
    }

    @Test("Section 8.1: Off is the default and leaves the music alone")
    func off() async throws {
        let (rig, session) = try await setup()
        #expect(rig.player.normalization == Normalization())
        await session.play(try #require(rig.albums("Loud").first))
        await rig.waitForEnd()
        #expect(abs(level(rig) - 0.4) < 0.001)
    }

    @Test("An album without values plays at its normal level, and the user is told")
    func unknown() async throws {
        let (rig, session) = try await setup()
        rig.player.setNormalization(Normalization(mode: .preventClipping, protection: 12))
        await session.play(try #require(rig.albums("New").first))
        #expect(rig.player.notice?.contains("“New” is not known yet") == true)
        await rig.waitForEnd()
        #expect(abs(level(rig) - 0.4) < 0.001)
    }
}
