import AppKit
import KvilNetwork
import Testing

@testable import KvilLibrary
@testable import KvilUI

/// From the command to the files and the log, in a temporary folder.
@MainActor
@Suite("Saving all album art")
struct AlbumArtSaverTests {
    private let rig: Rig
    private let saver: AlbumArtSaver
    private var logFile: URL { rig.folder.appending(path: "db/AlbumArt.json") }

    init() throws {
        rig = try Rig()
        saver = AlbumArtSaver(model: rig.model, file: rig.folder.appending(path: "db/AlbumArt.json"))
        saver.ask = { _ in true }
    }

    private static let picture: Data = {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }()

    private func scan(_ titles: [String]) async throws {
        for title in titles {
            for track in 1...2 { try rig.level("\(title)/\(track).aiff", 0.1, frames: 4_000, tags(title, track)) }
        }
        await rig.scan(titles.count * 2)
    }
    private func album(_ title: String) throws -> LibraryAlbum { try #require(rig.albums(title).first) }
    private func hasCover(_ title: String) -> Bool {
        FileManager.default.fileExists(atPath: rig.folder.appending(path: "music/\(title)/cover.jpg").path)
    }
    private var result: String? { if case .finished(let text) = saver.state { text } else { nil } }

    @Test("META-009: everything is saved at once, and the log tells what was not")
    func everything() async throws {
        try await scan(["One", "Two", "Taken", "None", "Untouched"])
        for title in ["One", "Two", "Taken"] {
            #expect(await rig.model.keepFoundArt(Self.picture, for: try album(title).id))
        }
        try Data("mine".utf8).write(to: rig.file("Taken/folder.jpg"))
        var asked: [Int] = []
        saver.ask = { asked.append($0); return true }
        saver.save()
        #expect(await eventually { result != nil })
        #expect(result == "Saved album art for 2 albums. Not saved: 1 album. Without album art: 2 albums.")
        #expect(asked == [2] && hasCover("One") && hasCover("Two") && !hasCover("Taken"))
        let run = try #require(saver.log.run)
        #expect(run.problems.map(\.name) == ["Jan – Taken"] && run.problems.first?.problem == .hasImage)
        #expect(run.problems.first?.folder == rig.folder.appending(path: "music/Taken").path)
        #expect(Set(run.withoutArt.map(\.title)) == ["None", "Untouched"])

        // Kept until it is cleared.
        #expect(AlbumArtSaver(model: rig.model, file: logFile).log == saver.log)
        saver.dismissLog()
        #expect(saver.state == .idle && saver.log.run == nil)
        #expect(AlbumArtSaver(model: rig.model, file: logFile).log.run == nil)
    }

    @Test("META-009: what is saved already is not asked about again")
    func again() async throws {
        try await scan(["One", "Two", "None"])
        #expect(await rig.model.keepFoundArt(Self.picture, for: try album("One").id))
        var asked: [Int] = []
        saver.ask = { asked.append($0); return true }
        saver.save()
        #expect(await eventually { result == "Saved album art for 1 album. Without album art: 2 albums." })
        saver.save()
        #expect(await eventually { result == "No new album art to save. Without album art: 2 albums." })
        #expect(asked == [1])
        #expect(await rig.model.keepFoundArt(Self.picture, for: try album("Two").id))
        saver.save()
        #expect(await eventually { result == "Saved album art for 1 album. Without album art: 1 album." })
        #expect(asked == [1, 1])
    }

    @Test("META-009: the log shows what was saved before the rest has been checked")
    func early() async throws {
        try await scan(["One", "A", "B", "C", "D"])
        #expect(await rig.model.keepFoundArt(Self.picture, for: try album("One").id))
        var saved: Set<Int?> = []
        saver.save()
        while saver.isRunning {
            if saver.isChecking { saved.insert(saver.log.run?.saved) }
            await Task.yield()
        }
        #expect(saved == [1])
    }

    @Test("META-009: only the chosen folders, and nothing without a yes")
    func chosenFolders() async throws {
        try await scan(["One", "Two"])
        for title in ["One", "Two"] {
            #expect(await rig.model.keepFoundArt(Self.picture, for: try album(title).id))
        }
        saver.ask = { _ in false }
        saver.save()
        #expect(await eventually { !saver.isRunning })
        #expect(saver.state == .idle && saver.log.run == nil && !hasCover("One") && !hasCover("Two"))
        saver.ask = { _ in true }
        saver.save(in: [rig.folder.appending(path: "music/One").path])
        #expect(await eventually { result == "Saved album art for 1 album." })
        #expect(hasCover("One") && !hasCover("Two"))
    }

    @Test("META-009: it can be stopped before anything is written")
    func stopping() async throws {
        try await scan(["One"])
        #expect(await rig.model.keepFoundArt(Self.picture, for: try album("One").id))
        saver.ask = { [saver] _ in saver.stop(); return true }
        saver.save()
        #expect(await eventually { !saver.isRunning })
        #expect(saver.state == .idle && !hasCover("One"))
    }

    @Test("META-024: the list tells what the search for each album answered")
    func reasons() async throws {
        try await scan(["Unmatched", "Bare", "Failed", "Found", "Removed"])
        let finder = AlbumArtFinder(model: rig.model, search: { query in
            switch query.title {
            case "Unmatched": return .noMatch
            case "Bare": return .nothing
            case "Failed": throw AlbumArtError(status: 503, service: .musicBrainz)
            default: return .found(await Self.picture)
            }
        }, defaults: nil)
        finder.isAllowed = true
        finder.note = { [saver] in saver.note($0, $1) }
        saver.save()
        #expect(await eventually { saver.log.run?.withoutArt.count == 5 })
        for title in ["Unmatched", "Bare", "Found", "Removed", "Failed"] {
            finder.find(try album(title))
            #expect(await eventually { if case .finished = finder.state { true } else { false } })
            finder.dismiss()
        }
        #expect(saver.log.run?.withoutArt.count == 3)  // Those that were found are gone.
        await rig.model.removeFoundArt(try album("Removed").id)
        saver.save()
        #expect(await eventually { !saver.isRunning })
        let entries = try #require(saver.log.run).withoutArt
        let reasons = Dictionary(uniqueKeysWithValues: entries.map { ($0.title, AlbumArtSaver.reason($0, saver.log)) })
        #expect(reasons == [
            "Unmatched": "No clear match at MusicBrainz.",
            "Bare": "Found at MusicBrainz, but the Cover Art Archive has no image.",
            "Failed": "Not searched for yet.", "Removed": "You removed what was found online.",
        ])
        // An answer about another title says nothing about this one.
        var entry = try #require(entries.first { $0.title == "Unmatched" })
        entry.title = "Corrected"
        #expect(AlbumArtSaver.reason(entry, saver.log) == "Not searched for yet.")
        entry.artist = nil
        #expect(AlbumArtSaver.reason(entry, saver.log) == "Needs an artist and an album tag")
    }

    @Test("META-009, SEC-003: an open question does not keep Kvil from quitting")
    func quitting() {
        #expect(!AlbumArtSaver.question(1).window.preventsApplicationTerminationWhenModal)
        #expect(!AlbumArtFinder.question().window.preventsApplicationTerminationWhenModal)
    }

    @Test("META-009: the list follows a title that was corrected before the search")
    func corrected() async throws {
        try await scan(["Songs CDM"])
        saver.save()
        #expect(await eventually { saver.log.run?.withoutArt.count == 1 })
        var album = try album("Songs CDM")
        album.title = "Songs"
        saver.note(album, .init(artist: "Jan", title: "Songs", isUnmatched: true))
        let entry = try #require(saver.log.run?.withoutArt.first)
        #expect(entry.name == "Jan – Songs")
        #expect(AlbumArtSaver.reason(entry, saver.log) == "No clear match at MusicBrainz.")
    }

    @Test("META-009: the question and the reasons in words")
    func wording() {
        let alert = AlbumArtSaver.question(25)
        #expect(alert.messageText == "Save album art for 25 albums in your music folders?")
        #expect(alert.buttons.map(\.title) == ["Save", "Cancel"])
        #expect(AlbumArtSaver.summary(.init()) == "No new album art to save.")
        #expect(AlbumArtSaver.summary(.init(saved: 1, wasStopped: true)).hasPrefix("Stopped before the end."))
        #expect(AlbumArtSaver.reason(.notWritten(EACCES)) == "The image could not be written: Permission denied (error 13).")
        let all: [FolderArtProblem] = [.unclearFolder, .sharedFolder, .hasImage, .unavailable, .unreadable]
        #expect(Set(all.map { AlbumArtSaver.reason($0) }).count == 5)
    }
}
