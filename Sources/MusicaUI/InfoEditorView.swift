import MusicaLibrary
import SwiftUI

/// Corrects the metadata of one or more tracks. Only the library changes (META-002, LIB-005).
struct InfoEditorView: View {
    let editor: InfoEditor
    let session: AppSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(editor.title).font(.title2.bold()).lineLimit(2)
                Text("Corrections are kept in Musica. Your files are not changed.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding([.horizontal, .top], 20)
            Form {
                ForEach(editor.fields) { FieldRow(field: $0, editor: editor) }
            }
            .formStyle(.grouped)
            HStack {
                Button("Use All Tags") { editor.resetAll() }.disabled(!editor.canResetAll)
                Spacer()
                Button("Cancel", role: .cancel) { session.editor = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { session.saveEditor() }
                    .keyboardShortcut(.defaultAction).disabled(!editor.canSave)
            }
            .padding(20)
        }
        .frame(width: 600, height: 600)
    }
}

private struct FieldRow: View {
    let field: InfoEditor.Field
    let editor: InfoEditor

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                TextField(
                    InfoEditor.label(field.id),
                    text: Binding { field.text } set: { editor.setText($0, field.id) },
                    prompt: Text(field.placeholder)
                )
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                Button("Use Tag") { editor.reset(field.id) }
                    .disabled(!field.canReset).help("Trust the tag in the file")
                Button("Clear") { editor.clear(field.id) }
                    .disabled(!field.canClear).help("Ignore the tag and treat this as unknown")
            }
            .controlSize(.small)
        } label: {
            Text(InfoEditor.label(field.id))
            if let note = field.note {
                Text(note).foregroundStyle(field.isValid ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }
        }
    }
}
