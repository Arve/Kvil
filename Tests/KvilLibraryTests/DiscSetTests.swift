import Foundation
import Testing

@testable import KvilLibrary

/// One folder of tracks. The numbers go into the tags, and the names of the files are free.
private func disc(
    _ folder: String, from id: Int64, _ numbers: [Int], album: String = "Rites",
    albumArtist: String? = "Jan", artist: String = "Jan", tag: Int? = nil, compilation: Bool = false,
    prefix: Int? = nil
) -> [GroupingTrack] {
    numbers.enumerated().map { i, number in
        let name = prefix.map { "\($0 * 100 + number)" } ?? "0\(number)"
        return GroupingTrack(
            id: id + Int64(i), folder: folder, filename: "\(name)-x\(i).flac", album: album,
            albumArtist: albumArtist, artist: artist, isCompilation: compilation,
            trackNumber: number, discNumber: tag)
    }
}

private func sizes(_ result: GroupingResult) -> [Int] { result.albums.map(\.trackIDs.count).sorted() }

private func discs(_ result: GroupingResult, _ ids: Int64...) -> [Int?] {
    ids.map { result.placements[$0]?.disc }
}

/// META-012: box sets whose tags say too little (section 5.2.1).
struct DiscSetTests {
    // MARK: "#1" in folder names

    @Test("Section 5.2.1: a number after # at the end of a folder name")
    func folderNumbers() {
        #expect(FolderNumber("Rites #2") == FolderNumber("Rites #02"))
        #expect(FolderNumber("Rites #2")?.title == "Rites")
        #expect(FolderNumber("Rites #2")?.number == 2)
        for name in ["Rites", "Rites 2", "Rites #", "Rites #2 Live", "C#2", "Rites #1234"] {
            #expect(FolderNumber(name) == nil, "\(name)")
        }
        // Not a disc marker, which would also count in titles.
        #expect(DiscMarker("Rites #2") == nil)
    }

    @Test("META-012: folders numbered with # join when the file names have disc and track")
    func numberedFolders() {
        let result = AlbumGrouper.group(
            disc("/m/Rites #1", from: 1, [1, 2, 3], prefix: 1)
                + disc("/m/Rites #2", from: 11, [1, 2, 3], prefix: 2)
                + disc("/m/Rites #10", from: 21, [1, 2, 3], prefix: 10))
        #expect(sizes(result) == [9])
        #expect(discs(result, 1, 11, 21) == [1, 2, 10])
        #expect(result.suggestions.isEmpty)
    }

    @Test("META-012: one file with a wrong number does not stop a set")
    func oddFile() {
        var second = disc("/m/Rites #2", from: 11, [1, 2, 3, 4], prefix: 2)
        second[3].trackNumber = 1
        let result = AlbumGrouper.group(disc("/m/Rites #1", from: 1, [1, 2, 3], prefix: 1) + second)
        #expect(sizes(result) == [7])
        #expect(result.albums[0].hasNumberClash)
    }

    @Test("META-014: # alone is only a suggestion, because it can be a volume or an edition")
    func numberedFoldersWithoutEvidence() {
        let plain = AlbumGrouper.group(
            disc("/m/Rites #1", from: 1, [1, 2, 3]) + disc("/m/Rites #2", from: 11, [1, 2, 3]))
        #expect(sizes(plain) == [3, 3])
        #expect(plain.suggestions.map(\.kind) == [.merge])
        #expect(discs(plain, 1, 11) == [nil, nil])

        let wrongDisc = AlbumGrouper.group(
            disc("/m/Rites #1", from: 1, [1, 2, 3], prefix: 1)
                + disc("/m/Rites #2", from: 11, [1, 2, 3], prefix: 3))
        #expect(sizes(wrongDisc) == [3, 3])
    }

