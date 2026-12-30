import Foundation
import KvilLibrary
import Testing

@testable import KvilNetwork
@testable import KvilUI

/// The real library, as other devices browse it.
@MainActor
struct LibraryShelfTests {
    private func make() async throws -> (Rig, LibraryShelf) {
        let rig = try Rig()
        for number in 1...3 {
            try rig.level(
                "Alpha/\(number).aiff", 0.1,
                tags("Alpha", 4 - number, title: "One \(4 - number)").merging(["TCON": "Jazz"]) { $1 })
        }
        // The same track twice.
        try rig.level("Alpha/copy.aiff", 0.1, tags("Alpha", 1, title: "One 1"))
        for number in 1...2 { try rig.level("Beta/\(number).aiff", 0.2, tags("Beta", number, title: "Two \(number)")) }
        try rig.level("Loose/1.aiff", 0.3, ["TIT2": "Loose", "TPE1": "Eva"])
        await rig.scan(7)
        return (rig, LibraryShelf(rig.model))
    }
    private func titles(_ shelf: LibraryShelf, _ id: String) async throws -> [String] {
        try #require(await shelf.page(of: id, from: 0, count: 200)).entries.map(\.title)
    }
    private func child(_ shelf: LibraryShelf, _ id: String, _ title: String) async throws -> ServedEntry {
        try #require(await shelf.page(of: id, from: 0, count: 200)?.entries.first { $0.title == title })
    }

    @Test("WIIM-001: other devices get the same lists as in Kvil, and every entry can be found again")
    func lists() async throws {
        let (rig, shelf) = try await make()
        let model = rig.model
        #expect(try await titles(shelf, "0") == ["Artists", "Albums", "Genres", "Favorites", "Recently Added"])
        #expect(try await titles(shelf, "artists") == model.artistGroups.map(\.name))
        #expect(try await titles(shelf, "albums") == model.albums.map(PlaybackText.title))
        #expect(try await titles(shelf, "genres") == AlbumGroup.genres(model.albums).map(\.name))
        #expect(try await titles(shelf, "recent") == model.albums.recentlyAdded.map(PlaybackText.title))
        #expect(try await titles(shelf, "favorites").isEmpty)

        // Everything below the top says where it is, holds as many as it claims, and is found by its number.
        var places = ["0"]
        var tracks = 0
        while let place = places.popLast() {
            let page = try #require(await shelf.page(of: place, from: 0, count: 200))
            #expect(page.total == page.entries.count && Set(page.entries.map(\.id)).count == page.total)
            for entry in page.entries {
                #expect(entry.parent == place)
                #expect(await shelf.entry(entry.id) == entry)
                if case .track = entry.kind {
                    tracks += 1
                    #expect(await shelf.page(of: entry.id, from: 0, count: 5) == nil)
                } else {
                    if let count = entry.count {
                        #expect(await shelf.page(of: entry.id, from: 0, count: 0)?.total == count)
                    }
                    places.append(entry.id)
                }
            }
        }
        // Six tracks, without the copy, by artist, album, genre and when they were added.
        #expect(tracks == 6 * 4)
    }

    @Test("WIIM-001, PLAY-005: an album has its tracks in playing order, and copies once")
    func album() async throws {
        let (rig, shelf) = try await make()
        let jazz = try await child(shelf, "genres", "Jazz")
        let alpha = try await child(shelf, jazz.id, "Alpha")
        #expect(alpha.kind == .album && alpha.artist == "Jan")
        #expect(try await titles(shelf, alpha.id) == ["One 1", "One 2", "One 3"])
        #expect(await shelf.page(of: alpha.id, from: 1, count: 1)?.entries.map(\.title) == ["One 2"])
        #expect(await shelf.page(of: alpha.id, from: 9, count: 1)?.entries.isEmpty == true)
        let track = try await child(shelf, alpha.id, "One 2")
        guard case .track(let id, let album, let file) = track.kind else { throw CancellationError() }
        #expect(file == rig.folder.appending(path: "music/Alpha/2.aiff"))
        #expect(await shelf.file(track: id, album: album) == file)
        #expect(await shelf.file(track: id, album: album + 1) == nil)
        for wrong in ["", "/", "albums/", "albums/x", "nothing", "0/albums", "albums/\(album)/\(id)/1", "genres/Jazz",
            "albums//", "artists/a99999999999999999999", String(repeating: "albums/", count: 5_000)]
        {
            #expect(await shelf.entry(wrong) == nil, "\(wrong.prefix(40))")
            #expect(await shelf.page(of: wrong, from: 0, count: 5) == nil)
        }
        #expect(await shelf.page(of: "albums", from: .max, count: .max)?.entries.isEmpty == true)
        #expect(await shelf.page(of: "albums", from: -5, count: -5)?.entries.isEmpty == true)
    }

