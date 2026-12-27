import Foundation
import KvilLibrary

/// The music folders as a tree, built from the library, so it also works for folders that are
/// offline (UI-011, UI-018).
struct FolderTree: Equatable, Sendable {
    struct Node: Identifiable, Equatable, Sendable {
        var path: String
        var depth: Int
        var children: [String] = []
        /// Set for a selected music folder, not for the folders inside it.
        var root: LibraryRoot?
        /// Tracks and albums directly in this folder.
        var trackCount = 0
        var albums: [String] = []
        var mark: FolderMark?
        var isOffline = false

        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    private(set) var nodes: [String: Node] = [:]
    private(set) var roots: [String] = []
    /// Every folder, the shallowest first, so that typing finds an artist before an album.
    private(set) var byDepth: [String] = []

    init() {}

    /// A folder belongs to the innermost root, so nested roots do not show it twice (UI-016, UI-017).
    init(roots: [LibraryRoot], folders: [LibraryFolder]) {
        let isBefore = { (a: String, b: String) in
            a.localizedStandardCompare(b) == .orderedAscending
        }
        for root in roots {
            nodes[root.path] = Node(
                path: root.path, depth: 0, root: root, isOffline: !root.isOnline)
        }
        let rootPaths = roots.map(\.path).sorted { $0.count > $1.count }
        for folder in folders {
            guard
                let root = rootPaths.first(where: {
                    folder.path == $0 || folder.path.hasPrefix($0 == "/" ? $0 : $0 + "/")
                })
            else { continue }
            // Adds the folders in between, from the bottom up.
            var path = folder.path
            while nodes[path] == nil, path != root {
                nodes[path] = Node(path: path, depth: 1, isOffline: nodes[root]!.isOffline)
                path = (path as NSString).deletingLastPathComponent
            }
            nodes[folder.path]!.trackCount = folder.trackCount
            nodes[folder.path]!.albums = folder.albums
            nodes[folder.path]!.mark = folder.mark
        }
        for node in nodes.values where node.root == nil {
            nodes[(node.path as NSString).deletingLastPathComponent]!.children.append(node.path)
        }
        self.roots = roots.map(\.path).sorted {
            let (a, b) = (nodes[$0]!.name, nodes[$1]!.name)
            return a == b ? isBefore($0, $1) : isBefore(a, b)
        }
        var level = self.roots
        var depth = 0
        while !level.isEmpty {
            byDepth += level
            var next: [String] = []
            for path in level {
                nodes[path]!.depth = depth
                nodes[path]!.children.sort(by: isBefore)
                next += nodes[path]!.children
            }
            level = next
            depth += 1
        }
    }

    /// What a list shows, from top to bottom.
    func rows(expanded: Set<String>) -> [Node] {
        var result: [Node] = []
        var waiting = Array(roots.reversed())
        while let path = waiting.popLast() {
            let node = nodes[path]!
            result.append(node)
            if expanded.contains(path) { waiting += node.children.reversed() }
        }
        return result
    }

    /// The folders with music among these and everything below them.
    func musicFolders(in selection: Set<String>) -> Set<String> {
        var result: Set<String> = []
        var seen: Set<String> = []
        var waiting = Array(selection)
        while let path = waiting.popLast() {
            guard let node = nodes[path], seen.insert(path).inserted else { continue }
            if node.trackCount > 0 { result.insert(path) }
            waiting += node.children
        }
        return result
    }

    func trackCount(in selection: Set<String>) -> Int {
        musicFolders(in: selection).reduce(0) { $0 + nodes[$1]!.trackCount }
    }

    /// Whether another root has the same name, so that only the path tells them apart (UI-016).
    func needsPath(_ node: Node) -> Bool {
        node.root != nil && roots.contains { $0 != node.path && nodes[$0]!.name == node.name }
    }

    static func parents(of path: String) -> [String] {
        var result: [String] = []
        var path = (path as NSString).deletingLastPathComponent
        while !path.isEmpty, result.last != path {
            result.append(path)
            path = (path as NSString).deletingLastPathComponent
        }
        return result
    }
}

/// A grouping the user asked for, before it is carried out (UI-012).
struct GroupingRequest: Equatable {
    /// Nil returns to automatic grouping.
    var kind: FolderRule.Kind?
    /// The folders with music that it covers.
    var folders: Set<String>
    /// Those the user did not select, but that lie below a selected folder.
    var included: Set<String>

    init?(_ kind: FolderRule.Kind?, _ selection: Set<String>, in tree: FolderTree) {
        folders = tree.musicFolders(in: selection)
        guard !folders.isEmpty else { return nil }
        self.kind = kind
        included = folders.subtracting(selection)
    }
}

/// Wording, kept apart from the views so it can be tested.
enum FolderText {
    static let choices: [FolderRule.Kind?] = [nil, .sameAlbum, .separate, .compilation]

    static func choice(_ kind: FolderRule.Kind?) -> String {
        switch kind {
        case .sameAlbum: String(localized: "One Album")
        case .separate: String(localized: "Separate Albums")
        case .compilation: String(localized: "Compilation")
        default: String(localized: "Automatic Grouping")
        }
    }

    static func symbol(_ mark: FolderMark) -> String {
        switch mark.kind {
        case .separate: "square.split.2x1"
        case .compilation: "person.2.crop.square.stack"
        default: "link"
        }
    }

    static func mark(_ mark: FolderMark) -> String {
        let others = mark.folders.count - 1
        let shared = others > 0 ? LibraryText.count(others, "other folder", "other folders") : nil
        return switch mark.kind {
        case .separate: String(localized: "You chose to keep this folder’s albums separate")
        case .compilation: shared.map { String(localized: "You marked this as a compilation, together with \($0)") }
            ?? String(localized: "You marked this as a compilation")
        default: shared.map { String(localized: "You marked this as one album, together with \($0)") }
            ?? String(localized: "You marked this as one album")
        }
    }

    /// The album, where the folder name does not say it already.
    static func caption(_ node: FolderTree.Node, showsPath: Bool) -> String? {
        var parts: [String] = []
        if node.isOffline, node.root != nil { parts.append(String(localized: "Offline")) }
        if showsPath { parts.append(node.path) }
        let titles = Set(node.albums)
        if titles.count > 1 {
            parts.append(LibraryText.count(titles.count, "album", "albums"))
        } else if let title = titles.first, title != node.name {
            parts.append(title)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func question(_ request: GroupingRequest) -> String {
        let folders = LibraryText.count(request.folders.count, "folder", "folders")
        return switch request.kind {
        case .sameAlbum: String(localized: "Make one album of \(folders)?")
        case .separate: String(localized: "Keep the albums of \(folders) separate?")
        case .compilation: String(localized: "Make one compilation of \(folders)?")
        default: String(localized: "Group \(folders) automatically?")
        }
    }

    /// Names the folders that come along, so that nothing is included unseen.
    static func explanation(_ request: GroupingRequest) -> String {
        let shown = 8
        let paths = request.included.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var lines = paths.prefix(shown).map { path in
            let parts = path.split(separator: "/").suffix(2)
            return parts.joined(separator: "/")
        }
        if paths.count > shown { lines.append(String(localized: "and \((paths.count - shown).formatted()) more")) }
        return String(localized: "This includes the folders below your selection:") + "\n"
            + lines.joined(separator: "\n") + "\n\n" + String(localized: "Your files are not changed.")
    }
}
