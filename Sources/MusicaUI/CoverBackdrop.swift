import CoreImage
import CoreImage.CIFilterBuiltins
import MusicaPlayback
import SwiftUI

/// The playing album's cover, blurred beyond recognition and darkened, so white text reads on any
/// cover (UI-026). Albums without one use the colour of their plain cover.
struct CoverBackdrop: View {
    let album: PlayableAlbum
    let model: LibraryModel

    var body: some View {
        ZStack {
            Color.black
            Layer(album: album, model: model).id(album.id).transition(.opacity)
            Color.black.opacity(0.5)
        }
        .animation(.easeInOut(duration: 0.8), value: album.id)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private struct Layer: View {
        let album: PlayableAlbum
        let model: LibraryModel
        @ViewState private var image: CGImage?

        var body: some View {
            ZStack {
                CoverView.plainColor(album.title + (album.artist ?? ""))
                if let image {
                    Color.clear.overlay {
                        Image(decorative: image, scale: 1).resizable().interpolation(.high)
                            .scaledToFill()
                    }
                    .clipped()
                }
            }
            .task(id: model.coverRevision[album.id] ?? 0) {
                let cover = await model.cover(album.id, .grid)
                let blurred = cover.flatMap(Self.blurred)
                withAnimation(.easeInOut(duration: 0.4)) { image = blurred }
            }
        }

        private static func blurred(_ cover: NSImage) -> CGImage? {
            cover.cgImage(forProposedRect: nil, context: nil, hints: nil)
                .flatMap(CoverBackdrop.blurred)
        }
    }

    private static let context = CIContext()

    /// Small, because nothing in it is sharp. Blurring once costs less than blurring every frame.
    static func blurred(_ cover: CGImage) -> CGImage? {
        let size = 160.0
        let source = CIImage(cgImage: cover)
        let scaled = source.transformed(
            by: .init(scaleX: size / source.extent.width, y: size / source.extent.height))
        let filter = CIFilter.colorControls()
        filter.inputImage = scaled.clampedToExtent().applyingGaussianBlur(sigma: 22)
        filter.saturation = 1.4
        filter.brightness = 0
        filter.contrast = 1
        return filter.outputImage.flatMap {
            context.createCGImage($0, from: CGRect(x: 0, y: 0, width: size, height: size))
        }
    }
}
