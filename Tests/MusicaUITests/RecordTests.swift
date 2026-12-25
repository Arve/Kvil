import Foundation
import MusicaPlayback
import MusicaVinyl
import Testing

@testable import MusicaUI

@MainActor
struct RecordTests {
    private func album(_ minutes: [Double]) -> PlayableAlbum {
        PlayableAlbum(
            id: 1, title: "Album",
            tracks: minutes.enumerated().map {
                PlayableTrack(id: Int64($0.offset), url: URL(filePath: "/x"), title: "", duration: $0.element * 60)
            })
    }

    @Test("VIN-010: the record shows the side of the playing track")
    func side() {
        let long = album([10, 10, 10, 10])
        #expect(RecordView.side(long, playing: 1).tracks.map(\.id) == [0, 1])
        #expect(RecordView.side(long, playing: 2).tracks.map(\.id) == [2, 3])
        #expect(RecordView.side(album([5]), playing: 0).speed == 45)
        #expect(RecordView.side(long, playing: 99).tracks.isEmpty)
    }

    @Test("VIN-010: a side ends with its last track, and the last side does not count")
    func sideEnds() {
        #expect(RecordView.sideEnds(album([10, 10, 10, 10])) == [1])
        #expect(RecordView.sideEnds(album([20, 20, 20, 20])) == [0, 1, 2])
        #expect(RecordView.sideEnds(album([5])).isEmpty)
    }

    @Test("VIN-010: the picture for turning the record can be read, in any colour")
    func turnPicture() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let image = try #require(TurnSymbol.load(root.appending(path: "Resources/turn-record.svg")))
        #expect(image.isTemplate && image.size.width == image.size.height)
        #expect(TurnSymbol.load(nil) == nil)
    }

    @Test("WIIM-013: fixed choices for the maximum volume, and an older limit is kept")
    func maximumVolume() {
        #expect(MaximumVolumePicker.choices(with: 100) == [100, 80, 60, 50, 40, 30, 20, 10])
        #expect(MaximumVolumePicker.choices(with: 85) == [100, 85, 80, 60, 50, 40, 30, 20, 10])
        #expect(MaximumVolumePicker.percent(0.29) == 29)
    }

    @Test("VIN-012: the light is where the user points")
    func light() {
        let size = CGSize(width: 200, height: 200)
        #expect(RecordView.light(at: CGPoint(x: 50, y: 50), in: size) == VinylLight(x: -0.5, y: 0.5))
        #expect(RecordView.light(at: CGPoint(x: 100, y: 500), in: size) == VinylLight(x: 0, y: -1))
        #expect(RecordView.light(at: .zero, in: .zero) == .standard)
    }

    @Test("VIN-014: an album without a cover has two colours of its own")
    func plain() {
        let inks = RecordView.plainInks("Album")
        #expect(inks.upper != inks.lower)
        #expect(RecordView.plainInks("Album").upper == inks.upper)
    }
}
