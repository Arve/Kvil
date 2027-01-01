import Foundation
import Testing

@testable import KvilLibrary
@testable import KvilUI

private func root(_ path: String, isOnline: Bool = true) -> LibraryRoot {
    LibraryRoot(
        id: Int64(path.count), path: path, volumeID: nil, isLocal: true, isOnline: isOnline,
        isScanPending: false, trackCount: 0)
}

struct FolderTreeTests {
    private let tree = FolderTree(
        roots: [root("/x/Music"), root("/y/Music", isOnline: false), root("/x/Music/Eno/Extra")],
        folders: [
            LibraryFolder(path: "/x/Music/Bach/Mass 2", trackCount: 2, albums: ["Mass"]),
            LibraryFolder(path: "/x/Music/Bach/Mass 10", trackCount: 3, albums: ["Mass 10"]),
            LibraryFolder(path: "/x/Music/Eno", trackCount: 1),
            LibraryFolder(path: "/x/Music/Eno/Extra/One", trackCount: 4, albums: ["P", "Q"]),
            LibraryFolder(path: "/y/Music/Bass", trackCount: 5),
            LibraryFolder(path: "/elsewhere", trackCount: 5),
        ])

    @Test("UI-016, UI-017: each root is a top-level entry, and nested roots repeat nothing")
    func roots() {
        #expect(tree.roots == ["/x/Music/Eno/Extra", "/x/Music", "/y/Music"])
        #expect(tree.nodes["/x/Music/Eno"]?.children == [])
        #expect(tree.nodes["/elsewhere"] == nil)
        #expect(tree.needsPath(tree.nodes["/x/Music"]!))
        #expect(!tree.needsPath(tree.nodes["/x/Music/Eno/Extra"]!))
    }