    @Test("META-013: volumes with titles of their own stay apart")
    func volumes() {
        let result = AlbumGrouper.group(
            disc("/m/Hits #1", from: 1, [1, 2, 3], album: "Hits #1", prefix: 1)
                + disc("/m/Hits #2", from: 11, [1, 2, 3], album: "Hits #2", prefix: 2))
        #expect(sizes(result) == [3, 3])
        #expect(result.suggestions.isEmpty)
    }

    @Test("UI-012: folders numbered with # that the user joins are sorted by disc")
    func joinedByHand() {
        let input = disc("/m/Rites #1", from: 1, [1, 2, 3]) + disc("/m/Rites #2", from: 11, [1, 2, 3])
        let rule = FolderRule(
            id: 1, kind: .sameAlbum, folders: ["/m/Rites #1", "/m/Rites #2"], scope: .allTracks)
        let result = AlbumGrouper.group(input, rules: [rule])
        #expect(sizes(result) == [6])
        #expect(discs(result, 1, 11) == [1, 2])
    }

    // MARK: Numbers that go on

    @Test("META-012: track numbers that go on in the next folder join the folders")
    func continuedNumbers() {
        let result = AlbumGrouper.group(
            disc("/m/Rites, morning", from: 1, [1, 2, 3]) + disc("/m/Rites, evening", from: 11, [4, 5]))
        #expect(sizes(result) == [5])
        #expect(result.suggestions.isEmpty)
    }

    @Test("META-012: a gap between the folders is only a suggestion")
    func gap() {
        let result = AlbumGrouper.group(
            disc("/m/Rites, morning", from: 1, [1, 2, 3]) + disc("/m/Rites, evening", from: 11, [5, 6]))
        #expect(sizes(result) == [3, 2].sorted())
        #expect(result.suggestions.map(\.kind) == [.merge])
    }

    @Test("META-014: editions beside each other stay apart without a question")
    func editions() {
        let result = AlbumGrouper.group(
            disc("/m/Rites (1998)", from: 1, [1, 2, 3]) + disc("/m/Rites (2009)", from: 11, [1, 2, 3, 4]))
        #expect(sizes(result) == [3, 4])
        #expect(result.suggestions.isEmpty)
    }

    @Test("Folders that are not beside each other are never joined by their numbers")
    func continuedNumbersElsewhere() {
        let result = AlbumGrouper.group(
            disc("/a/Rites", from: 1, [1, 2, 3]) + disc("/b/Rites", from: 11, [4, 5]))
        #expect(sizes(result) == [2, 3])
    }

    @Test("Track numbers that make no sense do not crash", arguments: [Int.max, Int.min, -1, 0])
    func strangeNumbers(number: Int) {
        for name in ["Rites #", "Rites CD", "Rites "] {
            let result = AlbumGrouper.group(
                disc("/m/\(name)1", from: 1, [1, 2]).map { track in
                    var track = track
                    if track.id == 2 { track.trackNumber = number }
                    return track
                } + disc("/m/\(name)2", from: 11, [3, 4]))
            #expect(result.albums.map(\.trackIDs.count).reduce(0, +) == 4)
        }
    }

    // MARK: Copies, choices and compilation marks

    @Test("META-012: a number used twice in one folder does not split the set, but is shown")
    func copyInOneFolder() {
        let result = AlbumGrouper.group(
            disc("/m/Rites CD1", from: 1, [1, 2], tag: 1)
                + disc("/m/Rites CD2", from: 11, [3, 4, 4], tag: 2))
        #expect(sizes(result) == [5])
        #expect(result.albums[0].hasNumberClash)
        #expect(result.suggestions.isEmpty)
    }

