import Foundation

/// Finds audio files below a folder. Skips hidden items and does not follow symbolic links, so a
/// file is never reached by two paths (UI-017).
struct FolderWalk: Sendable {
    private(set) var files: [String: FileStamp] = [:]
    /// Loudness logs from another program (section 9.4).
    private(set) var logs: [String: FileStamp] = [:]
    /// Musica's own results, by the folder they belong to (section 9.3).
    private(set) var sidecars: [String: FileStamp] = [:]
    /// Folders whose contents are known.
    private(set) var listed: Set<String> = []
    /// Folders that could not be listed. Nothing below them may be treated as missing.
    private(set) var unreadable: [String] = []
    /// Subfolders of a shallow walk that already have known tracks, and so were not entered.
    private(set) var skipped: Set<String> = []

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
    ]

    /// Eight folders at a time: on a network share, waiting for each reply in turn is what takes
    /// the time. The threads are the queue's own, so slow replies do not hold up other tasks.
    private static let listingQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 8
        queue.qualityOfService = .utility
        return queue
    }()

    /// With `knownFolders`, walks only `folder` itself and subfolders that are not in the set.
    init(_ folder: String, knownFolders: Set<String>? = nil) async {
        var pending = [folder]
        while !pending.isEmpty, !Task.isCancelled {
            let batch = Array(pending.suffix(64))
            pending.removeLast(batch.count)
            let listings = await withTaskGroup(of: Listing.self) { group in
                for path in batch {
                    group.addTask {
                        await withCheckedContinuation { continuation in
                            Self.listingQueue.addOperation {
                                continuation.resume(returning: Listing(path))
                            }
                        }
                    }
                }
                return await group.reduce(into: [Listing]()) { $0.append($1) }
            }
            for listing in listings {
                files.merge(listing.files) { first, _ in first }
                logs.merge(listing.logs) { first, _ in first }
                sidecars[listing.folder] = listing.sidecar
                if !listing.unreadable.contains(listing.folder) { listed.insert(listing.folder) }
                unreadable += listing.unreadable
                for path in listing.folders {
                    if knownFolders?.contains(path) == true {
                        skipped.insert(path)
                    } else {
                        pending.append(path)
                    }
                }
            }
        }
    }

    /// The contents of a single folder.
    private struct Listing: Sendable {
        var files: [String: FileStamp] = [:]
        var logs: [String: FileStamp] = [:]
        let folder: String
        var sidecar: FileStamp?
        var folders: [String] = []
        var unreadable: [String] = []

        init(_ folder: String) {
            self.folder = folder
            let items: [URL]
            do {
                items = try FileManager.default.contentsOfDirectory(
                    at: URL(fileURLWithPath: folder, isDirectory: true),
                    includingPropertiesForKeys: Array(FolderWalk.keys), options: .skipsHiddenFiles)
            } catch {
                unreadable.append(folder)
                return
            }
            for item in items {
                let path = (folder as NSString).appendingPathComponent(item.lastPathComponent)
                guard let values = try? item.resourceValues(forKeys: FolderWalk.keys) else {
                    unreadable.append(path)
                    continue
                }
                if values.isDirectory == true {
                    folders.append(path)
                } else if values.isRegularFile == true {
                    let stamp = FileStamp(
                        size: Int64(values.fileSize ?? 0),
                        modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
                    if AudioFileReader.fileExtensions.contains(item.pathExtension.lowercased()) {
                        files[path] = stamp
                    } else if path.lowercased().hasSuffix(LoudnessLog.suffix) {
                        logs[path] = stamp
                    } else if path == Sidecar.path(in: folder) {
                        sidecar = stamp
                    }
                }
            }
        }
    }
}

enum Volume {
    /// The path as the file system spells it, with symbolic links resolved.
    static func canonicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func describe(_ path: String) -> (id: String?, isLocal: Bool) {
        let values = try? URL(fileURLWithPath: path).resourceValues(
            forKeys: [.volumeUUIDStringKey, .volumeIsLocalKey])
        return (values?.volumeUUIDString, values?.volumeIsLocal ?? true)
    }

    /// Online means the folder exists on the volume it was added from (UI-018).
    static func isOnline(_ root: LibraryRoot) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { return false }
        guard let expected = root.volumeID, let current = describe(root.path).id else {
            return true
        }
        return expected == current
    }
}
