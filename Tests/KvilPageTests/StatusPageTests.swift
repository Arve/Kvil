import AppKit
import KvilNetwork
import SwiftUI
import Testing

@testable import KvilLibrary
@testable import KvilUI

@MainActor
@Suite("The overview, similar albums and album art", .onePageAtATime)
struct StatusPageTests {
    @Test("LIB-006, NORM-018, NORM-019, QUE-003: the overview lists problems with the whole path")
    func problems() async throws {
        let shop = try await Shop { rig in
            try Data(repeating: 9, count: 3_000).write(to: rig.file("Broken/bad.flac"))
            try Data("FILE IL (LUFS) LRA (LU) MAXTP (dBTP)\nmissing.aiff -10.0 1.0 +1.0\n".utf8)
                .write(to: rig.file("Alpha/Alpha.r128x.log"))
        }
        var folders = 0
        let screen = Screen(
            LibraryStatusView(model: shop.rig.model, removedFromQueue: ["Jan – Lost"]) { folders += 1 }, height: 2_400)
        for text in ["Removed from the queue", "Jan – Lost", "No longer in the library", "bad.flac"] {
            await screen.waitFor(text)
        }
        #expect(screen.contains("music/Broken/bad.flac"))
        await screen.waitFor("1 file could not be read")
        await screen.waitFor("Log entries and files without a match")
        #expect(folders == 0)
        try await screen.press("Remove")
        #expect(await soon { shop.rig.model.snapshot.roots.isEmpty })
        #expect(FileManager.default.fileExists(atPath: shop.rig.folder.appending(path: "music/Alpha/1.aiff").path))
    }

    /// The question itself is a sheet, which could end up on the user's screen.
    @Test("LIB-014: the overview offers to scan everything again, and the model starts it")
    func scanEverythingAgain() async throws {
        let shop = try await Shop()
        let screen = Screen(LibraryStatusView(model: shop.rig.model, removedFromQueue: []) {}, height: 2_400)
        await screen.waitFor("Scan Everything Again…")
        let db = try Database(path: shop.rig.folder.appending(path: "db/Library.sqlite").path)
        func wrong() -> Int { (try? db.query("SELECT count(*) FROM tracks WHERE genre = 'Wrong'") { $0.int(0) }.first) ?? -1 }
        try db.script("UPDATE tracks SET genre = 'Wrong'")
        #expect(wrong() > 0)
        shop.rig.model.scanEverythingAgain()
        #expect(await soon { wrong() == 0 })
    }

    @Test("LIB-001: folders can be added from the overview, and from the toolbar when a folder is chosen")
    func addFolders() async throws {
        let shop = try await Shop()
        var asked = 0
        let overview = Screen(LibraryStatusView(model: shop.rig.model, removedFromQueue: []) { asked += 1 })
        await overview.waitFor("Folders")
        try await overview.press("Add Music Folders…")
        #expect(asked == 1)

        let screen = shop.open(.folders)
        await screen.waitFor("Overview")
        func isInToolbar() -> Bool {
            screen.views(NSView.self).first?.window?.toolbar?.items.contains { $0.label == "Add Folders" } == true
        }
        #expect(await soon(isInToolbar))
        let folder = try #require(shop.rig.model.snapshot.roots.first?.path)
        shop.session.browser.choose(folderRows: [folder])
        await screen.waitUntilGone("Suggested albums")
        #expect(await soon(isInToolbar))
        #expect(!shop.session.isChoosingFolders)
    }

    @Test("LIB-001: the menu asks for folders, unless the window is closed or shows a sheet")
    func addFoldersFromMenu() async throws {
        let shop = try await Shop()
        let session = shop.session
        session.browser.isNowPlaying = true
        #expect(session.canChooseFolders)
        session.chooseFolders()
        #expect(session.isChoosingFolders)

        session.setWindowClosed(true)
        #expect(!session.isChoosingFolders)
        #expect(!session.canChooseFolders)
        session.chooseFolders()
        #expect(!session.isChoosingFolders)
        session.setWindowClosed(false)
        #expect(session.canChooseFolders)

        await session.editInfo(try shop.album("Alpha"))
        #expect(session.editor != nil)
        #expect(!session.canChooseFolders)
        session.editor = nil
        #expect(session.canChooseFolders)

        let unopened = LibraryModel(databaseURL: shop.rig.folder.appending(path: "none.sqlite"))
        let early = AppSession(model: unopened, player: shop.rig.player, media: SilentMedia(), sleep: SleepGuard())
        #expect(!early.canChooseFolders)
    }

