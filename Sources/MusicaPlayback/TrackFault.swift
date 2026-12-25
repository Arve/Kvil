import Darwin
import Foundation
import MusicaNetwork

/// Why a track cannot be read (AUD-015). Only a fault of the file itself is a reason to skip it:
/// with the others, every track after it would fail too. Can block on a network share.
enum TrackFault: Equatable, Sendable {
    case file
    case folder(name: String)
    /// The file is on a share, and this Mac has no network.
    case network

    init(
        _ url: URL, isShare: (URL) -> Bool = Self.isOnShare,
        hasNetwork: () -> Bool = { LocalNetwork.isConnected() }
    ) {
        let isShare = isShare(url)
        let folder = url.deletingLastPathComponent()
        if isShare, !hasNetwork() {
            self = .network
        } else if !FileManager.default.fileExists(atPath: folder.path)
            || isShare && !Self.isAnswered(url)
        {
            self = .folder(name: folder.lastPathComponent)
        } else {
            self = .file
        }
    }

    /// A server that does not answer gives other errors than a file that is missing or protected.
    private static func isAnswered(_ url: URL) -> Bool {
        let file = open(url.path, O_RDONLY | O_NONBLOCK)
        guard file < 0 else {
            close(file)
            return true
        }
        return [ENOENT, EACCES, EPERM].contains(errno)
    }

    /// From what macOS already knows, because asking an unreachable share can take minutes.
    static func isOnShare(_ url: URL) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return false }
        defer { free(list) }
        let path = url.standardizedFileURL.path
        var best = (length: 0, isShare: false)
        for index in 0..<Int(count) {
            let mount = withUnsafeBytes(of: list[index].f_mntonname) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard mount == "/" || path == mount || path.hasPrefix(mount + "/"),
                mount.utf8.count > best.length
            else { continue }
            best = (mount.utf8.count, list[index].f_flags & UInt32(MNT_LOCAL) == 0)
        }
        return best.isShare
    }
}
