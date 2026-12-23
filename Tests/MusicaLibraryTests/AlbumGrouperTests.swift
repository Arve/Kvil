import Testing

@testable import MusicaLibrary

/// Builds `count` numbered tracks in one folder. IDs start at `id`.
private func tracks(
    _ folder: String, from id: Int64, count: Int = 3, album: String? = "Rites",
    albumArtist: String? = "Jan", artists: [String?] = ["Jan"], disc: Int? = nil,
    compilation: Bool = false, numbered: Bool = true
) -> [GroupingTrack] {
    (0..<count).map { i in
        GroupingTrack(
            id: id + Int64(i), folder: folder, filename: numbered ? "0\(i + 1) x.flac" : "x\(i).flac",
            album: album, albumArtist: albumArtist, artist: artists[i % artists.count],
            isCompilation: compilation, trackNumber: numbered ? i + 1 : nil, discNumber: disc)
    }
}

private func sizes(_ result: GroupingResult) -> [Int] {
    result.albums.map(\.trackIDs.count).sorted()
}

private func rule(_ suggestion: GroupingSuggestion, accept: Bool) -> FolderRule {
    FolderRule(id: 1, suggestion: suggestion, accepted: accept)
}

struct AlbumGrouperTests {
    // MARK: Automatic merging

    @Test("META-012: sibling folders differing only by disc marker merge")
    func markedSiblings() throws {
        let result = AlbumGrouper.group(
            tracks("/m/Rites - CD1", from: 1, album: "Rites CD1")
                + tracks("/m/Rites - CD2", from: 11, album: "rites  (Disc 2)"))
        #expect(sizes(result) == [6])
        #expect(result.albums[0].title == "Rites" || result.albums[0].title == "rites")
        #expect(result.placements[1]?.disc == 1)
        #expect(result.placements[11]?.disc == 2)
        #expect(result.suggestions.isEmpty)
    }

    @Test("META-012: marker-named subfolders of one parent merge")
    func markerSubfolders() {
        let result = AlbumGrouper.group(
            tracks("/m/Rites/CD1", from: 1) + tracks("/m/Rites/Disc 2", from: 11))
        #expect(sizes(result) == [6])
    }

    @Test("META-012: sibling folders with distinct disc tags merge")
    func discTags() {
        let result = AlbumGrouper.group(
            tracks("/m/First", from: 1, disc: 1) + tracks("/m/Second", from: 11, disc: 2))
        #expect(sizes(result) == [6])
    }

    @Test("Section 5.2.1: the disc tag wins over the folder marker")
    func discTagWins() {
        let result = AlbumGrouper.group(tracks("/m/Rites CD1", from: 1, disc: 4))
        #expect(result.placements[1]?.disc == 4)
    }

    @Test("META-005, META-014: editions in separate folders stay separate")
    func editions() {
        let result = AlbumGrouper.group(
            tracks("/m/Rites (1998)", from: 1, disc: 1) + tracks("/m/Box/Rites", from: 11, disc: 1))
        #expect(sizes(result) == [3, 3])
        #expect(result.suggestions.isEmpty)
    }

    @Test("META-013: differing album or album artist tags keep albums separate")
    func tagsWin() {
        let result = AlbumGrouper.group(
            tracks("/m/Rites CD1", from: 1) + tracks("/m/Rites CD2", from: 11, albumArtist: "Eva")
                + tracks("/m/Rites CD3", from: 21, album: "Other"))
        #expect(sizes(result) == [3, 3, 3])
        #expect(result.suggestions.isEmpty)
    }

    // MARK: Album artist and compilations

    @Test("Section 5.2.1: a shared track artist stands in for a missing album artist")
    func sharedArtist() {
        let result = AlbumGrouper.group(tracks("/m/Rites", from: 1, albumArtist: nil))
        #expect(result.albums.map(\.artist) == ["Jan"])
    }

