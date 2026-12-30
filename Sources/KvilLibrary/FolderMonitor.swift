import CoreServices
import Foundation

/// Reports folders whose contents changed (LIB-002). FSEvents may not report changes that other
/// computers make on a network share.
final class FolderMonitor {
    struct Change: Sendable {
        var folder: String
        var includesSubfolders: Bool
    }

    private final class Handler: Sendable {
        let onChange: @Sendable ([Change]) -> Void
        init(_ onChange: @escaping @Sendable ([Change]) -> Void) { self.onChange = onChange }
    }

    private let stream: FSEventStreamRef

    /// - Parameter ignoresOwn: Leaves out what this process changes itself, such as sidecars.
    init?(
        folders: [String], latency: Double = 2, ignoresOwn: Bool = false,
        onChange: @escaping @Sendable ([Change]) -> Void
    ) {
        guard !folders.isEmpty else { return nil }
        let handler = Handler(onChange)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { info in
                info.map { UnsafeRawPointer(Unmanaged<Handler>.fromOpaque($0).retain().toOpaque()) }
            },
            release: { info in
                if let info { Unmanaged<Handler>.fromOpaque(info).release() }
            }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            let deep = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
            handler.onChange(
                list.prefix(count).enumerated().map { index, path in
                    let folder = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
                    return Change(folder: folder, includesSubfolders: flags[index] & deep != 0)
                })
        }
        guard
            let stream = FSEventStreamCreate(
                nil, callback, &context, folders as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                FSEventStreamCreateFlags(
                    kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
                        | (ignoresOwn ? kFSEventStreamCreateFlagIgnoreSelf : 0)))
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "io.github.arve.kvil.folder-monitor"))
        FSEventStreamStart(stream)
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
