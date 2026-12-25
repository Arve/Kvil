import Foundation
import Testing

@testable import MusicaLibrary
@testable import MusicaPlayback
@testable import MusicaUI

@MainActor
struct ArtistBrowsingTests {
    @Test("UI-019, META-019, META-020: an artist with two spellings is one entry, and can be a favorite")
    func favorite() async throws {
        let rig = try Rig()
        try rig.level("One/1.aiff", 0.1, tags("One", 1, albumArtist: "AC/DC"))
        try rig.level("Two/1.aiff", 0.1, tags("Two", 1, albumArtist: "AC / DC"))
        try rig.level("Six/1.aiff", 0.1, tags("Six", 1, albumArtist: "Eva"))
        await rig.scan(3)
        let model = rig.model
        #expect(await eventually { model.artistGroups.count == 2 })
        let group = try #require(model.artistGroups.first)
        #expect(group.albums.count == 2)
        let artist = try #require(group.artist)

        model.setFavorite(artist, true)
        #expect(await eventually { model.artistGroups.favorites.map(\.id) == [group.id] })
        #expect(model.albums.favorites.isEmpty)
        #expect(Route.artist(of: group.albums[0]) == .artistID(artist.id))
        #expect(Route.artist(of: group.albums[1]) == .artistID(artist.id))
        model.setFavorite(artist, false)
        #expect(await eventually { model.artistGroups.favorites.isEmpty })
    }

    private func album(_ id: Int64, _ artist: String?, _ artistID: Int64?) -> LibraryAlbum {
        LibraryAlbum(
            id: id, title: "A", artist: artist, isCompilation: false, isInferred: false,
            isSingle: false, hasNumberClash: false, trackCount: 1, genres: [], isFavorite: false,
            artistID: artistID)
    }

    @Test("META-019, META-021: artists with the same name have separate entries and pages")
    func namesakes() {
        let albums = [album(1, "Nirvana", 1), album(2, "Nirvana", 2), album(3, nil, nil), album(4, "Eno", 3)]
        let artists = [1, 2].map { LibraryArtist(id: $0, name: "Nirvana", isFavorite: false) }
            + [LibraryArtist(id: 3, name: "Eno", isFavorite: false)]
        let groups = AlbumGroup.artists(albums, artists)
        #expect(groups.map(\.name) == ["Eno", "Nirvana", "Nirvana", "Unknown artist"])
        #expect(Set(groups.map(\.id)).count == 4)
        #expect(groups[1].albums.map(\.id) == [1] && groups[2].albums.map(\.id) == [2])

        let browser = Browser()
        browser.open(.artistID(2))
        browser.closeMissing(albums)
        #expect(browser.path == [.artistID(2)])
        browser.closeMissing(albums.filter { $0.id != 2 })
        #expect(browser.path.isEmpty)
    }
}