    @Test(
        "META-006, META-011: the flag or a Various Artists name makes a compilation",
        arguments: [(true, nil), (false, "VA"), (false, "various"), (false, "Various Artists")])
    func compilations(flag: Bool, albumArtist: String?) {
        let result = AlbumGrouper.group(
            tracks(
                "/m/Hits CD1", from: 1, albumArtist: albumArtist, artists: ["A", "B"],
                compilation: flag)
                + tracks(
                    "/m/Hits CD2", from: 11, albumArtist: albumArtist, artists: ["C", "D"],
                    compilation: flag))
        #expect(sizes(result) == [6])
        #expect(result.albums[0].isCompilation)
        #expect(result.albums[0].artist == "Various Artists")
    }

    @Test("Section 5.2.1: differing artists suggest a compilation; accepting merges the discs")
    func suggestedCompilation() throws {
        let input =
            tracks("/m/Hits CD1", from: 1, albumArtist: nil, artists: ["A", "B"])
            + tracks("/m/Hits CD2", from: 11, albumArtist: nil, artists: ["C", "D"])
        let result = AlbumGrouper.group(input)
        #expect(sizes(result) == [3, 3])
        let suggestion = try #require(result.suggestions.first)
        #expect(result.suggestions.count == 1)
        #expect(suggestion.kind == .compilation)
        #expect(suggestion.folders == ["/m/Hits CD1", "/m/Hits CD2"])

        let accepted = AlbumGrouper.group(input, rules: [rule(suggestion, accept: true)])
        #expect(sizes(accepted) == [6])
        #expect(accepted.suggestions.isEmpty)
    }

    // MARK: Suggestions

    @Test("META-012: missing tags on one disc suggest a merge; the answer is kept")
    func missingTags() throws {
        let input =
            tracks("/m/Rites CD1", from: 1)
            + tracks("/m/Rites CD2", from: 11, album: nil, albumArtist: nil)
        let result = AlbumGrouper.group(input)
        #expect(sizes(result) == [3, 3])
        let suggestion = try #require(result.suggestions.first)
        #expect(suggestion.kind == .merge)

        let accepted = AlbumGrouper.group(input, rules: [rule(suggestion, accept: true)])
        #expect(sizes(accepted) == [6])
        #expect(accepted.suggestions.isEmpty)
        #expect(accepted.placements[11]?.fidelity == .inferred)

        let rejected = AlbumGrouper.group(input, rules: [rule(suggestion, accept: false)])
        #expect(sizes(rejected) == [3, 3])
        #expect(rejected.suggestions.isEmpty)
    }

    @Test("META-012: complementary discs in distant folders are only suggested")
    func distantFolders() {
        let result = AlbumGrouper.group(
            tracks("/a/Rites", from: 1, disc: 1) + tracks("/b/Rites", from: 11, disc: 2))
        #expect(sizes(result) == [3, 3])
        #expect(result.suggestions.map(\.kind) == [.merge])
    }

    @Test("Section 5.2.1: clashing disc and track numbers are shown, not merged")
    func clash() {
        let result = AlbumGrouper.group(
            tracks("/m/Rites CD1", from: 1, disc: 1) + tracks("/m/Rites CD2", from: 11, disc: 1))
        #expect(sizes(result) == [3, 3])
        #expect(result.suggestions.map(\.reason) == ["Disc and track numbers clash."])
    }

    // MARK: Inferred albums and singles

    @Test("META-015, META-016: untagged tracks with a number sequence form an inferred album")
    func inferredBySequence() {
        let result = AlbumGrouper.group(
            tracks("/m/Live 98", from: 1, album: nil, albumArtist: nil, artists: [nil]),
            roots: ["/m"])
        #expect(sizes(result) == [3])
        #expect(result.albums[0].title == "Live 98")
        #expect(result.albums[0].artist == nil)
        #expect(result.albums[0].isInferred)
        #expect(result.placements[1]?.fidelity == .inferred)
    }

