import MusicaLibrary
import MusicaPlayback
import SwiftUI

/// An album's cover, or a plain one with its title and artist (UI-021).
struct CoverView: View {
    let album: Int64
    let title: String
    let artist: String
    let size: CoverStore.Size
    let model: LibraryModel
    /// For an artist: round, with initials if there is no cover.
    var isPortrait = false
    @ViewState private var image: NSImage?

    var body: some View {
        ZStack {
            if let image = image ?? model.cachedCover(album, size) {
                // Scans are often a little off square. Those are trimmed; others are shown whole.
                let ratio = image.size.width / max(1, image.size.height)
                Color.clear.overlay {
                    Image(nsImage: image).resizable()
                        .aspectRatio(contentMode: (0.88...1.14).contains(ratio) ? .fill : .fit)
                }
            } else {
                plain
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(shape)
        .overlay { shape.stroke(.primary.opacity(0.1)) }
        .accessibilityHidden(true)
        .task(id: LoadID(album: album, revision: model.coverRevision[album] ?? 0)) {
            image = await model.cover(album, size)
        }
    }

    private var shape: AnyShape {
        isPortrait ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 8))
    }

    private struct LoadID: Hashable {
        var album: Int64
        var revision: Int
    }

    @ViewBuilder private var plain: some View {
        if isPortrait { initials } else { plainCover }
    }

    private var initials: some View {
        GeometryReader { area in
            Text(String(title.split(separator: " ").prefix(2).compactMap(\.first)))
                .font(.system(size: area.size.width * 0.32, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Self.plainColor(title))
    }

    private var plainCover: some View {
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
        .background(Self.plainColor(title + artist))
    }

    static func plainColor(_ text: String) -> Color {
        Color(hue: hue(text), saturation: 0.35, brightness: 0.42)
    }

    /// The same colour for the same album every time.
    static func hue(_ text: String) -> Double {
        Double(text.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % 360) / 360
    }
}

extension CoverView {
    /// An artist, with the cover of one of the albums.
    init(portrait artist: String, album: Int64, model: LibraryModel) {
        self.init(
            album: album, title: artist, artist: "", size: .grid, model: model, isPortrait: true)
    }

    init(_ album: LibraryAlbum, _ size: CoverStore.Size, model: LibraryModel) {
        self.init(
            album: album.id, title: PlaybackText.title(album), artist: PlaybackText.artist(album),
            size: size, model: model)
    }

    init(_ album: PlayableAlbum, _ size: CoverStore.Size, model: LibraryModel) {
        self.init(
            album: album.id, title: album.title, artist: album.artist ?? "", size: size,
            model: model)
    }
}
