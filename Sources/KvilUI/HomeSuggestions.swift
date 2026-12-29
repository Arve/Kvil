import KvilLibrary
import SwiftUI

/// The albums that Home suggests. They stay the same while the user looks at them (REC-006), and are
/// chosen anew when Home has been out of sight for an hour.
@MainActor
@Observable
final class HomeSuggestions {
    /// What a row was chosen from.
    struct Library: Equatable, Sendable {
        var count: Int
        var filter: LibraryFilter
    }

    private static let size = 20
    /// False until the first row is chosen.
    private(set) var isReady = false
    private var row: [Int64] = []
    /// Taken out of this row by the user.
    private var removed: Set<Int64> = []
    /// The album last opened from the row. What is played on its page was suggested too.
    @ObservationIgnored private(set) var opened: Int64?

    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var library: Library?
    /// Those on the screen now, and those of this row that are recorded.
    @ObservationIgnored private var visible: Set<Int64> = []
    @ObservationIgnored private var recorded: Set<Int64> = []
    @ObservationIgnored private var recording: Task<Void, Never>?

    private let model: LibraryModel
    private let now: () -> Date
    /// How long an album must be on the screen to count as seen.
    private let glance: Duration

    init(model: LibraryModel, glance: Duration = .seconds(2), now: @escaping () -> Date = { .now }) {
        (self.model, self.glance, self.now) = (model, glance, now)
    }

    /// Albums that are hidden or gone leave the row, and the others stay where they are.
    var albums: [LibraryAlbum] {
        guard !row.isEmpty else { return [] }
        let wanted = Set(row).subtracting(removed)
        let found = Dictionary(
            uniqueKeysWithValues: model.albums.lazy.filter { wanted.contains($0.id) }.map { ($0.id, $0) })
        return row.compactMap { found[$0] }.filter {
            !($0.artistID.map(model.unwantedArtists.contains) ?? false)
        }
    }

    // MARK: - Choosing

    /// Call when Home opens or closes, and when the library changes.
    func follow(isOpen: Bool, _ library: Library) async {
        if isOpen, !self.isOpen {
            opened = nil
            let isOld = leftAt.map { now().timeIntervalSince($0) >= 3_600 } ?? true
            self.isOpen = true
            if !isReady || isOld {
                await renew(library)
            }
            recordSoon()
        } else if !isOpen, self.isOpen {
            self.isOpen = false
            leftAt = now()
            recording?.cancel()
        }
        if isOpen, library != self.library { await fill(library) }
    }

    private func renew(_ library: Library) async {
        let new = await model.suggestions(now: now(), seed: .random(in: .min ... .max))
        (row, removed, recorded) = (new, [], [])
        self.library = library
        isReady = true
    }

    /// The library was small, or was still being read, when the row was chosen. More go to its end.
    private func fill(_ library: Library) async {
        self.library = library
        var artists = Set(albums.compactMap(\.artistID))
        var room = Self.size - albums.count
        guard room > 0 else { return }
        let new = await model.suggestions(now: now(), seed: .random(in: .min ... .max))
        let known = Dictionary(uniqueKeysWithValues: model.albums.map { ($0.id, $0) })
        for id in new where room > 0 && !row.contains(id) {
            guard let album = known[id], album.artistID.map({ artists.insert($0).inserted }) ?? true else { continue }
            row.append(id)
            room -= 1
        }
    }

    // MARK: - What the user does

    func open(_ album: LibraryAlbum) { opened = album.id }

    /// REC-011. The rest of the row stays as it is.
    func setLessOften(_ album: LibraryAlbum, _ isLess: Bool) {
        if isLess { removed.insert(album.id) } else { removed.remove(album.id) }
        model.setSuggestedLess(album, isLess)
    }

    /// Albums that were never scrolled to have not been seen (REC-012).
    func setVisible(_ album: Int64, _ isVisible: Bool) {
        if isVisible { visible.insert(album) } else { visible.remove(album) }
        if isVisible, !recorded.contains(album) { recordSoon() }
    }

    private func recordSoon() {
        recording?.cancel()
        recording = Task { [glance] in
            try? await Task.sleep(for: glance)
            guard !Task.isCancelled, isOpen else { return }
            let new = visible.subtracting(recorded)
            guard !new.isEmpty else { return }
            recorded.formUnion(new)
            model.suggestionsSeen(new, at: now())
        }
    }
}

/// Gives no reasons (REC-008).
struct SuggestionsRow: View {
    let session: AppSession

    var body: some View {
        let suggestions = session.suggestions
        let albums = suggestions.albums
        let less = session.model.albums.filter { session.model.suggestedLess.contains($0.id) }
        if !suggestions.isReady || !albums.isEmpty || !less.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Suggestions").font(.title2.bold())
                    Spacer()
                    if !less.isEmpty { undo(less) }
                }
                .padding(.horizontal, 28)
                if !suggestions.isReady {
                    // Keeps the rows below from moving.
                    Color.clear.frame(height: ShelfScroll.tile + 40)
                } else if !albums.isEmpty {
                    AlbumShelf(margin: 28) {
                        ForEach(albums) { album in
                            AlbumTile(
                                album: album, session: session,
                                suggestLessOften: { suggestions.setLessOften(album, true) },
                                willOpen: { suggestions.open(album) }
                            )
                            .frame(width: ShelfScroll.tile)
                            .onScrollVisibilityChange(threshold: 0.5) { suggestions.setVisible(album.id, $0) }
                        }
                    }
                }
            }
        }
    }

    private func undo(_ albums: [LibraryAlbum]) -> some View {
        Menu("Suggested Less Often (\(albums.count.formatted()))") {
            Section("Suggest as often as before") {
                ForEach(albums) { album in
                    Button(PlaybackText.artistAndTitle(album)) { session.suggestions.setLessOften(album, false) }
                }
            }
        }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        .font(.callout).foregroundStyle(.secondary)
    }
}
