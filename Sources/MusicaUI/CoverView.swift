import MusicaLibrary
import SwiftUI

/// An album's cover, or a plain one with its title and artist (UI-021).
struct CoverView: View {
    let album: Int64
    let title: String
    let artist: String
    let size: CoverStore.Size
    let model: LibraryModel
    @ViewState private var image: NSImage?

    var body: some View {
        ZStack {
            if let image = image ?? model.cachedCover(album, size) {
                Color.clear.overlay { Image(nsImage: image).resizable().scaledToFit() }
            } else {
                plain
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: LoadID(album: album, revision: model.coverRevision[album] ?? 0)) {
            image = await model.cover(album, size)
        }
    }

    private struct LoadID: Hashable {
        var album: Int64
        var revision: Int
    }

    private var plain: some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: area.size.width * 0.03) {
                Text(title).font(.system(size: area.size.width * 0.11, weight: .semibold))
                    .lineLimit(4)
                Text(artist).font(.system(size: area.size.width * 0.075)).opacity(0.8).lineLimit(2)
                Spacer(minLength: 0)
            }
            .minimumScaleFactor(0.6)
            .foregroundStyle(.white)
            .padding(area.size.width * 0.09)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(hue: Self.hue(title + artist), saturation: 0.35, brightness: 0.42))
    }

    /// The same colour for the same album every time.
    static func hue(_ text: String) -> Double {
        Double(text.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % 360) / 360
    }
}

extension CoverView {
    init(_ album: LibraryAlbum, _ size: CoverStore.Size, model: LibraryModel) {
        self.init(
            album: album.id, title: PlaybackText.title(album), artist: PlaybackText.artist(album),
            size: size, model: model)
    }
}
