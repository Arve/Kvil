import KvilLibrary
import SwiftUI

/// What is tagged with a language (META-026, META-027).
enum LanguageTarget: Identifiable, Equatable {
    case album(LibraryAlbum)
    case tracks([LibraryTrack])
    /// Every album of the artist. The artist has no language.
    case artist(LibraryArtist)
    /// Every folder that directly holds the tracks.
    case folders(Set<String>)

    var id: String {
        switch self {
        case .album(let album): "album \(album.id)"
        case .tracks(let tracks): "tracks \(tracks.map(\.id))"
        case .artist(let artist): "artist \(artist.id)"
        case .folders(let folders): folders.sorted().joined(separator: "\n")
        }
    }

    var title: String {
        switch self {
        case .album(let album): PlaybackText.title(album)
        case .tracks(let tracks):
            tracks.count == 1 ? PlaybackText.title(tracks[0]) : LibraryText.count(tracks.count, "track", "tracks")
        case .artist(let artist): artist.name
        case .folders(let folders): LibraryText.count(folders.count, "folder", "folders")
        }
    }
}

enum LanguageText {
    /// In the language of the interface.
    private static let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")

    static func name(_ code: String) -> String {
        if code == AlbumLanguages.instrumental { return String(localized: "Instrumental") }
        let name = locale.localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    static func sorted(_ codes: some Sequence<String>) -> [String] {
        codes.map { ($0, name($0)) }.sorted { $0.1.compare($1.1, locale: locale) == .orderedAscending }.map(\.0)
    }

    /// Every language that macOS has a name for.
    static let all = sorted(
        Set(Locale.LanguageCode.isoLanguageCodes.map(\.identifier)).subtracting(["mul", "und", "zxx", "mis"])
            .filter { code in
                guard let name = locale.localizedString(forLanguageCode: code) else { return false }
                return name != code
            })

    static func search(_ text: String) -> [String] {
        let text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? all : all.filter { name($0).localizedStandardContains(text) }
    }
}

/// Languages already in use, with a tick if everything that a choice changes has them. Folders show
/// no ticks, because their albums are not known until they are looked up, so a choice there only adds.
struct LanguageMenu: View {
    let target: LanguageTarget
    let session: AppSession

    /// The languages of each album or track that a choice here changes. Nil when not known.
    static func current(_ target: LanguageTarget, _ albums: [LibraryAlbum]) -> [AlbumLanguages]? {
        switch target {
        case .album(let album): [album.languages]
        case .tracks(let tracks): tracks.map(\.languages)
        case .artist(let artist): albums.filter { $0.artistID == artist.id && !$0.languages.isOwn }.map(\.languages)
        case .folders: nil
        }
    }

    private var title: LocalizedStringResource {
        switch target {
        case .album, .tracks: "Language"
        case .artist, .folders: "Tag All Albums with Language"
        }
    }

    var body: some View {
        Menu {
            let current = Self.current(target, session.model.albums)
            let isUntagged = current?.allSatisfy(\.codes.isEmpty) == true
            if case .tracks = target {
                Toggle("Same as Album", isOn: Binding { isUntagged } set: { _ in set(.clear) })
                Divider()
            }
            ForEach(session.model.usedLanguages, id: \.self) { item($0, current) }
            item(AlbumLanguages.instrumental, current)
            Button("Other Language…") { session.languageTarget = target }.disabled(current?.isEmpty == true)
            if case .tracks = target {} else {
                Divider()
                Button("Clear") { set(.clear) }.disabled(isUntagged)
            }
        } label: { Text(title) }
    }

    @ViewBuilder private func item(_ code: String, _ current: [AlbumLanguages]?) -> some View {
        if let current {
            Toggle(
                LanguageText.name(code),
                isOn: Binding {
                    !current.isEmpty && current.allSatisfy { $0.contains(code) }
                } set: {
                    set($0 ? .add(code) : .remove(code))
                }
            )
            .disabled(current.isEmpty)
        } else {
            Button(LanguageText.name(code)) { set(.add(code)) }
        }
    }

    private func set(_ change: LanguageChange) { session.model.setLanguage(change, of: target) }
}

/// Every language, with a field to search in.
struct LanguagePicker: View {
    let target: LanguageTarget
    let session: AppSession
    @ViewState private var text = ""
    @ViewState private var choice: String?

    var body: some View {
        let found = LanguageText.search(text)
        // Return takes the only match, or the first one, without using the mouse.
        let chosen = choice.flatMap { found.contains($0) ? $0 : nil } ?? (text.isEmpty ? nil : found.first)
        VStack(alignment: .leading, spacing: 12) {
            Text("Language").font(.title2.bold())
            Text(target.title).foregroundStyle(.secondary).lineLimit(2)
            TextField("Search", text: $text).textFieldStyle(.roundedBorder)
            List(found, id: \.self, selection: Binding { chosen } set: { choice = $0 }) { Text(LanguageText.name($0)) }
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { picked in
                    if let code = picked.first { add(code) }
                }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { session.languageTarget = nil }.keyboardShortcut(.cancelAction)
                Button("Add") { if let chosen { add(chosen) } }
                    .keyboardShortcut(.defaultAction).disabled(chosen == nil)
            }
        }
        .padding(20)
        .frame(width: 360, height: 460)
    }

    private func add(_ code: String) {
        session.model.setLanguage(.add(code), of: target)
        session.languageTarget = nil
    }
}
