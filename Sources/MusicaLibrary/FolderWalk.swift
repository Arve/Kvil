import Foundation

/// Finds audio files below a folder. Skips hidden items and does not follow symbolic links, so a
/// file is never reached by two paths (UI-017).
struct FolderWalk: Sendable {
    private(set) var files: [String: FileStamp] = [:]
    /// Folders that could not be listed. Nothing below them may be treated as missing.
    private(set) var unreadable: [String] = []
    /// Subfolders of a shallow walk that already have known tracks, and so were not entered.
    private(set) var skipped: Set<String> = []

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
    ]

    /// With `knownFolders`, walks only `folder` itself and subfolders that are not in the set.
    init(_ folder: String, knownFolders: Set<String>? = nil) {
        var pending = [folder]
        while let current = pending.popLast(), !Task.isCancelled {
            let items: [URL]
            do {
                items = try FileManager.default.contentsOfDirectory(
                    at: URL(fileURLWithPath: current, isDirectory: true),
                    includingPropertiesForKeys: Array(Self.keys), options: .skipsHiddenFiles)
            } catch {
                unreadable.append(current)
                continue
            }
            for item in items {
                let path = (current as NSString).appendingPathComponent(item.lastPathComponent)
                guard let values = try? item.resourceValues(forKeys: Self.keys) else {
                    unreadable.append(path)
                    continue
                }
                if values.isDirectory == true {
                    if knownFolders?.contains(path) == true {
                        skipped.insert(path)
                    } else {
                        pending.append(path)
                    }
                } else if values.isRegularFile == true,
                    AudioFileReader.fileExtensions.contains(item.pathExtension.lowercased())
                {
                    files[path] = FileStamp(
                        size: Int64(values.fileSize ?? 0),
                        modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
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
