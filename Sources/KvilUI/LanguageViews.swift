import KvilLibrary
import SwiftUI

/// What is tagged with a language (META-026).
enum LanguageTarget: Identifiable, Equatable {
    case album(LibraryAlbum)
    case artist(LibraryArtist)
    /// Every folder that directly holds the tracks.
    case folders(Set<String>)

    var id: String {
        switch self {
        case .album(let album): "album \(album.id)"
        case .artist(let artist): "artist \(artist.id)"
        case .folders(let folders): folders.sorted().joined(separator: "\n")
        }
    }

    var title: String {
        switch self {
        case .album(let album): PlaybackText.title(album)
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

/// Languages already in use, with a tick if all of the albums have them. Folders show no ticks,
/// because their albums are not known until they are looked up, so a choice there only adds.
struct LanguageMenu: View {
    let target: LanguageTarget
    let albums: [LibraryAlbum]
    let session: AppSession

    /// The albums that a choice here changes.
    static func changeable(_ albums: [LibraryAlbum], _ target: LanguageTarget) -> [LibraryAlbum] {
        if case .album = target { return albums }
        return albums.filter { !$0.languages.isOwn }
    }

    var body: some View {
        Menu("Language") {
            ForEach(session.model.usedLanguages, id: \.self) { item($0) }
            item(AlbumLanguages.instrumental)
            Button("Other Language…") { session.languageTarget = target }
            Divider()
            Button("Clear") { session.model.setLanguage(.clear, of: target) }
                .disabled(
                    !albums.isEmpty && Self.changeable(albums, target).allSatisfy(\.languages.codes.isEmpty))
        }
    }

    @ViewBuilder private func item(_ code: String) -> some View {
        let changeable = Self.changeable(albums, target)
        if albums.isEmpty {
            Button(LanguageText.name(code)) { session.model.setLanguage(.add(code), of: target) }
        } else {
            Toggle(
                LanguageText.name(code),
                isOn: Binding {
                    !changeable.isEmpty && changeable.allSatisfy { $0.languages.contains(code) }
                } set: {
                    session.model.setLanguage($0 ? .add(code) : .remove(code), of: target)
                }
            )
            .disabled(changeable.isEmpty)
        }
    }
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
