import Testing

@testable import MusicaLibrary

struct PlaybackOrderTests {
    private func track(
        _ id: Int64, _ path: String, disc: Int? = nil, number: Int? = nil, title: String? = nil,
        lossless: Bool = true, bitRate: Int? = nil
    ) -> LibraryTrack {
        LibraryTrack(
            id: id, path: path, title: title, trackNumber: number, disc: disc,
            isLossless: lossless, bitRate: bitRate, taggingFidelity: .low, fidelityReason: "",
            isMeasured: false)
    }

    @Test("PLAY-005: tracks play by disc, number and then natural file order")
    func order() {
        let tracks = [
            track(1, "/m/10.wav"), track(2, "/m/2.wav"),
            track(3, "/m/x.flac", disc: 2, number: 1, title: "D"),
            track(4, "/m/y.flac", disc: 1, number: 2, title: "B"),
            track(5, "/m/z.flac", number: 1, title: "A"),
        ]
        #expect(LibraryTrack.playbackOrder(tracks).map(\.id) == [5, 4, 2, 1, 3])
    }

    @Test("PLAY-005, LIB-013: copies play once, best first, unless the user picks another")
    func copies() {
        let tracks = [
            track(1, "/m/1.mp3", number: 1, title: "Intro", lossless: false, bitRate: 320_000),
            track(2, "/m/1.flac", number: 1, title: "intro"),
            track(3, "/m/other.flac", number: 1, title: "Another song"),
        ]
        #expect(Set(LibraryTrack.playbackOrder(tracks).map(\.id)) == [2, 3])
        #expect(Set(LibraryTrack.playbackOrder(tracks, picked: 1).map(\.id)) == [1, 3])
    }
}