    @Test("META-009: album art is saved from the overview, which lists what is left")
    func albumArt() async throws {
        let shop = try await Shop()
        let (saver, model) = (shop.session.artSaver, shop.rig.model)
        var shown: [[String]] = []
        let screen = Screen(
            LibraryStatusView(
                model: model, removedFromQueue: [], addFolders: {}, saver: saver, showInFinder: { shown.append($0) }),
            height: 2_400)
        await screen.waitFor("Album Art")
        try await screen.press("Save Album Art in Folders…")
        await screen.waitFor("No new album art to save. Without album art: 3 albums.")
        await screen.waitFor("Without album art (3)")
        #expect(shown.isEmpty)
        try await screen.press("Clear")
        await screen.waitUntilGone("Without album art (3)")
        #expect(saver.log.run == nil)
    }

    @Test("META-012: an unclear grouping is answered with Yes or No", arguments: [true, false])
    func suggestions(accept: Bool) async throws {
        let shop = try await Shop { rig in
            for disc in 1...2 {
                for i in 1...3 {
                    try rig.level(
                        "Mixed CD\(disc)/\(i).aiff", Float(disc * 10 + i) / 100,
                        tags("Mixed", i, artist: "Singer \(disc)\(i)", albumArtist: nil))
                }
            }
        }
        let screen = Screen(LibraryStatusView(model: shop.rig.model, removedFromQueue: []) {}, height: 2_000)
        await screen.waitFor("Is “Mixed” a compilation?")
        try await screen.press(accept ? "Yes" : "No")
        await screen.waitFor("Nothing to review.")
        #expect(await soon { shop.rig.albums("Mixed").count == (accept ? 1 : 2) })
    }

    @Test("NORM-014: measuring can be paused and resumed, and ends with every track measured")
    func measuring() async throws {
        let rig = try Rig()
        for i in 1...3 { try rig.level("A/\(i).aiff", 0.1, tags("A", i)) }
        let suite = "kvil-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "pausesMeasuring")
        let model = LibraryModel(
            databaseURL: rig.folder.appending(path: "db/Measured.sqlite"), defaults: defaults, measuresLoudness: true)
        await model.start()
        model.addFolders([rig.folder.appending(path: "music")])
        let screen = Screen(LibraryStatusView(model: model, removedFromQueue: []) {}, height: 2_000)
        await screen.waitFor("0 of 3 tracks measured. Paused.")
        try await screen.press("Resume")
        #expect(!model.pausesMeasuring)
        await screen.waitFor("Every track has been measured")
        #expect(await soon { screen.buttons("Pause").isEmpty })
    }

    // MARK: - Similar albums

