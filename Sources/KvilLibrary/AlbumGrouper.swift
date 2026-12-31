import Foundation

/// The facts about a track that decide its album. User corrections are already applied.
struct GroupingTrack: Sendable {
    var id: Int64
    var folder: String
    var filename: String
    var album: String?
    var albumArtist: String?
    var artist: String?
    var isCompilation = false
    var trackNumber: Int?
    var discNumber: Int?
}

public enum TaggingFidelity: String, Sendable {
    /// The track has an album tag or a user-supplied album.
    case tagged
    /// Placed in an album from its folder or by the user's choice.
    case inferred
    /// No album tag and nothing else to go by.
    case low
}

/// Which tracks of a set of folders a rule or suggestion covers.
public enum RuleScope: Codable, Hashable, Sendable {
    case allTracks
    /// Tracks with this album title key, optionally with the tracks lacking an album tag.
    case title(String?, includingUntagged: Bool)
}

/// A user decision about folders (META-012, UI-012, UI-014). A higher id is newer and wins.
public struct FolderRule: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case sameAlbum, separate, compilation, rejectedMerge, rejectedCompilation
    }
    public var id: Int64
    public var kind: Kind
    public var folders: Set<String>
    public var scope: RuleScope
}

/// A grouping the tags do not fully support, for the user to accept or reject.
public struct GroupingSuggestion: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case merge, compilation }
    public var kind: Kind
    public var folders: [String]
    public var scope: RuleScope
    public var title: String
    public var reason: String
}

struct GroupedAlbum: Sendable {
    var trackIDs: [Int64]
    var title: String?
    var artist: String?
    var isCompilation: Bool
    var isInferred: Bool
    var isSingle: Bool
    var hasNumberClash: Bool
}

struct TrackPlacement: Equatable, Sendable {
    var disc: Int?
    var fidelity: TaggingFidelity
    var reason: String
}

struct GroupingResult: Sendable {
    var albums: [GroupedAlbum] = []
    var placements: [Int64: TrackPlacement] = [:]
    var suggestions: [GroupingSuggestion] = []
}

/// Groups tracks into albums (sections 5.2.1 and 5.2.2). Pure and deterministic.
struct AlbumGrouper {
    /// Raise it when the rules change, so that existing libraries are grouped again.
    static let version = 1
    static let variousArtists = "various artists"
    private static let variousNames: Set<String> = ["various artists", "various", "va"]

    private struct Folder {
        let parent: String
        let name: String
        let marker: DiscMarker?
        /// Equal for sibling folders whose names differ only by disc marker.
        let discSetKey: String
        let number: FolderNumber?
        /// Equal for sibling folders whose names differ only by "#" and a number.
        let numberSetKey: String?

        init(_ path: String) {
            let url = path as NSString
            parent = url.deletingLastPathComponent
            name = url.lastPathComponent
            marker = DiscMarker(name)
            discSetKey = parent + "\u{0}" + comparisonKey(marker?.title ?? name)
            number = marker == nil ? FolderNumber(name) : nil
            numberSetKey = number.map { [parent] in parent + "\u{0}" + comparisonKey($0.title) }
        }
    }

    private struct Unit {
        var tracks: [GroupingTrack]
        var folders: Set<String>
        var titleKey: String?
        var artistKey: String?
        var isInferred = false
        /// Loose tracks and user-decided groups never merge automatically.
        var canMerge = true
        var isLoose = false
    }

    private let roots: Set<String>
    private let rules: [FolderRule]
    private var folderCache: [String: Folder] = [:]
    private var titleKeys: [String: String] = [:]
    private var placements: [Int64: TrackPlacement] = [:]
    private var suggestions: [GroupingSuggestion] = []

    static func group(
        _ tracks: [GroupingTrack], roots: Set<String> = [], rules: [FolderRule] = []
    ) -> GroupingResult {
        var grouper = AlbumGrouper(roots: roots, rules: rules.sorted { $0.id < $1.id })
        return grouper.run(tracks)
    }

    private init(roots: Set<String>, rules: [FolderRule]) {
        self.roots = roots
        self.rules = rules
    }

    // MARK: - Steps

