import Foundation
import MusicaLibrary
import Testing

@testable import MusicaPlayback
@testable import MusicaUI

@MainActor
struct LibraryJourneyTests {
    private func grouping() async throws -> Rig {
        let rig = try Rig()
        for disc in 1...2 {
            for i in 1...3 {
                let isTagged = disc == 1
                let level = Float(disc * 10 + i) / 100
                try rig.level(
                    "Missing CD\(disc)/\(i).aiff", level,
                    tags(isTagged ? "Missing" : nil, i, albumArtist: isTagged ? "Jan" : nil))
                try rig.level(
                    "Mixed CD\(disc)/\(i).aiff", level + 0.2,
                    tags("Mixed", i, artist: "Singer \(disc)\(i)", albumArtist: nil))
                try rig.level("Two Discs/CD\(disc)/\(i).aiff", level + 0.4, tags("Two Discs", i))
            }
        }
        await rig.scan(18)
        #expect(await eventually { rig.model.snapshot.suggestions.count == 2 })
        return rig
    }

    @Test("META-012, section 5.2.1: Yes and No in the window settle a suggestion for good",
        arguments: [true, false])
    func suggestions(accept: Bool) async throws {
        let rig = try await grouping()
        #expect(rig.albums("Two Discs").map(\.trackCount) == [6])
        #expect(rig.albums("Mixed").map(\.trackCount) == [3, 3])
        let questions = Set(rig.model.snapshot.suggestions.map(LibraryText.question))
        #expect(questions == ["Is this one album: “Missing”?", "Is “Mixed” a compilation?"])

        for suggestion in rig.model.snapshot.suggestions {
            rig.model.answer(suggestion, accept: accept)
        }
        #expect(await eventually { rig.model.snapshot.suggestions.isEmpty })
        rig.model.rescan()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await eventually { rig.model.snapshot.scan == nil })
        #expect(rig.model.snapshot.suggestions.isEmpty)
        for title in ["Missing", "Mixed"] {
            #expect(rig.albums(title).map(\.trackCount) == (accept ? [6] : [3, 3]))
        }
    }

    @Test("UI-018: ejecting a real disk keeps its tracks, and it returns by itself",
        .timeLimit(.minutes(1)))
    func eject() async throws {
        let rig = try Rig()
        for i in 1...3 { try rig.level("Disk/Album/\(i).aiff", 0.1, tags("Disk", i)) }
        let image = rig.folder.appending(path: "Disk.dmg").path
        let mount = rig.folder.appending(path: "mounted").path
        try hdiutil(
            "create", "-quiet", "-volname", "Musica Test", "-format", "UDRO", "-srcfolder",
            try rig.file("Disk").path, image)
        func attach() throws {
            try hdiutil(
                "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount, image)
        }
        try attach()
        defer { try? hdiutil("detach", "-quiet", "-force", mount) }

        await rig.model.start()
        rig.model.addFolders([URL(fileURLWithPath: mount + "/Album")])
        #expect(
            await eventually {
                rig.model.snapshot.trackCount == 3 && rig.model.snapshot.scan == nil
            })
        rig.player.play(try await rig.playable("Disk"))
        await rig.waitForEnd()

        // Without force: this fails if Musica still holds a file open.
        try hdiutil("detach", "-quiet", mount)
        #expect(await eventually { rig.model.snapshot.roots.first?.isOnline == false })
        let root = try #require(rig.model.snapshot.roots.first)
        #expect(LibraryText.folderStatus(root) == "Offline, 3 tracks kept")
        #expect(rig.albums("Disk").map(\.trackCount) == [3])

        rig.player.play(try await rig.playable("Disk"))
        #expect(
            await eventually {
                rig.player.notice == "The folder “Album” is not available. Playback stopped."
            })

        try attach()
        #expect(await eventually { rig.model.snapshot.roots.first?.isOnline == true })
        rig.player.play(try await rig.playable("Disk"))
        await rig.waitForEnd()
        #expect(rig.player.notice == nil)
    }
}

private func hdiutil(_ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "hdiutil \(arguments[0]) failed")
}
