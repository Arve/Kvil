import Foundation

/// What came of saving an album's art beside its music (META-009).
public enum FolderArtResult: Equatable, Sendable {
    case saved
    /// The same image was saved earlier.
    case alreadySaved
    case failed(FolderArtProblem)
}

public enum FolderArtProblem: Codable, Equatable, Sendable {
    /// The album is spread over folders that are not discs side by side.
    case unclearFolder
    /// Other albums are in the folder too, and would get the image.
    case sharedFolder
    case hasImage
    case unavailable
    /// Kvil's own copy cannot be read.
    case unreadable
    /// The error code from macOS.
    case notWritten(Int32)
}

/// Writes `cover.jpg`. Never replaces or deletes a file that it did not make itself just now.
enum FolderArt {
    static let name = "cover.jpg"

    /// "Album/CD1" keeps its image in "Album", as `CoverStore` expects. "Album CD1" and "Album CD2"
    /// get one each, because the folder above them is not the album's. Nil if unclear.
    static func targets(_ folders: Set<String>) -> Set<String>? {
        if folders.count == 1 { return folders }
        let markers = folders.map { DiscMarker(($0 as NSString).lastPathComponent)?.title }
        let parents = Set(folders.map(parentFolder))
        guard parents.count == 1, !markers.contains(nil) else { return nil }
        if markers.allSatisfy({ $0 == "" }) { return parents }
        return markers.contains("") ? nil : folders
    }

    /// All folders are looked at before anything is written. A trial only tells what would come of it.
    static func save(_ image: Data, in folders: [String], isTrial: Bool = false) -> FolderArtResult {
        var missing: [String] = []
        for folder in folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder)
            else { return .failed(.unavailable) }
            if let old = names.first(where: { $0.lowercased() == name }),
                (try? Data(contentsOf: URL(fileURLWithPath: folder + "/" + old))) == image
            { continue }
            guard CoverStore.images(names).isEmpty else { return .failed(.hasImage) }
            missing.append(folder)
        }
        for folder in missing where !isTrial {
            let code = write(image, to: folder + "/" + name)
            if code != 0 { return .failed(code == EEXIST ? .hasImage : .notWritten(code)) }
        }
        return missing.isEmpty ? .alreadySaved : .saved
    }

    /// Returns 0 or the error code. `O_EXCL` makes macOS refuse if the file has appeared meanwhile.
    static func write(_ data: Data, to path: String) -> Int32 {
        let file = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard file >= 0 else { return errno }
        var code: Int32 = 0
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = Darwin.write(file, bytes.baseAddress! + done, bytes.count - done)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else {
                    code = count < 0 ? errno : EIO
                    return
                }
                done += count
            }
        }
        // A network drive may report a full disk only now.
        if close(file) != 0, code == 0 { code = errno }
        if code != 0 { unlink(path) }
        return code
    }
}