    @Test("UI-012: a choice about one disc does not keep it out of its set")
    func choiceAboutOneDisc() {
        var second = disc("/m/Rites CD2", from: 11, [1, 2, 3])
        second[2].album = nil
        let input = disc("/m/Rites CD1", from: 1, [1, 2, 3]) + second
        let folders: Set = ["/m/Rites CD2"]
        let same = FolderRule(
            id: 1, kind: .sameAlbum, folders: folders, scope: .title("rites", includingUntagged: true))
        let result = AlbumGrouper.group(input, rules: [same])
        #expect(sizes(result) == [6])
        #expect(result.placements[13]?.reason == "Placed by your choice")

        let separate = FolderRule(id: 2, kind: .separate, folders: folders, scope: .allTracks)
        #expect(sizes(AlbumGrouper.group(input, rules: [same, separate])).contains(6) == false)
    }

    @Test("UI-012: one album of several titles is not joined with others by itself")
    func choiceWithSeveralTitles() {
        let second = disc("/m/Rites CD2", from: 11, [1, 2])
            + disc("/m/Rites CD2", from: 21, [3], album: "Other")
        let rule = FolderRule(id: 1, kind: .sameAlbum, folders: ["/m/Rites CD2"], scope: .allTracks)
        let result = AlbumGrouper.group(disc("/m/Rites CD1", from: 1, [1, 2]) + second, rules: [rule])
        #expect(sizes(result) == [2, 3])
    }

    @Test(
        "META-002: folders that the user keeps apart stay apart",
        arguments: ["Rites #", "Rites CD", "Rites part "])
    func rejected(name: String) {
        let input =
            disc("/m/\(name)1", from: 1, [1, 2, 3], prefix: 1)
            + disc("/m/\(name)2", from: 11, [4, 5, 6], prefix: 2)
        #expect(sizes(AlbumGrouper.group(input)) == [6])
        let no = FolderRule(
            id: 1, kind: .rejectedMerge, folders: ["/m/\(name)1", "/m/\(name)2"],
            scope: .title("rites", includingUntagged: false))
        let result = AlbumGrouper.group(input, rules: [no])
        #expect(sizes(result) == [3, 3])
        #expect(result.suggestions.isEmpty)
    }

    @Test("META-011: a compilation mark on only some discs does not split a set")
    func partlyFlagged() {
        let first = disc("/m/Rites CD1", from: 1, [1, 2, 3])
        let result = AlbumGrouper.group(
            first + disc("/m/Rites CD2", from: 11, [1, 2, 3], compilation: true)
                + disc("/m/Rites CD3", from: 21, [1, 2, 3], compilation: true))
        #expect(sizes(result) == [9])
        #expect(result.albums[0].artist == "Jan")
        #expect(result.albums[0].isCompilation == false)

        // Without another disc that says otherwise, or with another artist, the mark counts.
        let alone = AlbumGrouper.group(disc("/m/Rites CD2", from: 11, [1, 2, 3], compilation: true))
        #expect(alone.albums.map(\.isCompilation) == [true])
        let other = AlbumGrouper.group(
            first + disc("/m/Rites CD2", from: 11, [1, 2, 3], albumArtist: "Eva", compilation: true))
        #expect(sizes(other) == [3, 3])
        let clash = AlbumGrouper.group(
            first + disc("/m/Rites (2009)", from: 11, [1, 2, 3], compilation: true))
        #expect(sizes(clash) == [3, 3])
        #expect(clash.albums.contains { $0.isCompilation })
    }

    // MARK: Existing libraries

    @Test("META-012: an existing library is grouped again once when the rules have changed")
    func regroupsAfterUpdate() async throws {
        let folder = try TestFolder()
        try folder.album("music/Rites", seed: 10)
        let library = try folder.library()
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        #expect(try await library.store.isGroupingOutdated() == false)
        // As an earlier version would have left it.
        try await library.store.pretendEarlierGrouping()

        let count = await library.groupings
        await library.start()
        await library.waitUntilIdle()
        #expect(await library.groupings > count)
        #expect(try await library.store.isGroupingOutdated() == false)
        #expect(try await library.albums().map(\.title) == ["Rites"])
    }
}

extension LibraryStore {
    fileprivate func pretendEarlierGrouping() throws { try db.script("PRAGMA application_id = 0") }
}
