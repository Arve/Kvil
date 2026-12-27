import KvilLibrary
import SwiftUI

/// Albums that sound like the one on the page (REC-001). Gives no reasons (REC-008).
struct SimilarAlbumsRow: View {
    let album: LibraryAlbum
    let session: AppSession
    @Binding var similar: SimilarAlbums

    static func isEmpty(_ similar: SimilarAlbums, _ album: LibraryAlbum, _ model: LibraryModel) -> Bool {
        similar.row(for: album, among: model.albums, limit: 1).isEmpty
            && rejected(similar, model).isEmpty
    }

    private static func rejected(_ similar: SimilarAlbums, _ model: LibraryModel) -> [LibraryAlbum] {
        similar.rejected.isEmpty ? [] : model.albums.filter { similar.rejected.contains($0.id) }
    }

    var body: some View {
        let row = similar.row(for: album, among: session.model.albums)
        let rejected = Self.rejected(similar, session.model)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Similar Albums").font(.title2.bold())
                Spacer()
                if !rejected.isEmpty { undo(rejected) }
            }
            .padding(.horizontal, 20)
            if !row.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(row) { other in
                            AlbumTile(album: other, session: session) { set(other, isNotSimilar: true) }
                                .frame(width: 170)
                        }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollIndicators(.never)
            }
        }
    }

    /// Brings back albums that the user has removed from the row.
    private func undo(_ rejected: [LibraryAlbum]) -> some View {
        Menu("Not Similar (\(rejected.count.formatted()))") {
            Section("Show again as similar") {
                ForEach(rejected) { other in
                    Button(PlaybackText.artistAndTitle(other)) { set(other, isNotSimilar: false) }
                }
            }
        }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        .font(.callout).foregroundStyle(.secondary)
    }

    /// The rest of the row stays as it is.
    private func set(_ other: LibraryAlbum, isNotSimilar: Bool) {
        Task {
            similar.rejected = await session.model.setNotSimilar(album, other, isNotSimilar).rejected
        }
    }
}
