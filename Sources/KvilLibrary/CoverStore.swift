import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Finds, scales and caches album covers. Music folders are only written to by `saveInFolder` (META-009).
///
/// Order (UI-021): the user's choice, an image in the folder, the embedded one, then one that was
/// found online. This only stores the last kind; `AlbumArtSearch` finds it (META-008).
public actor CoverStore {
    public enum Size: Int, Sendable {
        case grid = 400
        case large = 1400
    }

    private let store: LibraryStore
    private let chosen: URL
    private let found: URL
    private let cache: URL
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private static let files = DispatchQueue(label: "io.github.arve.kvil.covers", attributes: .concurrent)

    init(store: LibraryStore, chosen: URL, found: URL, cache: URL) {
        self.store = store
        self.chosen = chosen
        self.found = found
        self.cache = cache
    }

    /// JPEG data, or nil if the album has no cover. `refresh` looks at the files again, to notice
    /// an image added to the folder later.
    public func cover(_ album: Int64, _ size: Size, refresh: Bool = false) async -> Data? {
        // Two at a time, so covers never crowd out playback on a network share.
        await acquire()
        defer { release() }
        guard !Task.isCancelled, let tracks = try? await store.coverFiles(album), !tracks.isEmpty
        else { return nil }
        let choice = (try? await store.chosenCover(album)) ?? nil
        let online = await foundFile(album)

        var hash = SHA256()
        hash.update(data: Data((choice ?? "").utf8))
        for track in tracks { hash.update(data: Data("\(track.path)|\(track.modified)|".utf8)) }
        if let online { hash.update(data: Data(online.utf8)) }
        let stamp = hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        let cached = cache.appending(path: "\(album)-\(size.rawValue)-\(stamp).jpg")
        if !refresh, let data = try? Data(contentsOf: cached) { return data.isEmpty ? nil : data }

        // A damaged image counts as none, so the next one is tried (META-023).
        let pixels = size.rawValue
        var result = choice.flatMap { Self.scaled(chosen.appending(path: $0), to: pixels) }
        if result == nil { result = await folderImage(tracks.map(\.path), pixels) }
        if result == nil { result = await embeddedImage(tracks.map(\.path), pixels) }
        if result == nil, let online { result = Self.scaled(found.appending(path: online), to: pixels) }
        guard !Task.isCancelled else { return nil }
        // An unreachable folder says nothing about the cover, so it is not remembered.
        guard result != nil || FileManager.default.fileExists(atPath: tracks[0].path) else {
            return (try? Data(contentsOf: cached)).flatMap { $0.isEmpty ? nil : $0 }
        }
        save(result ?? Data(), as: cached, replacing: "\(album)-\(size.rawValue)-")
        return result
    }

    /// Stores a scaled copy in Kvil's own folder (UI-022). Returns false if it is not an image.
    public func choose(_ image: URL, for album: Int64) async -> Bool {
        guard let data = try? Data(contentsOf: image) else { return false }
        return await choose(data, for: album)
    }

    public func choose(_ data: Data, for album: Int64) async -> Bool {
        guard let scaled = Self.scaled(data, to: Size.large.rawValue) else { return false }
        let name = UUID().uuidString + ".jpg"
        do {
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
            try scaled.write(to: chosen.appending(path: name), options: .atomic)
            removeChosenFile(try await store.setChosenCover(album, name))
            return true
        } catch {
            removeChosenFile(name)
            return false
        }
    }

    public func removeChoice(_ album: Int64) async {
        removeChosenFile((try? await store.setChosenCover(album, nil)) ?? nil)
    }

    public func hasChoice(_ album: Int64) async -> Bool {
        ((try? await store.chosenCover(album)) ?? nil) != nil
    }

    // MARK: - Found online

    /// True if the album has no art, and its files can be read, so that this is certain.
    public func isMissing(_ album: Int64) async -> Bool {
        guard await cover(album, .grid) == nil, await cover(album, .grid, refresh: true) == nil,
            let track = try? await store.coverFiles(album).first
        else { return false }
        return !Task.isCancelled && FileManager.default.isReadableFile(atPath: track.path)
    }

    /// Stores a scaled copy in Kvil's own folder (META-025). Returns false if it is not an image.
    public func keepFound(_ image: Data, for album: Int64) async -> Bool {
        guard let scaled = Self.scaled(image, to: Size.large.rawValue) else { return false }
        let file = found.appending(path: UUID().uuidString + ".jpg")
        do {
            try FileManager.default.createDirectory(at: found, withIntermediateDirectories: true)
            try scaled.write(to: file, options: .atomic)
            removeFoundFile(try await store.setFoundArt(album, file.lastPathComponent))
            return true
        } catch {
            try? FileManager.default.removeItem(at: file)
            return false
        }
    }

    /// Remembered, so that a search of a whole folder does not bring it back.
    public func removeFound(_ album: Int64) async {
        removeFoundFile((try? await store.setFoundArt(album, nil)) ?? nil)
    }

    public func hasFound(_ album: Int64) async -> Bool { await foundFile(album) != nil }

    public func wasFoundRemoved(_ album: Int64) async -> Bool {
        guard let row = try? await store.foundArt(album) else { return false }
        return row == nil
    }

    // MARK: - Identifiers

    /// What the files say about which release an album is (META-029).
    public func identifiers(_ album: Int64) async -> AlbumIdentifiers {
        var result = AlbumIdentifiers()
        let releases = (try? await store.tagValues(Self.names("MusicBrainz Album Id"), album: album)) ?? []
        let valid = Set(releases.compactMap { UUID(uuidString: $0)?.uuidString.lowercased() })
        if valid.count == 1 { result.release = valid.first }

        var folders: [String] = []
        for track in (try? await store.coverFiles(album)) ?? [] {
            let folder = parentFolder(track.path)
            if !folders.contains(folder) { folders.append(folder) }
        }
        var discs: [String] = []
        for folder in folders {
            // A log in a folder with other albums can be about any of them.
            guard (try? await store.hasOtherAlbums(than: album, in: folder, orBelow: false)) == false
            else { continue }
            discs += await withCheckedContinuation { continuation in
                Self.files.async { continuation.resume(returning: RipLog.discIDs(in: folder)) }
            }
        }
        if discs.isEmpty {
            let tags = (try? await store.tagValues(Self.names("MusicBrainz Disc Id"), album: album)) ?? []
            discs = tags.filter(RipLog.isDiscID).sorted()
        }
        for disc in discs where !result.discs.contains(disc) {
            result.discs.append(disc)
            let known = (try? await store.discReleases(disc)) ?? []
            if !known.isEmpty { result.known[disc] = known }
        }
        return result
    }

    public func remember(_ disc: String, _ releases: [DiscRelease]) async {
        try? await store.setDiscReleases(disc, releases)
    }

    /// As Picard writes it in MP3 and AIFF, M4A, and FLAC.
    private static func names(_ name: String) -> [String] {
        let name = name.uppercased()
        let vorbis = name.replacing("MUSICBRAINZ ", with: "MUSICBRAINZ_").replacing(" ", with: "")
        return ["TXXX:" + name, "COM.APPLE.ITUNES." + name, vorbis, "TXXX:" + vorbis]
    }

    // MARK: - Beside the music

    /// Albums with art that the user chose or that was found online.
    public func kept() async -> Set<Int64> { (try? await store.keptArt()) ?? [] }

    /// Saves the art that Kvil keeps as `cover.jpg`, only when the user asks for it (META-009).
    /// Kvil keeps its own copy. A trial writes nothing, and tells what would come of it.
    public func saveInFolder(_ album: Int64, isTrial: Bool = false) async -> FolderArtResult {
        let choice = (try? await store.chosenCover(album)) ?? nil
        let file: URL
        if let choice {
            file = chosen.appending(path: choice)
        } else if let online = await foundFile(album) {
            file = found.appending(path: online)
        } else {
            return .failed(.unreadable)
        }
        guard let image = try? Data(contentsOf: file), !image.isEmpty else { return .failed(.unreadable) }
        guard let tracks = try? await store.coverFiles(album), !tracks.isEmpty
        else { return .failed(.unavailable) }
        let folders = Set(tracks.map { parentFolder($0.path) })
        guard let targets = FolderArt.targets(folders) else { return .failed(.unclearFolder) }
        let isAbove = targets.isDisjoint(with: folders)
        let roots = ((try? await store.roots()) ?? []).map(\.path)
        for folder in targets {
            // The folder above the discs may be outside what the user has added.
            guard roots.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") })
            else { return .failed(.unclearFolder) }
            guard (try? await store.hasOtherAlbums(than: album, in: folder, orBelow: isAbove)) == false
            else { return .failed(.sharedFolder) }
        }
        return await withCheckedContinuation { continuation in
            Self.files.async { continuation.resume(returning: FolderArt.save(image, in: targets.sorted(), isTrial: isTrial)) }
        }
    }

    private func foundFile(_ album: Int64) async -> String? {
        ((try? await store.foundArt(album)) ?? nil) ?? nil
    }

    private func removeFoundFile(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: found.appending(path: name))
    }

    private func removeChosenFile(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: chosen.appending(path: name))
    }

    // MARK: - Limiting

    private func acquire() async {
        if running < 2 {
            running += 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// The newest request goes first, because it is for what is on screen now.
    private func release() {
        if let next = waiting.popLast() { next.resume() } else { running -= 1 }
    }

    // MARK: - Sources

    private func folderImage(_ tracks: [String], _ pixels: Int) async -> Data? {
        var folders: [String] = []
        for path in tracks {
            let folder = parentFolder(path)
            if !folders.contains(folder) { folders.append(folder) }
        }
        // "Album/CD1" keeps its cover in "Album".
        if let first = folders.first, DiscMarker((first as NSString).lastPathComponent)?.title == "" {
            folders.append(parentFolder(first))
        }
        let candidates = folders
        return await withCheckedContinuation { continuation in
            Self.files.async {
                for folder in candidates {
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
                    for name in Self.images(names) {
                        let file = URL(fileURLWithPath: folder + "/" + name)
                        if let image = Self.scaled(file, to: pixels) {
                            continuation.resume(returning: image)
                            return
                        }
                    }
                }
                continuation.resume(returning: nil)
            }
        }
    }

    /// What to look for in a folder, the best first.
    static func bestImage(_ names: [String]) -> String? { images(names).first }

    /// Images with a usual name, or else the only one there is.
    static func images(_ names: [String]) -> [String] {
        let images = names.filter {
            !$0.hasPrefix(".")
                && isImage(($0 as NSString).pathExtension.lowercased())
        }.sorted()
        let usual = ["cover", "folder", "front", "album", "artwork"].flatMap { wanted in
            images.filter { ($0 as NSString).deletingPathExtension.lowercased() == wanted }
        }
        return usual.isEmpty && images.count == 1 ? images : usual
    }

    /// Any format that macOS can read (META-023).
    static func isImage(_ fileExtension: String) -> Bool {
        guard !fileExtension.isEmpty,
            let type = UTType(filenameExtension: fileExtension, conformingTo: .image)
        else { return false }
        return readable.contains(type.identifier)
    }
    private static let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    private func embeddedImage(_ tracks: [String], _ pixels: Int) async -> Data? {
        for path in tracks.prefix(2) {
            if (path as NSString).pathExtension.lowercased() == "flac" {
                let picture = await withCheckedContinuation { continuation in
                    Self.files.async { continuation.resume(returning: Self.flacPicture(path)) }
                }
                if let image = picture.flatMap({ Self.scaled($0, to: pixels) }) { return image }
                continue
            }
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            for item in (try? await asset.load(.metadata)) ?? [] {
                let id = item.identifier?.rawValue.lowercased() ?? ""
                guard item.commonKey == .commonKeyArtwork || id.contains("picture") else { continue }
                if let data = try? await item.load(.dataValue),
                    let image = Self.scaled(data, to: pixels)
                { return image }
            }
        }
        return nil
    }

    /// The front cover, or else the first picture, of a FLAC file. AVFoundation does not report
    /// them. Format: RFC 9639, sections 8.1 and 8.8.
    static func flacPicture(_ path: String) -> Data? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        func read(_ count: Int) -> Data? {
            guard let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        func number(_ data: Data) -> Int { data.reduce(0) { $0 << 8 | Int($1) } }
        guard read(4) == Data("fLaC".utf8) else { return nil }
        var first: Data?
        while let header = read(4) {
            let length = number(header.dropFirst())
            if header[0] & 0x7F == 6 {
                guard let block = read(length) else { return first }
                var rest = block[...]
                func take(_ count: Int) -> Data? {
                    guard count >= 0, rest.count >= count else { return nil }
                    defer { rest = rest.dropFirst(count) }
                    return rest.prefix(count)
                }
                if let type = take(4).map(number), let mime = take(4).map(number), take(mime) != nil,
                    let text = take(4).map(number), take(text) != nil, take(16) != nil,
                    let size = take(4).map(number), let picture = take(size)
                {
                    if type == 3 { return Data(picture) }
                    first = first ?? Data(picture)
                }
            } else {
                guard let here = try? file.offset(),
                    (try? file.seek(toOffset: here + UInt64(length))) != nil
                else { return first }
            }
            if header[0] & 0x80 != 0 { break }  // The last metadata block
        }
        return first
    }

    // MARK: - Images

    private static func scaled(_ file: URL, to pixels: Int) -> Data? {
        (try? Data(contentsOf: file)).flatMap { scaled($0, to: pixels) }
    }

    /// A small copy, and the size of the image itself. Nil if it cannot be used as album art.
    public static func preview(_ data: Data) -> (image: Data, width: Int, height: Int)? {
        guard let image = scaled(data, to: Size.grid.rawValue), let source = CGImageSourceCreateWithData(data as CFData, nil),
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let isOnItsSide = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return (image, isOnItsSide ? height : width, isOnItsSide ? width : height)
    }

    static func scaled(_ data: Data, to pixels: Int) -> Data? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as [CFString: Any]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let result = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(
            result, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(
            target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? result as Data : nil
    }

    private func save(_ data: Data, as file: URL, replacing prefix: String) {
        let manager = FileManager.default
        if (try? Data(contentsOf: file)) == data { return }  // PERF-003
        try? manager.createDirectory(at: cache, withIntermediateDirectories: true)
        for old in (try? manager.contentsOfDirectory(atPath: cache.path)) ?? []
        where old.hasPrefix(prefix) {
            try? manager.removeItem(at: cache.appending(path: old))
        }
        try? data.write(to: file, options: .atomic)
    }
}