    private mutating func run(_ tracks: [GroupingTrack]) -> GroupingResult {
        for track in tracks {
            placements[track.id] = TrackPlacement(
                disc: track.discNumber ?? folder(track.folder).marker?.disc,
                fidelity: track.album == nil ? .low : .tagged,
                reason: track.album == nil ? "No album tag" : "Album tag")
        }

        var byFolder = Dictionary(grouping: tracks, by: \.folder)
        var units = applyRules(&byFolder)
        let forcedCompilation = scopedCompilationTracks(byFolder)
        let separate = separateFolders()

        for path in byFolder.keys.sorted() {
            units += folderUnits(
                path, byFolder[path]!, forcedCompilation: forcedCompilation,
                isSeparate: separate.contains(path))
        }
        units = mergeAcrossFolders(units)
        suggestIncompleteDiscSets(units, separate: separate)

        var result = GroupingResult()
        for unit in units { result.albums.append(album(unit)) }
        result.placements = placements
        result.suggestions = visibleSuggestions()
        return result
    }

    /// Takes out the tracks that a user rule places directly.
    private mutating func applyRules(_ byFolder: inout [String: [GroupingTrack]]) -> [Unit] {
        var owner: [Int64: Int64] = [:]
        for rule in rules {
            for path in rule.folders {
                for track in byFolder[path] ?? [] {
                    switch rule.kind {
                    case .sameAlbum where matches(track, rule.scope): owner[track.id] = rule.id
                    case .compilation where rule.scope == .allTracks: owner[track.id] = rule.id
                    case .separate: owner[track.id] = nil
                    default: break
                    }
                }
            }
        }
        guard !owner.isEmpty else { return [] }

        var units: [Unit] = []
        for rule in rules {
            var members: [GroupingTrack] = []
            for path in rule.folders.sorted() {
                members += (byFolder[path] ?? []).filter { owner[$0.id] == rule.id }
            }
            guard !members.isEmpty else { continue }
            for track in members where track.album == nil {
                placements[track.id]!.fidelity = .inferred
                placements[track.id]!.reason = "Placed by your choice"
            }
            let compilation = rule.kind == .compilation || members.contains(where: isCompilation)
            let folders = Set(members.map(\.folder))
            if areNumberedSet(folders) { useFolderNumbers(members) }
            let titles = Set(members.compactMap(\.album).map { titleKey($0) })
            units.append(
                Unit(
                    tracks: members, folders: folders,
                    titleKey: mostCommon(members.compactMap(\.album)).map { titleKey($0) },
                    artistKey: compilation
                        ? Self.variousArtists
                        : mostCommon(members.compactMap { $0.albumArtist ?? $0.artist })
                            .map(comparisonKey),
                    canMerge: false))
            // A choice about one folder says nothing about the other discs of its set.
            if rule.folders.count == 1, titles.count == 1, units[units.count - 1].artistKey != nil {
                units[units.count - 1].canMerge = true
            }
        }
        for path in byFolder.keys {
            byFolder[path]!.removeAll { owner[$0.id] != nil }
        }
        return units
    }

    private mutating func scopedCompilationTracks(
        _ byFolder: [String: [GroupingTrack]]
    ) -> Set<Int64> {
        var ids: Set<Int64> = []
        for rule in rules where rule.kind == .compilation && rule.scope != .allTracks {
            for path in rule.folders {
                for track in byFolder[path] ?? [] where matches(track, rule.scope) {
                    ids.insert(track.id)
                }
            }
        }
        return ids
    }

    private func separateFolders() -> Set<String> {
        var result: Set<String> = []
        for rule in rules {
            switch rule.kind {
            case .separate: result.formUnion(rule.folders)
            case .sameAlbum, .compilation: result.subtract(rule.folders)
            default: break
            }
        }
        return result
    }

