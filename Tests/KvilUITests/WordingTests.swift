import Foundation
import Testing

@testable import KvilLibrary
@testable import KvilUI

private func album(_ change: (inout LibraryAlbum) -> Void = { _ in }) -> LibraryAlbum {
    var album = LibraryAlbum(
        id: 1, title: "Rites", artist: "Jan", isCompilation: false, isInferred: false, isSingle: false,
        hasNumberClash: false, trackCount: 2, genres: [], date: nil, isFavorite: false)
    change(&album)
    return album
}
private func track(_ change: (inout LibraryTrack) -> Void = { _ in }) -> LibraryTrack {
    var track = LibraryTrack(
        id: 1, path: "/m/01 One.flac", title: nil, artist: "Jan", album: "Rites", genre: nil, trackNumber: nil,
        format: "FLAC", isLossless: true, duration: 60, albumID: 1, taggingFidelity: .tagged, fidelityReason: "",
        isMeasured: true)
    change(&track)
    return track
}

/// The words of the pages, for the cases that a small test library does not have.
struct WordingTests {
    @Test("UI-012: every way to group folders has its name, sign and question")
    func grouping() throws {
        #expect(FolderText.choices.map(FolderText.choice) == [
            "Automatic Grouping", "One Album", "Separate Albums", "Compilation",
        ])
        func mark(_ kind: FolderRule.Kind, _ count: Int) -> FolderMark {
            FolderMark(kind: kind, folders: Set((1...count).map { "/m/\($0)" }))
        }
        #expect(FolderText.mark(mark(.separate, 3)) == "You chose to keep this folder’s albums separate")
        #expect(FolderText.mark(mark(.compilation, 1)) == "You marked this as a compilation")
        #expect(FolderText.mark(mark(.compilation, 2)) == "You marked this as a compilation, together with 1 other folder")
        #expect(FolderText.mark(mark(.sameAlbum, 1)) == "You marked this as one album")
        #expect(FolderText.mark(mark(.sameAlbum, 3)) == "You marked this as one album, together with 2 other folders")
        let signs = [FolderRule.Kind.separate, .compilation, .sameAlbum].map { FolderText.symbol(mark($0, 1)) }
        #expect(Set(signs).count == 3)

        let root = LibraryRoot(
            id: 1, path: "/m", volumeID: nil, isLocal: true, isOnline: true, isScanPending: false, trackCount: 10)
        let tree = FolderTree(
            roots: [root], folders: (1...10).map { LibraryFolder(path: "/m/Box/\($0)", trackCount: 1, albums: ["A"]) })
        func question(_ kind: FolderRule.Kind?) throws -> String {
            FolderText.question(try #require(GroupingRequest(kind, ["/m/Box"], in: tree)))
        }
        #expect(try question(.sameAlbum) == "Make one album of 10 folders?")
        #expect(try question(.separate) == "Keep the albums of 10 folders separate?")
        #expect(try question(.compilation) == "Make one compilation of 10 folders?")
        #expect(try question(nil) == "Group 10 folders automatically?")
        let lines = FolderText.explanation(try #require(GroupingRequest(nil, ["/m/Box"], in: tree)))
            .components(separatedBy: "\n")
        #expect(Array(lines[1...9]) == (1...8).map { "Box/\($0)" } + ["and 2 more"])
        #expect(lines.last == "Your files are not changed.")
        let folder = try #require(tree.nodes["/m/Box/3"])
        #expect(FolderText.caption(folder, showsPath: false) == "A")
        #expect(FolderText.caption(try #require(tree.nodes["/m/Box"]), showsPath: false) == nil)
    }

    @Test("UI-018, LIB-006: the overview of folders, problems and measurements")
    func overview() {
        var root = LibraryRoot(
            id: 1, path: "/m/Music", volumeID: nil, isLocal: true, isOnline: true, isScanPending: false, trackCount: 1)
        #expect(LibraryText.folderStatus(root) == "1 track")
        root.isOnline = false
        #expect(LibraryText.folderStatus(root) == "Offline, 1 track kept")

        var snapshot = LibrarySnapshot()
        (snapshot.trackCount, snapshot.albumCount, snapshot.singleCount) = (12, 1, 0)
        #expect(LibraryText.summary(snapshot) == "12 tracks, 1 album, 0 singles")
        snapshot.issueCount = 1
        snapshot.issues = [ScanIssue(path: "/m/a", reason: "x")]
        #expect(LibraryText.issues(snapshot) == "1 file could not be read")
        snapshot.issueCount = 300
        #expect(LibraryText.issues(snapshot) == "300 files could not be read (first 1 shown)")

        func question(_ kind: GroupingSuggestion.Kind) -> String {
            LibraryText.question(
                GroupingSuggestion(kind: kind, folders: ["/m"], scope: .allTracks, title: "Rites", reason: ""))
        }
        #expect(question(.merge) == "Is this one album: “Rites”?")
        #expect(question(.compilation) == "Is “Rites” a compilation?")

        var status = LoudnessStatus()
        #expect(LibraryText.loudness(status) == "0 of 0 tracks measured" && LibraryText.progress(status) == 0)
        (status.total, status.measured, status.isPaused) = (4, 1, true)
        #expect(LibraryText.loudness(status) == "1 of 4 tracks measured. Paused.")
        #expect(LibraryText.progress(status) == 0.25)
    }

    @Test("NORM-030: a difference shows both sets of values")
    func difference() {
        let difference = LoudnessDifference(
            path: "/m/a", logged: .init(loudness: -10, range: 5, truePeak: -1),
            measured: .init(loudness: -12.3, range: 5.5, truePeak: 0.2))
        let lines = LibraryText.difference(difference).components(separatedBy: "\n")
        #expect(lines.count == 2 && lines[0].hasPrefix("Log: ") && lines[1].hasPrefix("Measured: "))
        #expect(lines[0].contains("10") && lines[1].contains("LUFS") && lines[1].contains("dBTP"))
        #expect(lines[0].dropFirst(5) != lines[1].dropFirst(10))
    }

    @Test("META-004: what is unknown is called that, and never guessed")
    func unknown() {
        let nameless = album { ($0.title, $0.artist) = (nil, nil) }
        #expect(PlaybackText.artistAndTitle(nameless) == "Unknown artist – Unknown album")
        #expect(PlaybackText.artist(album { ($0.artist, $0.isCompilation) = (nil, true) }) == "Various Artists")
        #expect(PlaybackText.title(track()) == "01 One", "The name of the file")
        #expect(PlaybackText.title(track { $0.title = "One" }) == "One")
        #expect(PlaybackText.number(track()) == "")
        #expect(PlaybackText.number(track { $0.trackNumber = 3 }) == "3")
        #expect(PlaybackText.number(track { ($0.disc, $0.trackNumber) = (2, 3) }) == "2-3")
        #expect(PlaybackText.duration(nil) == "" && PlaybackText.duration(3599.6) == "60:00")
    }

    @Test("META-017: genres, years and format of an album in one line")
    func details() {
        let full = album {
            ($0.genres, $0.date, $0.originalDate, $0.isSingle) = (["Jazz", "Pop"], "1997-05-01", "1959", true)
        }
        #expect(PlaybackText.details(full, formats: ["FLAC"]) == "Jazz, Pop · 1959, reissued 1997 · Single · FLAC")
        #expect(PlaybackText.details(album(), formats: ["AAC", "MP3"]) == "", "Formats that differ are on each track")
        #expect(PlaybackText.details(full, playing: track()) == "1959, reissued 1997 · FLAC")
        #expect(PlaybackText.details(album(), playing: track { $0.format = nil }) == "")
        #expect(PlaybackText.details(nil, playing: track()) == "FLAC")
        #expect(PlaybackText.years(album { ($0.date, $0.originalDate) = ("1959", "1997") }) == "1997")
        #expect(PlaybackText.years(album { $0.originalDate = "1959" }) == "1959")
        #expect(PlaybackText.years(album { $0.date = "May 1959" }) == nil)
        #expect(PlaybackText.remarks(album()) == [])
        #expect(
            PlaybackText.remarks(album { ($0.isInferred, $0.hasNumberClash) = (true, true) })
                == ["Grouped by folder, not by tags", "Some track numbers are used twice"])
    }

    @Test("The length of an album is left out unless every track has one", arguments: [
        ([30.0, 20.0], "2 tracks, 1 minute"), ([5000, 1000], "2 tracks, 1 hour 40 minutes"),
        ([3600, 3600], "2 tracks, 2 hours"), ([60, nil], "2 tracks"), ([], "2 tracks"),
    ] as [([Double?], String)])
    func length(_ durations: [Double?], _ expected: String) {
        #expect(PlaybackText.summary(album(), durations.map { seconds in track { $0.duration = seconds } }) == expected)
    }

    @Test("A length that makes no sense, from a file or a device, is left out", arguments: [
        .infinity, -.infinity, .nan, 1e300, 1e19, -5,
    ] as [Double])
    func impossibleLength(_ seconds: Double) {
        #expect(PlaybackText.duration(seconds) == "")
        #expect(PlaybackText.summary(album(), [track { $0.duration = seconds }, track()]) == "2 tracks")
    }
}
