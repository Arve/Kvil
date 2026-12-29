import AppKit
import KvilLibrary
import SwiftUI
import UniformTypeIdentifiers

/// An image that was dropped on an album, and is not used until the user has said yes (UI-050).
struct DroppedArt: Identifiable {
    let id = UUID()
    let data: Data
    let picture: NSImage
    let width: Int
    let height: Int

    /// Nil if it is not an image that Kvil can use.
    static func read(_ data: Data?) async -> DroppedArt? {
        guard let data, let found = await Task.detached(operation: { CoverStore.preview(data) }).value,
            let picture = NSImage(data: found.image)
        else { return nil }
        return DroppedArt(data: data, picture: picture, width: found.width, height: found.height)
    }
}

/// Takes the image out of what is dropped: a file, or a picture dragged from a web page. Browsers hand
/// over the picture they have already loaded, or write it to a folder that Kvil gives them. Kvil never
/// fetches an address itself (SEC-001).
@MainActor
enum ArtDrop {
    private static let images = [UTType.png, .jpeg, .webP, .heic, .gif, .tiff].map { NSPasteboard.PasteboardType($0.identifier) }
    /// Links too, so that Kvil can say why they do not work.
    static let types = [.fileURL, .URL] + images + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }
    private static let largest = 100_000_000

    typealias Receive = (NSFilePromiseReceiver, URL, @escaping @Sendable (Data?) -> Void) -> Void

    /// Reads the pasteboard at once, because it changes after the drop. Has to be called during the drop:
    /// macOS does not let a promised file be received at any other time. `receive` is replaced in tests.
    static func image(
        from board: NSPasteboard, patience: Duration = .seconds(20), receive: Receive = ArtDrop.receive
    ) -> Task<Data?, Never> {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let file = files?.first { return Task.detached { read(file) } }
        // Often converted to TIFF, so the original comes first.
        let loaded = images.lazy.compactMap { board.data(forType: $0) }.first { $0.count <= largest }
        let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver]
        guard let promise = promises?.first(where: { promise in
            promise.fileTypes.isEmpty || promise.fileTypes.contains { UTType($0)?.conforms(to: .image) ?? false }
        }) else { return Task { loaded } }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Kvil-drop-\(UUID())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (answers, told) = AsyncStream.makeStream(of: Data?.self)
        receive(promise, folder) { told.yield($0) }
        return Task {
            let limit = Task {
                try? await Task.sleep(for: patience)
                told.yield(nil)
            }
            var original: Data?
            for await data in answers {
                original = data
                break
            }
            limit.cancel()
            try? FileManager.default.removeItem(at: folder)
            if let original, CoverStore.preview(original) != nil { return original }
            return loaded
        }
    }

    /// Not on the main actor, because the answer comes on a queue of its own.
    private nonisolated static func receive(
        _ promise: NSFilePromiseReceiver, _ folder: URL, done: @escaping @Sendable (Data?) -> Void
    ) {
        promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) {
            @Sendable url, error in
            done(error == nil ? read(url) : nil)
        }
    }

    private nonisolated static func read(_ file: URL) -> Data? {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 100_000_000 else { return nil }
        return try? Data(contentsOf: file)
    }

    /// What the program that is dragged from allows. A copy if possible.
    static func operation(_ allowed: NSDragOperation) -> NSDragOperation {
        [.copy, .generic, .link].first { allowed.contains($0) } ?? []
    }
}

/// Lies over the album art and takes what is dropped there. Clicks go through it.
struct ArtDropArea: NSViewRepresentable {
    @Binding var isTargeted: Bool
    let dropped: @MainActor (NSPasteboard) -> Void

    final class View: NSView {
        var isTargeted: (Bool) -> Void = { _ in }
        var dropped: (NSPasteboard) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            let operation = ArtDrop.operation(sender.draggingSourceOperationMask)
            isTargeted(!operation.isEmpty)
            return operation
        }
        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            ArtDrop.operation(sender.draggingSourceOperationMask)
        }
        override func draggingExited(_ sender: (any NSDraggingInfo)?) { isTargeted(false) }
        override func draggingEnded(_ sender: any NSDraggingInfo) { isTargeted(false) }
        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            isTargeted(false)
            dropped(sender.draggingPasteboard)
            return true
        }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.registerForDraggedTypes(ArtDrop.types)
        return view
    }

    func updateNSView(_ view: View, context: Context) {
        view.isTargeted = { isTargeted = $0 }
        view.dropped = dropped
    }
}

/// Shows the album art of today beside the new image, so that the user can compare them.
struct ArtQuestion: View {
    let art: DroppedArt
    /// Nil without album art.
    let current: NSImage?
    let use: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(current == nil ? "Use this image as album art?" : "Replace the album art?").font(.headline)
            HStack(alignment: .top, spacing: 20) {
                if let current { picture(current, "Current", Self.size(current)) }
                picture(art.picture, "New", Self.size(art.width, art.height))
            }
            .frame(maxWidth: .infinity)
            Text("Kvil keeps the image. The files in your music folders are not changed.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(current == nil ? "Use Image" : "Replace") {
                    use()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 460)
        // Quitting counts as no. Otherwise macOS refuses to quit, without saying why.
        .background(WindowReader { $0?.preventsApplicationTerminationWhenModal = false })
    }

    private func picture(_ image: NSImage, _ title: LocalizedStringKey, _ size: String) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 200, height: 200)
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.medium))
            Text(size).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    static func size(_ width: Int, _ height: Int) -> String { String(localized: "\(width.description) × \(height.description) pixels") }

    /// Kvil only has a copy, which is made smaller when the original is large.
    static func size(_ image: NSImage) -> String {
        let (width, height) = (image.representations.first?.pixelsWide ?? 0, image.representations.first?.pixelsHigh ?? 0)
        let largest = CoverStore.Size.large.rawValue
        return max(width, height) < largest ? size(width, height) : String(localized: "\(largest.description) pixels or more")
    }
}