    private mutating func folderUnits(
        _ path: String, _ tracks: [GroupingTrack], forcedCompilation: Set<Int64>, isSeparate: Bool
    ) -> [Unit] {
        var units: [Unit] = []
        let titled = Dictionary(grouping: tracks.filter { $0.album != nil }) { track in
            track.album!
        }
        var byKey: [String: [GroupingTrack]] = [:]
        for (title, members) in titled { byKey[titleKey(title), default: []] += members }

        for key in byKey.keys.sorted() {
            let members = byKey[key]!
            let compilation = members.filter {
                isCompilation($0) || forcedCompilation.contains($0.id)
            }
            let others = members.filter {
                !isCompilation($0) && !forcedCompilation.contains($0.id)
            }
            var byArtist: [String?: [GroupingTrack]] = [:]
            if !compilation.isEmpty { byArtist[Self.variousArtists] = compilation }

            let artists = Set(others.map { $0.artist.map(comparisonKey) })
            let sharedArtist = artists.count == 1 ? artists.first! : nil
            for track in others {
                let artist = track.albumArtist.map(comparisonKey) ?? sharedArtist
                byArtist[artist, default: []].append(track)
            }
            let scope = RuleScope.title(key, includingUntagged: false)
            let title = members.first!.album!
            if byArtist.count == 1, byArtist[nil] != nil, artists.count > 1 {
                suggest(
                    .compilation, [path], scope, title,
                    "The tracks have different artists and no album artist.")
            } else if byArtist.count > 1, others.contains(where: { $0.albumArtist == nil }) {
                suggest(
                    .merge, [path], scope, title,
                    "Some tracks of this album have no album artist.")
            }
            for artist in byArtist.keys.sorted(by: { ($0 ?? "") < ($1 ?? "") }) {
                units.append(
                    Unit(
                        tracks: byArtist[artist]!, folders: [path], titleKey: key,
                        artistKey: artist, canMerge: artist != nil && !isSeparate))
            }
        }

        let untagged = tracks.filter { $0.album == nil }
        guard !untagged.isEmpty else { return units }
        if byKey.isEmpty, let reason = inferenceReason(path, untagged) {
            for track in untagged {
                placements[track.id]!.fidelity = .inferred
                placements[track.id]!.reason = reason
            }
            let artists = Set(untagged.compactMap { ($0.albumArtist ?? $0.artist).map(comparisonKey) })
            let compilation = untagged.allSatisfy {
                isCompilation($0) || forcedCompilation.contains($0.id)
            }
            if artists.count > 1, !compilation {
                suggest(
                    .compilation, [path], .title(nil, includingUntagged: true),
                    inferredTitle(path), "The tracks have different artists and no album artist.")
            }
            units.append(
                Unit(
                    tracks: untagged, folders: [path],
                    artistKey: compilation
                        ? Self.variousArtists : (artists.count == 1 ? artists.first : nil),
                    isInferred: true, canMerge: false))
            return units
        }
        if byKey.count == 1, let key = byKey.keys.first {
            suggest(
                .merge, [path], .title(key, includingUntagged: true), byKey[key]!.first!.album!,
                "Tracks without an album tag are in the same folder as this album.")
        }
        units += untagged.map {
            Unit(tracks: [$0], folders: [path], canMerge: false, isLoose: true)
        }
        return units
    }

    /// Section 5.2.2: why a folder of untagged tracks looks like an album, or nil.
    private mutating func inferenceReason(_ path: String, _ tracks: [GroupingTrack]) -> String? {
        guard tracks.count >= 2, !roots.contains(path) else { return nil }
        let info = folder(path)
        if info.marker != nil { return "Folder name has a disc marker" }

        let numbers = tracks.compactMap { $0.trackNumber ?? leadingNumber($0.filename) }.sorted()
        if numbers.count == tracks.count,
            zip(numbers, numbers.dropFirst()).allSatisfy({ $1 == $0 + 1 })
        {
            return "Track numbers form a sequence"
        }
        let albumArtists = Set(tracks.map { $0.albumArtist.map(comparisonKey) })
        let artists = Set(tracks.map { $0.artist.map(comparisonKey) })
        if (albumArtists.count == 1 && albumArtists.first! != nil)
            || (artists.count == 1 && artists.first! != nil)
        {
            return "All tracks share an artist"
        }
        let known = Set(tracks.compactMap { ($0.albumArtist ?? $0.artist).map(comparisonKey) })
        let parentName = comparisonKey((info.parent as NSString).lastPathComponent)
        if known == [parentName] { return "Parent folder is named after the artist" }
        return nil
    }

