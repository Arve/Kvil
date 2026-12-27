import KvilLibrary
import SwiftUI

/// Five stars to rate an album with. The star of the current rating removes it (UI-044).
struct RatingStars: View {
    let album: LibraryAlbum
    let model: LibraryModel

    static func title(_ stars: Int) -> String { LibraryText.count(stars, "star", "stars") }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { stars in
                let isFilled = stars <= album.rating ?? 0
                Button { model.toggleRating(album, stars) } label: {
                    Image(systemName: isFilled ? "star.fill" : "star")
                        .foregroundStyle(isFilled ? .primary : .tertiary)
                        .padding(.trailing, 5).padding(.vertical, 4)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(stars == album.rating ? String(localized: "Remove Rating") : Self.title(stars))
                .accessibilityLabel(Self.title(stars))
                .accessibilityAddTraits(stars == album.rating ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Rating")
    }
}