    @Test("UI-011: open folders show what is below them, in natural order")
    func rows() {
        #expect(tree.rows(expanded: []).map(\.path) == tree.roots)
        let rows = tree.rows(expanded: ["/x/Music", "/x/Music/Bach"])
        #expect(
            rows.map(\.name) == ["Extra", "Music", "Bach", "Mass 2", "Mass 10", "Eno", "Music"])
        #expect(rows.map(\.depth) == [0, 0, 1, 2, 2, 1, 0])
    }

    @Test("UI-018: an unavailable root is marked and keeps its folders")
    func offline() {
        let node = tree.nodes["/y/Music"]!
        #expect(FolderText.caption(node, showsPath: true) == "Offline · /y/Music")
        #expect(tree.nodes["/y/Music/Bass"]?.isOffline == true)
    }

    @Test("UI-012: marking a folder includes the music below it, and says so")
    func including() throws {
        #expect(tree.musicFolders(in: ["/x/Music"]).count == 3)
        #expect(tree.trackCount(in: ["/x/Music", "/x/Music/Bach"]) == 6)
        let request = try #require(GroupingRequest(.sameAlbum, ["/x/Music/Bach"], in: tree))
        #expect(request.included == ["/x/Music/Bach/Mass 2", "/x/Music/Bach/Mass 10"])
        #expect(FolderText.question(request) == "Make one album of 2 folders?")
        #expect(FolderText.explanation(request).contains("Bach/Mass 2\nBach/Mass 10"))
        let direct = try #require(GroupingRequest(nil, ["/x/Music/Eno"], in: tree))
        #expect(direct.included.isEmpty)
        #expect(GroupingRequest(nil, ["/missing"], in: tree) == nil)
    }

    @Test("Captions name the album only where the folder does not")
    func captions() {
        func caption(_ path: String) -> String? {
            FolderText.caption(tree.nodes[path]!, showsPath: false)
        }
        #expect(caption("/x/Music/Bach/Mass 2") == "Mass")
        #expect(caption("/x/Music/Bach/Mass 10") == nil)
        #expect(caption("/x/Music/Eno/Extra/One") == "2 albums")
    }

    @Test("KEY-001: typing finds the closest folder, the shallowest first, and opens the way to it")
    @MainActor func typing() {
        let browser = Browser()
        browser.setTree(tree)
        browser.section = .folders
        let start = Date()
        browser.type("b", at: start)
        #expect(browser.selectedFolders == ["/x/Music/Bach"])
        #expect(browser.expandedFolders.contains("/x/Music"))
        browser.type("m", at: start + 5)
        browser.type("a", at: start + 5.1)
        #expect(browser.selectedFolders == ["/x/Music/Bach/Mass 2"])
        browser.selectedFolders = []
        #expect(browser.acceptsTyping)
    }

    @Test("UI-011: the selected folders stay when the list reports that none is, until the overview is chosen")
    @MainActor func keepsSelection() {
        let browser = Browser()
        browser.choose(folderRows: [Browser.overviewRow, "/x/Music/Bach"])
        #expect(browser.selectedFolders == ["/x/Music/Bach"])
        browser.choose(folderRows: [])
        #expect(browser.selectedFolders == ["/x/Music/Bach"])
        browser.choose(folderRows: ["/x/Music/Bach", "/x/Music/Eno"])
        #expect(browser.selectedFolders == ["/x/Music/Bach", "/x/Music/Eno"])
        browser.choose(folderRows: [Browser.overviewRow])
        #expect(browser.selectedFolders.isEmpty)
    }

    @Test("UI-013: showing folders leaves other pages, and folders that are gone are dropped")
    @MainActor func showing() {
        let browser = Browser()
        browser.isNowPlaying = true
        browser.searchText = "x"
        browser.section = .folders
        browser.path = [.album(1)]
        browser.showFolders(["/x/Music/Eno", "/gone"])
        #expect(!browser.isNowPlaying && browser.searchText.isEmpty && browser.path.isEmpty)
        browser.setTree(tree)
        #expect(browser.selectedFolders == ["/x/Music/Eno"])
        let other = Browser()
        other.place = browser.place
        #expect(other.selectedFolders == ["/x/Music/Eno"])
        #expect(other.expandedFolders.contains("/x/Music"))
    }

    @Test("UI-033: a place saved before the file browser existed still opens")
    func oldPlace() throws {
        let old = #"{"section":"albums","path":[],"selectedGroup":[]}"#
        let place = try JSONDecoder().decode(Browser.Place.self, from: Data(old.utf8))
        #expect(place.section == .albums && place.folders == nil)
    }
}

@MainActor
struct InfoEditorTests {
    private func track(_ id: Int64) -> TrackDetails { TrackDetails(id: id, path: "/m/\(id).flac", tags: [:]) }

    @Test("META-032: half and double are offered before the other tempos are known, if they are allowed")
    func tempoBeforeAnalysis() throws {
        func choices(_ stored: TrackTempo) throws -> [Double]? {
            try #require(InfoEditor([track(1)], tempo: stored)).tempo?.choices
        }
        #expect(try choices(TrackTempo(measured: 55)) == [27.5, 55, 110])
        #expect(try choices(TrackTempo(measured: 30)) == [30, 60])
        #expect(try choices(TrackTempo(measured: 210)) == [105, 210])
        #expect(try choices(TrackTempo()) == [])
    }