    private mutating func mergeAcrossFolders(_ units: [Unit]) -> [Unit] {
        var result = units.filter { !$0.canMerge }
        let (candidates, joined) = joinPartlyFlaggedSets(units.filter(\.canMerge))
        result += joined
        let byAlbum = Dictionary(grouping: candidates) { [$0.titleKey!, $0.artistKey!] }
        for key in byAlbum.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            var clusters: [Unit] = []
            let bySiblings = Dictionary(grouping: byAlbum[key]!) { parent(of: $0) }
            for parent in bySiblings.keys.sorted() {
                clusters += mergeSiblings(bySiblings[parent]!)
            }
            if clusters.count > 1, haveDistinctDiscTags(clusters) {
                suggestMerge(
                    clusters, "The disc numbers complement each other, but the folders are apart.")
            }
            result += clusters
        }
        return result
    }

    /// Joins sets where only some discs carry the compilation flag, although all name the same
    /// album artist. Returns the units that are left, and the sets that were joined.
    private mutating func joinPartlyFlaggedSets(_ units: [Unit]) -> ([Unit], [Unit]) {
        /// The artist that every track of a flagged unit names.
        func namedArtist(_ unit: Unit) -> String? {
            guard unit.artistKey == Self.variousArtists else { return nil }
            let artists = Set(unit.tracks.map { $0.albumArtist.map(comparisonKey) })
            guard artists.count == 1, let artist = artists.first!, !Self.variousNames.contains(artist)
            else { return nil }
            return artist
        }
        var sets: [[String]: [Int]] = [:]
        for (index, unit) in units.enumerated() {
            guard let artist = namedArtist(unit) ?? unit.artistKey else { continue }
            sets[[parent(of: unit), unit.titleKey!, artist], default: []].append(index)
        }
        var taken: Set<Int> = []
        var joined: [Unit] = []
        for key in sets.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let members = sets[key]!
            let flagged = members.filter { namedArtist(units[$0]) != nil }
            // Tracks of one folder that differ are not discs.
            guard !flagged.isEmpty, flagged.count < members.count,
                Set(members.flatMap { units[$0].folders }).count == members.count
            else { continue }
            let earlier = (suggestions, placements)
            let merged = mergeSiblings(
                members.map { index in
                    var unit = units[index]
                    unit.artistKey = key[2]
                    return unit
                })
            guard merged.count == 1 else {
                (suggestions, placements) = earlier
                continue
            }
            taken.formUnion(members)
            joined += merged
        }
        return (units.indices.filter { !taken.contains($0) }.map { units[$0] }, joined)
    }

    /// Joins the discs among folders of one parent that agree on title and album artist.
    private mutating func mergeSiblings(_ units: [Unit]) -> [Unit] {
        let earlier = suggestions
        var siblings = mergeMarkedSiblings(units)
        if haveDistinctDiscTags(siblings), !isRejected(siblings) { return [combine(siblings)] }
        siblings = mergeNumberedSiblings(siblings)
        guard siblings.count > 1, !isRejected(siblings) else { return siblings }
        switch numbering(siblings) {
        case .continues:
            suggestions = earlier
            return [combine(siblings)]
        case .hasGap:
            if suggestions.count == earlier.count {
                suggestMerge(siblings, "The track numbers go on from folder to folder, with a gap.")
            }
        case .unrelated: break
        }
        return siblings
    }

    private mutating func mergeMarkedSiblings(_ units: [Unit]) -> [Unit] {
        var result: [Unit] = []
        let sets = Dictionary(grouping: units) { folder($0.folders.first!).discSetKey }
        for key in sets.keys.sorted() {
            let set = sets[key]!.sorted { $0.folders.first! < $1.folders.first! }
            let discs = set.map { folder($0.folders.first!).marker?.disc }
            guard set.count > 1, discs.contains(where: { $0 != nil }), !isRejected(set) else {
                result += set
                continue
            }
            if Set(discs).count < discs.count {
                suggestMerge(set, "Several folders have the same disc number.")
                result += set
            } else if haveNumberClash(set) {
                suggestMerge(set, "Disc and track numbers clash.")
                result += set
            } else {
                result.append(combine(set))
            }
        }
        return result
    }

    /// Folders such as "Rites #1" and "Rites #2". They can be volumes with the same title, so
    /// the file or track numbers have to agree.
    private mutating func mergeNumberedSiblings(_ units: [Unit]) -> [Unit] {
        var result: [Unit] = []
        var sets: [String: [Unit]] = [:]
        for unit in units {
            if unit.folders.count == 1, let key = folder(unit.folders.first!).numberSetKey {
                sets[key, default: []].append(unit)
            } else {
                result.append(unit)
            }
        }
        for key in sets.keys.sorted() {
            let numbered = sets[key]!.map { (folder($0.folders.first!).number!.number, $0) }
                .sorted { ($0.0, $0.1.folders.first!) < ($1.0, $1.1.folders.first!) }
            let set = numbered.map(\.1)
            guard set.count > 1, !isRejected(set) else {
                result += set
                continue
            }
            let isDistinct = Set(numbered.map(\.0)).count == set.count
            let namesAgree = numbered.allSatisfy { fileNamesAgree($0.1.tracks, disc: $0.0) }
            guard isDistinct, namesAgree || numbering(set, inOrder: true) == .continues else {
                suggestMerge(
                    set, "The folder names are numbered like discs, but nothing else confirms it.")
                result += set
                continue
            }
            let earlier = placements
            for unit in set { useFolderNumbers(unit.tracks) }
            if haveNumberClash(set) {
                placements = earlier
                suggestMerge(set, "Disc and track numbers clash.")
                result += set
            } else {
                result.append(combine(set))
            }
        }
        return result
    }

    /// Folders that look like discs of one album, where missing tags prevent an automatic merge.
    private mutating func suggestIncompleteDiscSets(_ units: [Unit], separate: Set<String>) {
        var sets: [String: Set<Int>] = [:]
        for (index, unit) in units.enumerated() {
            for path in unit.folders where !separate.contains(path) {
                sets[folder(path).discSetKey, default: []].insert(index)
            }
        }
        for key in sets.keys.sorted() {
            let members = sets[key]!.sorted().map { units[$0] }
            guard members.count > 1 else { continue }
            let folders = Set(members.flatMap(\.folders)).filter { folder($0).discSetKey == key }
            let discs = folders.map { folder($0).marker?.disc }
            let titles = Set(members.compactMap(\.titleKey))
            let artists = Set(members.compactMap(\.artistKey))
            guard folders.count > 1, discs.contains(where: { $0 != nil }),
                Set(discs).count == discs.count, titles.count <= 1, artists.count <= 1,
                members.contains(where: { $0.titleKey == nil || $0.artistKey == nil }),
                !suggestions.contains(where: {
                    $0.kind == .compilation && !folders.isDisjoint(with: $0.folders)
                })
            else { continue }
            let title =
                members.first { $0.titleKey != nil }?.tracks.first?.album
                ?? inferredTitle(folders.sorted().first!)
            suggest(
                .merge, folders.sorted(), .title(titles.first, includingUntagged: true), title,
                "The folder names differ only by disc number, but some tags are missing.")
        }
    }

    // MARK: - Helpers

    private mutating func folder(_ path: String) -> Folder {
        if let cached = folderCache[path] { return cached }
        let info = Folder(path)
        folderCache[path] = info
        return info
    }

    private mutating func titleKey(_ title: String) -> String {
        if let cached = titleKeys[title] { return cached }
        let key = titleComparisonKey(title)
        titleKeys[title] = key
        return key
    }

    private mutating func matches(_ track: GroupingTrack, _ scope: RuleScope) -> Bool {
        switch scope {
        case .allTracks: true
        case .title(let key, let includingUntagged):
            if let album = track.album { titleKey(album) == key } else { includingUntagged }
        }
    }

    private func isCompilation(_ track: GroupingTrack) -> Bool {
        track.isCompilation
            || track.albumArtist.map { Self.variousNames.contains(comparisonKey($0)) } ?? false
    }

    private func leadingNumber(_ filename: String) -> Int? {
        let digits = filename.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(digits.count),
            let next = filename.dropFirst(digits.count).first, " ._-".contains(next)
        else { return nil }
        return Int(digits)
    }

    private mutating func inferredTitle(_ path: String) -> String {
        let info = folder(path)
        guard let marker = info.marker else { return info.name }
        if !marker.title.isEmpty { return marker.title }
        return roots.contains(info.parent)
            ? info.name : (info.parent as NSString).lastPathComponent
    }

    private func combine(_ units: [Unit]) -> Unit {
        guard var result = units.first else { preconditionFailure("No units to combine") }
        for unit in units.dropFirst() {
            result.tracks += unit.tracks
            result.folders.formUnion(unit.folders)
        }
        return result
    }

    private func haveDistinctDiscTags(_ units: [Unit]) -> Bool {
        guard units.count > 1 else { return false }
        var seen: Set<Int> = []
        for unit in units {
            let discs = Set(unit.tracks.map { $0.discNumber ?? -1 })
            guard !discs.contains(-1), seen.isDisjoint(with: discs) else { return false }
            seen.formUnion(discs)
        }
        return true
    }

    /// Whether the same number on the same disc is used in two of the units. A number that is used
    /// twice in one folder does not matter here, because it is most often a copy of a file.
    private func haveNumberClash(_ units: [Unit]) -> Bool {
        var owner: [[Int]: Int] = [:]
        for (index, unit) in units.enumerated() {
            for track in unit.tracks {
                guard let number = track.trackNumber else { continue }
                let key = [placements[track.id]?.disc ?? 0, number]
                guard owner[key, default: index] == index else { return true }
                owner[key] = index
            }
        }
        return false
    }

    private mutating func parent(of unit: Unit) -> String { folder(unit.folders.first!).parent }

    /// Whether the user has said that these folders are not one album.
    private func isRejected(_ units: [Unit]) -> Bool {
        let folders = units.reduce(into: Set<String>()) { $0.formUnion($1.folders) }
        return rules.contains { rule in
            guard rule.kind == .rejectedMerge, rule.folders.intersection(folders).count > 1
            else { return false }
            return switch rule.scope {
            case .allTracks: true
            case .title(let key, _): key == nil || key == units.first?.titleKey
            }
        }
    }

    private mutating func areNumberedSet(_ paths: Set<String>) -> Bool {
        guard paths.count > 1 else { return false }
        let keys = Set(paths.map { folder($0).numberSetKey })
        let numbers = Set(paths.map { folder($0).number?.number })
        return keys.count == 1 && keys.first! != nil && numbers.count == paths.count
    }

    /// The disc tag still wins (section 5.2.1).
    private mutating func useFolderNumbers(_ tracks: [GroupingTrack]) {
        for track in tracks where track.discNumber == nil {
            placements[track.id]!.disc = folder(track.folder).number?.number
        }
    }

    /// Whether the file names start with disc and track, such as "203" for track 3 of disc 2, and
    /// the track tags agree. One or two odd files are accepted, as long as most of them fit.
    private func fileNamesAgree(_ tracks: [GroupingTrack], disc: Int) -> Bool {
        let odd = tracks.count { track in
            let digits = track.filename.prefix { $0.isASCII && $0.isNumber }
            guard (3...5).contains(digits.count), let number = Int(digits), number / 100 == disc,
                number % 100 > 0,
                let next = track.filename.dropFirst(digits.count).first, " ._-".contains(next)
            else { return true }
            return track.trackNumber.map { $0 != number % 100 } ?? false
        }
        return odd <= 2 && odd * 2 < tracks.count
    }

    private enum Numbering { case continues, hasGap, unrelated }

    /// Whether the track numbers start at 1 and go on from one folder to the next.
    /// - Parameter inOrder: The units must follow each other as they are listed.
    private func numbering(_ units: [Unit], inOrder: Bool = false) -> Numbering {
        var ranges: [ClosedRange<Int>] = []
        for unit in units {
            let numbers = unit.tracks.compactMap(\.trackNumber)
            guard numbers.count == unit.tracks.count, let low = numbers.min(), let high = numbers.max()
            else { return .unrelated }
            ranges.append(low...high)
        }
        // Different disc tags say something else than the track numbers do.
        guard Set(units.flatMap { $0.tracks.map(\.discNumber) }).count == 1 else { return .unrelated }
        if !inOrder { ranges.sort { $0.lowerBound < $1.lowerBound } }
        guard ranges.count > 1, ranges[0].lowerBound == 1,
            zip(ranges, ranges.dropFirst()).allSatisfy({ $0.upperBound < $1.lowerBound })
        else { return .unrelated }
        // The numbers come from outside, so subtract from what is known to be larger.
        return zip(ranges, ranges.dropFirst()).allSatisfy { $1.lowerBound - 1 == $0.upperBound }
            ? .continues : .hasGap
    }

    private func hasNumberClash(_ tracks: [GroupingTrack]) -> Bool {
        var seen: Set<[Int]> = []
        return tracks.contains { track in
            guard let number = track.trackNumber else { return false }
            return !seen.insert([placements[track.id]?.disc ?? 0, number]).inserted
        }
    }

    private mutating func suggestMerge(_ units: [Unit], _ reason: String) {
        suggest(
            .merge, units.flatMap(\.folders).sorted(),
            .title(units.first?.titleKey, includingUntagged: false),
            units.first?.tracks.first?.album ?? "", reason)
    }

    private mutating func suggest(
        _ kind: GroupingSuggestion.Kind, _ folders: [String], _ scope: RuleScope, _ title: String,
        _ reason: String
    ) {
        suggestions.append(
            GroupingSuggestion(
                kind: kind, folders: folders, scope: scope, title: title, reason: reason))
    }

    /// Joins compilation suggestions for discs of one set, and drops those already rejected.
    private mutating func visibleSuggestions() -> [GroupingSuggestion] {
        var joined: [GroupingSuggestion] = []
        var positions: [String: Int] = [:]
        for suggestion in suggestions {
            if suggestion.kind == .compilation {
                let key = folder(suggestion.folders[0]).discSetKey + "\u{0}\(suggestion.scope)"
                if let position = positions[key] {
                    joined[position].folders += suggestion.folders
                    continue
                }
                positions[key] = joined.count
            }
            joined.append(suggestion)
        }
        return joined.filter { suggestion in
            let rejection: FolderRule.Kind =
                suggestion.kind == .merge ? .rejectedMerge : .rejectedCompilation
            return !rules.contains {
                $0.kind == rejection && $0.scope == suggestion.scope
                    && $0.folders == Set(suggestion.folders)
            }
        }
    }

    private mutating func album(_ unit: Unit) -> GroupedAlbum {
        let isCompilation = unit.artistKey == Self.variousArtists
        var title = mostCommon(unit.tracks.compactMap(\.album))
        if unit.folders.count > 1, let tagged = title, let marker = DiscMarker(tagged),
            !marker.title.isEmpty
        {
            title = marker.title
        }
        if title == nil, !unit.isLoose { title = inferredTitle(unit.folders.sorted().first!) }
        let artist =
            isCompilation
            ? "Various Artists"
            : unit.artistKey.flatMap { key in
                mostCommon(
                    unit.tracks.compactMap { $0.albumArtist ?? $0.artist }
                        .filter { comparisonKey($0) == key })
            }
        return GroupedAlbum(
            trackIDs: unit.tracks.map(\.id), title: title,
            artist: unit.isLoose ? unit.tracks[0].albumArtist ?? unit.tracks[0].artist : artist,
            isCompilation: isCompilation, isInferred: unit.isInferred,
            isSingle: unit.tracks.count == 1, hasNumberClash: hasNumberClash(unit.tracks))
    }

    private func mostCommon(_ values: [String]) -> String? {
        var counts: [String: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }
}

extension FolderRule {
    /// The rule that records the user's answer to a suggestion.
    init(id: Int64 = 0, suggestion: GroupingSuggestion, accepted: Bool) {
        let kind: Kind =
            switch (suggestion.kind, accepted) {
            case (.merge, true): .sameAlbum
            case (.merge, false): .rejectedMerge
            case (.compilation, true): .compilation
            case (.compilation, false): .rejectedCompilation
            }
        self.init(
            id: id, kind: kind, folders: Set(suggestion.folders), scope: suggestion.scope)
    }
}