    @Test("META-015: other markers, one at a time")
    func inferredByOtherMarkers() {
        func untagged(_ folder: String, _ artists: [String?]) -> GroupingResult {
            AlbumGrouper.group(
                tracks(
                    folder, from: 1, album: nil, albumArtist: nil, artists: artists,
                    numbered: false), roots: ["/m"])
        }
        #expect(sizes(untagged("/m/Mix", ["Jan"])) == [3])
        #expect(sizes(untagged("/m/Jan/Mix", ["Jan", nil])) == [3])
        #expect(sizes(untagged("/m/Mix CD1", ["A", "B"])) == [3])
        #expect(sizes(untagged("/m/Mix", ["A", "B"])) == [1, 1, 1])
        #expect(sizes(untagged("/m/Mix", [nil])) == [1, 1, 1])
    }

    @Test("META-015: a selected root is never an inferred album")
    func rootIsNotAnAlbum() {
        let result = AlbumGrouper.group(
            tracks("/m", from: 1, album: nil, albumArtist: nil), roots: ["/m"])
        #expect(sizes(result) == [1, 1, 1])
        #expect(result.albums.map(\.isSingle) == [true, true, true])
        #expect(result.placements[1]?.fidelity == .low)
    }

    @Test("Section 5.2.2: a folder that is only a marker takes its parent's name")
    func markerOnlyName() {
        let result = AlbumGrouper.group(
            tracks("/m/Rites/CD1", from: 1, album: nil, albumArtist: nil), roots: ["/m"])
        #expect(result.albums.map(\.title) == ["Rites"])
    }

    @Test("Section 5.2.2: untagged tracks beside a tagged album are suggested, not merged")
    func untaggedBesideAlbum() throws {
        let input =
            tracks("/m/Rites", from: 1) + tracks("/m/Rites", from: 11, count: 1, album: nil)
        let result = AlbumGrouper.group(input)
        #expect(sizes(result) == [1, 3])
        let suggestion = try #require(result.suggestions.first)
        #expect(
            sizes(AlbumGrouper.group(input, rules: [rule(suggestion, accept: true)])) == [4])
    }

    @Test("LIB-012: the only track of an album is a single")
    func singles() {
        let result = AlbumGrouper.group(tracks("/m/One", from: 1, count: 1))
        #expect(result.albums.map(\.isSingle) == [true])
    }

    // MARK: User overrides

    @Test("UI-012, META-002: folder overrides win, and the newest wins over older ones")
    func overrides() {
        let input =
            tracks("/a/One", from: 1, album: "One") + tracks("/b/Two", from: 11, album: "Two")
        let folders: Set = ["/a/One", "/b/Two"]
        let same = FolderRule(id: 1, kind: .sameAlbum, folders: folders, scope: .allTracks)
        let compilation = FolderRule(id: 2, kind: .compilation, folders: folders, scope: .allTracks)
        let separate = FolderRule(id: 3, kind: .separate, folders: folders, scope: .allTracks)

        #expect(sizes(AlbumGrouper.group(input, rules: [same])) == [6])
        let various = AlbumGrouper.group(input, rules: [compilation, same])
        #expect(sizes(various) == [6])
        #expect(various.albums[0].isCompilation)
        #expect(sizes(AlbumGrouper.group(input, rules: [same, compilation, separate])) == [3, 3])
    }

    @Test("UI-012: separate keeps apart folders that would merge")
    func separateOverride() {
        let input = tracks("/m/Rites CD1", from: 1) + tracks("/m/Rites CD2", from: 11)
        let separate = FolderRule(
            id: 1, kind: .separate, folders: ["/m/Rites CD1", "/m/Rites CD2"], scope: .allTracks)
        let result = AlbumGrouper.group(input, rules: [separate])
        #expect(sizes(result) == [3, 3])
        #expect(result.suggestions.isEmpty)
    }
}