    @Test("REC-001, REC-005: similar albums open, can be marked as not similar, and brought back")
    func similar() async throws {
        let shop = try await Shop()
        let (alpha, beta) = (try shop.album("Alpha"), try shop.album("Beta"))
        final class Shown { var similar = SimilarAlbums() }
        let shown = Shown()
        shown.similar.nearest = [beta.id, alpha.id]
        #expect(!SimilarAlbumsRow.isEmpty(shown.similar, alpha, shop.rig.model))
        #expect(SimilarAlbumsRow.isEmpty(SimilarAlbums(), alpha, shop.rig.model))
        let row = Binding { shown.similar } set: { shown.similar = $0 }
        let screen = Screen(List { SimilarAlbumsRow(album: alpha, session: shop.session, similar: row) }, height: 500)
        await screen.waitFor("Similar Albums")
        #expect(await soon { screen.buttons("Beta, Jan").count == 1 })
        #expect(screen.buttons("Alpha, Jan").isEmpty)
        try await screen.press("Beta, Jan")
        #expect(shop.session.browser.path.last == .album(beta.id))
        let area = try #require(screen.views(MenuAreaView.self).first)
        let menu = MenuReader(try #require(area.menu(for: try screen.click(.rightMouseDown, 0, screen.lists[0]))))
        try menu.choose("Not Similar")
        #expect(await soon { shown.similar.rejected == [beta.id] })

        let after = Screen(List { SimilarAlbumsRow(album: alpha, session: shop.session, similar: row) }, height: 500)
        await after.waitFor("Similar Albums")
        #expect(after.buttons("Beta, Jan").isEmpty)
        #expect(!SimilarAlbumsRow.isEmpty(shown.similar, alpha, shop.rig.model))
        #expect(await shop.rig.model.setNotSimilar(alpha, beta, false).rejected.isEmpty)
    }

    // MARK: - Album art

    /// Follows the notice, as the page in Kvil does.
    private struct Corner: View {
        let finder: AlbumArtFinder
        let notice: QueueNotice
        var body: some View { Color.clear.albumArtStatus(finder, notice) }
    }

    nonisolated private static let picture: Data = {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }()

    @Test("META-024: the search for album art shows how far it is, can be stopped, and tells the result")
    func finding() async throws {
        let shop = try await Shop()
        let gate = AsyncStream.makeStream(of: Void.self)
        let picture = Self.picture
        let finder = AlbumArtFinder(
            model: shop.rig.model,
            search: { _ in
                for await _ in gate.stream { break }
                try Task.checkCancellation()
                return .found(picture)
            }, defaults: nil)
        finder.isAllowed = true
        let notice = QueueNotice()
        notice.add(["Lost"])
        let screen = Screen(Corner(finder: finder, notice: notice), width: 300, height: 400)
        await screen.waitFor("Lost")
        try await screen.press("Close")
        await screen.waitUntilGone("Lost")
        finder.find(try shop.album("Alpha"))
        await screen.waitFor("Searching for album art: 1 of 1")
        gate.continuation.yield()
        await screen.waitFor("Found album art for 1 of 1 album.")
        try await screen.press("Close")
        #expect(finder.state == .idle)
        #expect(await shop.rig.model.hasFoundArt(try shop.album("Alpha").id))
        finder.find(try shop.album("Beta"))
        await screen.waitFor("Searching for album art: 1 of 1")
        try await screen.press("Stop")
        gate.continuation.finish()
        await screen.waitFor("Found album art for 0 of 1 album.")
    }

    @Test("META-030: while a service is busy, the sidebar says when Kvil tries again, and it can be stopped")
    func waiting() async throws {
        let shop = try await Shop()
        let finder = AlbumArtFinder(
            model: shop.rig.model,
            search: { _ in throw AlbumArtError(status: 503, service: .musicBrainz, limit: "global") }, defaults: nil)
        finder.isAllowed = true
        let screen = Screen(Corner(finder: finder, notice: QueueNotice()), width: 300, height: 400)
        finder.find(try shop.album("Alpha"))
        #expect(await soon { if case .waiting = finder.state { true } else { false } })
        guard case .waiting(let text) = finder.state else { return }
        await screen.waitFor(text)
        try await screen.press("Stop")
        await screen.waitFor("Found album art for 0 of 1 album.")
    }

    @Test("META-023: chosen album art is shown, blurred behind the player, and removed again")
    func choosing() async throws {
        let shop = try await Shop()
        let model = shop.rig.model
        let album = try shop.album("Alpha")
        let file = shop.rig.folder.appending(path: "picture.png")
        try Self.picture.write(to: file)
        let text = shop.rig.folder.appending(path: "text.png")
        try Data("not a picture".utf8).write(to: text)
        #expect(!(await model.chooseCover(text, for: album.id)))
        #expect(await model.chooseCover(file, for: album.id))
        #expect(await model.hasChosenCover(album.id))
        #expect(await model.cover(album.id, .grid) != nil)
        #expect(model.cachedCover(album.id, .grid) != nil)
        #expect(FileManager.default.contentsOfFolder(shop.rig.folder.appending(path: "music/Alpha")) == ["1.aiff", "2.aiff", "3.aiff"])
        let playable = try await shop.rig.playable("Alpha")
        let screen = Screen(CoverBackdrop(album: playable, model: model), width: 200, height: 200)
        try await Task.sleep(for: .milliseconds(300))
        #expect(screen.window.contentView != nil)
        #expect(await model.chooseCover(nil, for: album.id))
        #expect(!(await model.hasChosenCover(album.id)))
        #expect(await model.cover(album.id, .grid) == nil)
    }
}

extension FileManager {
    fileprivate func contentsOfFolder(_ url: URL) -> [String] {
        ((try? contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }
}
