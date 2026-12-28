import KvilLibrary
import SwiftUI

/// A search that is being given a name, or changed (SRCH-014).
struct SearchEditor: Identifiable {
    /// Nil for a new one.
    var saved: SavedSearch?
    var name: String
    var text: String
    var id: Int64 { saved?.id ?? 0 }

    init(_ saved: SavedSearch) { (self.saved, name, text) = (saved, saved.name, saved.text) }
    init(text: String) { (self.text, name) = (text, text) }

    /// What Kvil suggests for a search that is not saved: a varied order, where the search has none.
    static func suggestion(for text: String) -> SearchEditor {
        var editor = SearchEditor(text: text)
        if SearchOutline.suitsVarying(text) { editor.isVaried = true }
        return editor
    }

    /// SRCH-021. The choice is only a part of the text, so that nothing is hidden.
    var isVaried: Bool {
        get { SearchOutline.isVaried(text) }
        set { text = SearchOutline.setVaried(newValue, text) }
    }

    var canSave: Bool { ![name, text].contains { $0.allSatisfy(\.isWhitespace) } }
}

struct SearchEditorView: View {
    let session: AppSession
    @ViewState private var editor: SearchEditor
    @ViewState private var problem: String?

    init(editor: SearchEditor, session: AppSession) {
        self.session = session
        _editor = ViewState(wrappedValue: editor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(editor.saved == nil ? "Save Search" : "Edit Search").font(.title2.bold())
            Form {
                TextField("Name", text: $editor.name)
                TextField("Search", text: $editor.text)
                Toggle("Vary the order", isOn: $editor.isVaried)
                Text("The order stays the same all day, and slowly changes from day to day.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { session.searchEditor = nil }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!editor.canSave)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func save() {
        Task {
            do {
                try await session.save(editor)
                session.searchEditor = nil
            } catch {
                problem = StoredText.translated((error as? SearchError)?.message ?? error.localizedDescription)
            }
        }
    }
}

/// In the menu of a tile and of a row in the sidebar.
struct SavedSearchCommands: View {
    let search: SavedSearch
    let session: AppSession

    var body: some View {
        Button("Edit…") { session.searchEditor = SearchEditor(search) }
        Button("Delete…", role: .destructive) { session.searchToDelete = search }
    }
}

extension View {
    /// The windows for changing and deleting a saved search.
    func savedSearchDialogs(_ session: AppSession) -> some View { modifier(SavedSearchDialogs(session: session)) }
}

struct SavedSearchDialogs: ViewModifier {
    let session: AppSession

    func body(content: Content) -> some View {
        @Bindable var session = session
        let search = session.searchToDelete
        content
            .sheet(item: $session.searchEditor) { SearchEditorView(editor: $0, session: session) }
            .alert(
                "Delete “\(search?.name ?? "")”?",
                isPresented: Binding { session.searchToDelete != nil } set: { if !$0 { session.searchToDelete = nil } },
                presenting: search
            ) { search in
                Button("Delete", role: .destructive) { session.model.deleteSavedSearch(search) }
                Button("Cancel", role: .cancel) {}
            } message: { search in
                Text(Self.warning(search, among: session.model.savedSearches))
            }
    }

    /// Searches that include the deleted one have a line each, in a paragraph of their own.
    static func warning(_ search: SavedSearch, among all: [SavedSearch]) -> String {
        let users = all.filter { $0.uses(search) }.map { "• " + $0.name }
        guard !users.isEmpty else { return String(localized: "Your music is not affected. This cannot be undone.") }
        return [
            String(localized: "These saved searches include it, and will stop working:"),
            users.joined(separator: "\n"), String(localized: "This cannot be undone."),
        ].joined(separator: "\n\n")
    }
}
