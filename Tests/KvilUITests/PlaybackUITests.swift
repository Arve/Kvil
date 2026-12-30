import AppKit
import SwiftUI
import Testing

@testable import KvilLibrary
@testable import KvilUI

@MainActor
struct PlaybackUITests {
    @Test("UI-020: windows do not use tabs")
    func noTabs() {
        NSWindow.allowsAutomaticWindowTabbing = true
        AppDelegate().applicationWillFinishLaunching(
            Notification(name: NSApplication.willFinishLaunchingNotification))
        #expect(!NSWindow.allowsAutomaticWindowTabbing)
    }

    @Test("KEY-006: macOS adds no full screen command of its own beside Kvil's")
    func fullScreenCommand() {
        AppDelegate().applicationWillFinishLaunching(
            Notification(name: NSApplication.willFinishLaunchingNotification))
        #expect(
            UserDefaults.standard.object(forKey: "NSFullScreenMenuItemEverywhere") as? Bool == false)
    }

    @Test("KEY-006: the item that macOS adds later is hidden, but its shortcut goes on working")
    func secondFullScreenItem() {
        let delegate = AppDelegate()
        delegate.applicationWillFinishLaunching(
            Notification(name: NSApplication.willFinishLaunchingNotification))
        let menu = NSMenu(title: "View")
        let own = menu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.performZoom), keyEquivalent: "f")
        let system = menu.addItem(
            withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen), keyEquivalent: "f")
        #expect(!own.isHidden && system.isHidden && system.allowsKeyEquivalentWhenHidden)
    }

    @Test("KEY-006, KEY-007: the shortcuts for full screen and the full window player")
    func fullShortcuts() {
        #expect(PlaybackCommands.fullScreen == KeyboardShortcut("f", modifiers: [.command, .control]))
        #expect(PlaybackCommands.fullWindowPlayer == KeyboardShortcut("f", modifiers: [.command, .shift]))
    }

    @Test("Durations are shown in minutes and seconds")
    func duration() {
        #expect(PlaybackText.duration(59.6) == "1:00")
        #expect(PlaybackText.duration(3_605) == "60:05")
        #expect(PlaybackText.duration(nil) == "")
    }

    @Test("UI-026: the backdrop keeps the cover's colour and hides its detail")
    func backdrop() throws {
        let context = try #require(
            CGContext(
                data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 1600,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Fine red and black stripes.
        for x in stride(from: 0, to: 400, by: 20) {
            context.setFillColor(red: x % 40 == 0 ? 0.8 : 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 20, height: 400))
        }
        let cover = try #require(context.makeImage())
        let blurred = try #require(CoverBackdrop.blurred(cover))
        let bitmap = NSBitmapImageRep(cgImage: blurred)
        // The middle, because the edges stretch their own stripe.
        let reds = (70..<90).compactMap { bitmap.colorAt(x: $0, y: 80)?.redComponent }
        #expect(reds.min()! > 0.2)
        #expect(reds.max()! - reds.min()! < 0.05)
        #expect(bitmap.colorAt(x: 80, y: 80)!.blueComponent < 0.1)
    }

    @Test("AUD-015: playing an album does not look for its files on the main thread")
    func filesAreNotLookedUp() {
        // A folder in place of the file. If the disk were asked, the address would end in a slash.
        // On a share that is out of reach, that question takes many seconds.
        let track = LibraryTrack(
            id: 1, path: "/private/tmp", title: "T", trackNumber: 1,
            disc: nil, isLossless: true, bitRate: nil, taggingFidelity: .low, fidelityReason: "",
            isMeasured: false)
        let album = LibraryAlbum(
            id: 1, title: "A", artist: nil, isCompilation: false, isInferred: false,
            isSingle: false, hasNumberClash: false, trackCount: 1, genres: [], isFavorite: false)
        #expect(PlaybackText.playable(album, [track]).tracks[0].url.hasDirectoryPath == false)
    }
}