    @Test("META-032: one of the likely tempos or another number can be chosen, and undone")
    func tempo() throws {
        let stored = TrackTempo(measured: 142.4, likely: [47.5, 71.2, 284.8])
        let editor = try #require(InfoEditor([track(1)], tempo: stored))
        #expect(editor.tempo?.choices == [47.5, 71.2, 142.4, 284.8])
        #expect(!editor.canSave && editor.tempo?.note == nil)
        for (text, tempo) in [("71.2", 71.2), ("71,2", 71.2), (" 165 ", 165), ("20", 20), ("400", 400)] {
            editor.tempo?.text = text
            #expect(editor.canSave && editor.tempo?.result == tempo && editor.tempo?.note == "Measured: 142.4")
        }
        for text in ["fast", "19", "401", "-90", "1e2", "nan", "0x50", "1.2.3", "1,000.5", "99999999999999999999"] {
            editor.tempo?.text = text
            #expect(!editor.canSave && editor.tempo?.result == nil, "\(text) was accepted")
        }
        editor.tempo?.text = ""
        #expect(!editor.canSave)

        let chosen = try #require(InfoEditor([track(1)], tempo: TrackTempo(measured: 142.4, chosen: 71)))
        #expect(chosen.tempo?.text == "71" && !chosen.canSave)
        // The tempo is not a tag.
        chosen.resetAll()
        #expect(chosen.tempo?.text == "71")
        chosen.tempo?.text = ""
        #expect(chosen.canSave && chosen.tempo?.result == nil)
        #expect(try #require(InfoEditor([track(1), track(2)], tempo: stored)).tempo == nil)
    }

    private let one = TrackDetails(
        id: 1, path: "/m/1.flac", tags: [.title: "One", .album: "A", .genre: "Jazz"],
        corrections: [.genre: nil])
    private let two = TrackDetails(
        id: 2, path: "/m/2.flac", tags: [.title: "Two", .album: "B", .genre: "Jazz"],
        corrections: [.album: "A"])

    @Test("META-002: only what the user changed is saved")
    func changes() throws {
        let editor = try #require(InfoEditor([one]))
        #expect(editor.title == "One")
        #expect(!editor.canSave)
        editor.setText("Uno", .title)
        #expect(editor.changes == [.title: .value("Uno")])
        #expect(editor.field(.title)?.note == "Tag: One")
        editor.setText("One", .title)
        #expect(!editor.canSave)
        editor.setText("x", .releaseYear)
        #expect(!editor.canSave)
        editor.setText("1997", .releaseYear)
        #expect(editor.canSave)
    }

    @Test("META-018: clearing means unknown, and Reset returns to the tag")
    func clearing() throws {
        let editor = try #require(InfoEditor([one]))
        #expect(editor.field(.genre)?.text == "")
        #expect(editor.field(.genre)?.note == "Tag: Jazz")
        editor.reset(.genre)
        #expect(editor.field(.genre)?.text == "Jazz")
        #expect(editor.field(.genre)?.canReset == false)
        editor.setText("", .album)
        #expect(editor.changes == [.genre: .original, .album: .unknown])
    }

    @Test("Several tracks show where they differ, and untouched fields stay as they are")
    func several() throws {
        let editor = try #require(InfoEditor([one, two]))
        #expect(editor.field(.title) == nil && editor.field(.trackNumber) == nil)
        #expect(editor.field(.album)?.current == .same("A"))
        #expect(editor.field(.album)?.note == "Tags: several values")
        #expect(editor.field(.genre)?.placeholder == "Several values")
        editor.setText("", .genre)
        #expect(editor.changes.isEmpty)
        editor.clear(.genre)
        #expect(editor.changes == [.genre: .unknown])
        editor.resetAll()
        #expect(editor.changes.count == CorrectableField.allCases.count)
        #expect(editor.changes[.title] == .original)
        editor.setText("Mine", .album)
        #expect(editor.changes[.album] == .value("Mine"))
    }

    @Test("META-017: a reissue shows both years")
    func years() {
        func text(_ date: String?, _ original: String?) -> String? {
            PlaybackText.years(
                LibraryAlbum(
                    id: 1, title: "A", artist: nil, isCompilation: false, isInferred: false,
                    isSingle: false, hasNumberClash: false, trackCount: 1, genres: [], date: date,
                    isFavorite: false, lastPlayed: nil, originalDate: original))
        }
        #expect(text("1997-05-01", "1959-08-17") == "1959, reissued 1997")
        #expect(text("1959", "1959-08-17") == "1959")
        #expect(text("1997", nil) == "1997")
        #expect(text(nil, "1959") == "1959")
        #expect(text(nil, nil) == nil)
    }
}