    @Test("SRV-004, LIB-010, LIB-011: what the filters hide is neither listed nor sent, and nothing counts as played")
    func filters() async throws {
        let (rig, shelf) = try await make()
        let single = try await child(shelf, "albums", "Unknown album")
        guard case .track(let id, let album, _) = try await child(shelf, single.id, "Loose").kind else {
            throw CancellationError()
        }
        #expect(await shelf.file(track: id, album: album) != nil)
        let version = await shelf.version()
        #expect(await shelf.version() == version)

        rig.model.filter.hidesSingles = true
        #expect(await eventually { rig.model.albums.count == 2 })
        #expect(try await titles(shelf, "albums") == ["Alpha", "Beta"])
        #expect(await shelf.entry(single.id) == nil)
        #expect(await shelf.file(track: id, album: album) == nil)
        #expect(await shelf.cover(album: album) == nil)
        #expect(await shelf.version() != version)
        rig.model.filter.hidesSingles = false
        #expect(await eventually { rig.model.albums.count == 3 })
        #expect(await shelf.file(track: id, album: album) != nil)
        #expect(rig.model.albums.allSatisfy { $0.lastPlayed == nil })
    }

    @Test("SRV-004, LIB-010: a lossy track of an album that is shown is hidden here too")
    func lossyTrack() async throws {
        let rig = try Rig()
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/Audio/tone.mp3")
        try FileManager.default.copyItem(at: fixture, to: rig.file("Mixed/3.mp3"))
        try rig.level(
            "Mixed/1.aiff", 0.1,
            tags("Album", 1, artist: "Artist", albumArtist: "Various Artists", title: "First")
                .merging(["TPOS": "2/2", "TCMP": "1"]) { $1 })
        await rig.scan(2)
        let shelf = LibraryShelf(rig.model)
        let album = try #require(rig.model.albums.first)
        #expect(rig.model.albums.count == 1)
        #expect(try await titles(shelf, "albums/\(album.id)") == ["First", "Tone"])
        guard case .track(let lossy, _, _) = try await child(shelf, "albums/\(album.id)", "Tone").kind else {
            throw CancellationError()
        }
        #expect(await shelf.file(track: lossy, album: album.id) != nil)
        rig.model.filter.hidesLossy = true
        #expect(await eventually { rig.model.albums.first?.trackCount == 1 })
        #expect(try await titles(shelf, "albums/\(album.id)") == ["First"])
        #expect(await shelf.file(track: lossy, album: album.id) == nil)
    }

    @Test("WIIM-001: favorites are artists first, and a change gives the lists a new number")
    func favorites() async throws {
        let (rig, shelf) = try await make()
        let version = await shelf.version()
        let beta = try #require(rig.albums("Beta").first)
        rig.model.setFavorite(beta, true)
        #expect(await eventually { rig.model.albums.favorites.count == 1 })
        #expect(try await titles(shelf, "favorites") == ["Beta"])
        #expect(await shelf.version() != version)
        let jan = try #require(rig.model.artistGroups.first { $0.name == "Jan" }?.artist)
        rig.model.setFavorite(jan, true)
        #expect(await eventually { rig.model.artistGroups.favorites.count == 1 })
        #expect(try await titles(shelf, "favorites") == ["Jan", "Beta"])
        #expect(try await titles(shelf, "favorites/a\(jan.id)") == ["Alpha", "Beta"])
    }

    @Test("WIIM-001: a device that is early waits for the library, but not for ever")
    func early() async throws {
        let (rig, _) = try await make()
        let model = LibraryModel(databaseURL: rig.folder.appending(path: "db/Library.sqlite"))
        #expect(await LibraryShelf(model, patience: .milliseconds(80)).page(of: "albums", from: 0, count: 9) == nil)
        async let waiting = LibraryShelf(model).page(of: "albums", from: 0, count: 9)
        await model.start()
        #expect(await waiting?.total == 3)
    }

    @Test("WIIM-001: from the top to the sound, as a player does it")
    func whole() async throws {
        let (rig, shelf) = try await make()
        func browse(_ id: String) async throws -> [XMLElement] {
            let request = HTTPRequest(
                method: "POST", path: "/directory",
                fields: ["soapaction": "\"\(ServerSearch.serviceTypes[0])#Browse\""],
                body: Data("<a><ObjectID>\(id)</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag></a>".utf8),
                host: "10.0.0.2", local: ("10.0.0.1", 80))
            guard case .data(let data) = await ServerDescription.answer(request, server: "x", library: shelf).body
            else { return [] }
            let result = try XMLDocument(data: data).nodes(forXPath: "//*[local-name()='Result']").first?.stringValue
            let list = try #require(result)
            return try XMLDocument(xmlString: list).rootElement()?.children?.compactMap { $0 as? XMLElement } ?? []
        }
        func id(_ list: [XMLElement], _ title: String) throws -> String {
            try #require(list.first { $0.elements(forName: "dc:title").first?.stringValue == title }?
                .attribute(forName: "id")?.stringValue)
        }
        let artist = try id(await browse(id(await browse("0"), "Artists")), "Jan")
        let tracks = try await browse(id(await browse(artist), "Beta"))
        #expect(tracks.count == 2)
        let url = try #require(tracks[1].elements(forName: "res").first?.stringValue.flatMap { URL(string: $0) })
        #expect(url.host() == "10.0.0.1")
        let answer = await ServerDescription.answer(
            HTTPRequest(method: "GET", path: url.path(), fields: [:], body: Data()), server: "x", library: shelf)
        guard case .file(let file) = answer.body else { throw CancellationError() }
        #expect(file == rig.folder.appending(path: "music/Beta/2.aiff"))
        #expect(answer.fields["Content-Type"] == "audio/aiff")
    }
}
