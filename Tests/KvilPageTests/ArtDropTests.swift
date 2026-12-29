import AppKit
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import KvilLibrary
@testable import KvilUI

/// With pasteboards of their own, so that the user's is left alone.
@MainActor
@Suite("Dropping album art", .onePageAtATime)
struct ArtDropTests {
    nonisolated private static func picture(_ width: Int, _ height: Int, _ type: NSBitmapImageRep.FileType = .png) -> Data {
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            .representation(using: type, properties: [:])!
    }

    private func board(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        board.clearContents()
        fill(board)
        return board
    }

    @Test("UI-050: a file, or a picture from a web page, and the best copy of it")
    func pasteboards() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kvil-test-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (large, small) = (Self.picture(30, 20), Self.picture(10, 10, .tiff))
        let file = folder.appending(path: "art.png")
        try large.write(to: file)
        #expect(await ArtDrop.image(from: board { $0.writeObjects([file as NSURL]) }).value == large)
        let loaded = board {
            $0.setData(small, forType: .tiff)
            $0.setData(large, forType: .png)
            $0.setString("https://example.com/art.png", forType: .URL)
        }
        #expect(await ArtDrop.image(from: loaded).value == large)
    }

    @Test("SEC-001: a link is never fetched, and other things are no album art")
    func others() async throws {
        let link = board { $0.writeObjects([URL(string: "https://example.com/art.png")! as NSURL]) }
        #expect(await ArtDrop.image(from: link).value == nil)
        #expect(await DroppedArt.read(nil) == nil)
        #expect(await DroppedArt.read(Data("not a picture".utf8)) == nil)
        let art = try #require(await DroppedArt.read(Self.picture(900, 600)))
        #expect(art.width == 900 && art.height == 600)
    }

    private final class NoFiles: NSObject, NSFilePromiseProviderDelegate {
        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "art.png" }
        func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {}
    }
    private enum Browser: CaseIterable { case writes, fails, writesSomethingElse, neverAnswers }

    /// macOS only lets a promised file be received during a real drag, so the browser is a stand-in.
    @Test("UI-050: what a browser writes is used, or else what it had loaded", arguments: Browser.allCases)
    private func promise(from browser: Browser) async throws {
        let (original, loaded) = (Self.picture(30, 20), Self.picture(10, 10, .tiff))
        let delegate = NoFiles()
        func dragged(_ type: UTType) -> NSPasteboard {
            board { board in
                board.writeObjects([NSFilePromiseProvider(fileType: type.identifier, delegate: delegate)])
                board.addTypes([.tiff], owner: nil)
                board.setData(loaded, forType: .tiff)
            }
        }
        var folders: [URL] = []
        func receive(_ promise: NSFilePromiseReceiver, _ folder: URL, _ done: @escaping @Sendable (Data?) -> Void) {
            folders.append(folder)
            switch browser {
            case .writes: done(original)
            case .fails: done(nil)
            case .writesSomethingElse: done(Data("<html>".utf8))
            case .neverAnswers: break
            }
        }
        let image = await ArtDrop.image(from: dragged(.png), patience: .milliseconds(200), receive: receive).value
        #expect(image == (browser == .writes ? original : loaded))
        #expect(folders.count == 1 && !FileManager.default.fileExists(atPath: folders[0].path))
        // A promise of a web page is not asked for.
        #expect(await ArtDrop.image(from: dragged(.html), receive: receive).value == loaded && folders.count == 1)
    }

    @Test("UI-050: copies if the other program allows it")
    func operations() {
        #expect(ArtDrop.operation([.link, .copy]) == .copy)
        #expect(ArtDrop.operation([.link, .generic]) == .generic)
        #expect(ArtDrop.operation(.link) == .link)
        #expect(ArtDrop.operation(.delete).isEmpty)
    }

    @Test("UI-050: the question shows both images with their sizes, and only a yes uses the new one", arguments: [true, false])
    func question(hasArt: Bool) async throws {
        let art = try #require(await DroppedArt.read(Self.picture(900, 600)))
        var used = 0
        let current = hasArt ? NSImage(data: Self.picture(120, 100)) : nil
        let screen = Screen(ArtQuestion(art: art, current: current) { used += 1 }, width: 480, height: 420)
        await screen.waitFor(hasArt ? "Replace the album art?" : "Use this image as album art?")
        #expect(screen.shows("900 × 600 pixels") && screen.shows("120 × 100 pixels") == hasArt)
        #expect(screen.window.preventsApplicationTerminationWhenModal == false)
        try await screen.press("Cancel")
        #expect(used == 0)
        try await screen.press(hasArt ? "Replace" : "Use Image")
        #expect(used == 1)
        #expect(ArtQuestion.size(NSImage(data: Self.picture(1_400, 1_000))!) == "1400 pixels or more")
    }

    @Test("UI-050: the album page takes drops, says when they are no use, and leaves the music folder alone")
    func page() async throws {
        let shop = try await Shop()
        let album = try shop.album("Alpha")
        shop.session.browser.section = .albums
        shop.session.browser.path = [.album(album.id)]
        let screen = Screen(RootView(session: shop.session))
        #expect(await soon { !screen.views(ArtDropArea.View.self).isEmpty })
        let area = try #require(screen.views(ArtDropArea.View.self).first)
        #expect(area.registeredDraggedTypes.contains(.fileURL) && area.hitTest(.zero) == nil)
        #expect(area.frame.width >= 170)
        area.dropped(board { $0.setData(Data("no".utf8), forType: .png) })
        await screen.waitFor("That file could not be used as album art.")
        // The question itself is a sheet, which could end up on the user's screen, so it has a test of its own.
        #expect(!(await shop.rig.model.hasChosenCover(album.id)))
        #expect(await shop.rig.model.chooseCover(Self.picture(900, 900), for: album.id))
        #expect(await shop.rig.model.cover(album.id, .large)?.representations.first?.pixelsWide == 900)
        let files = try FileManager.default.contentsOfDirectory(atPath: shop.rig.folder.appending(path: "music/Alpha").path)
        #expect(files.allSatisfy { $0.hasSuffix(".aiff") })
    }
}
