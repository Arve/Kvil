import MusicaLibrary
import SwiftUI

public struct RootView: View {
    private let model: LibraryModel
    @ViewState private var isChoosingFolders = false

    public init(model: LibraryModel) { self.model = model }

    public var body: some View {
        content
            .frame(minWidth: 640, minHeight: 420)
            .fileImporter(
                isPresented: $isChoosingFolders, allowedContentTypes: [.folder],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result { model.addFolders(urls) }
            }
            .task { await model.start() }
    }

    @ViewBuilder private var content: some View {
        if let error = model.openError {
            ContentUnavailableView(
                "The library cannot be opened", systemImage: "exclamationmark.triangle",
                description: Text(error))
        } else if !model.isLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.snapshot.roots.isEmpty {
            ContentUnavailableView {
                Label(AppIdentity.name, systemImage: "opticaldisc")
            } description: {
                Text("Choose the folders that hold your music. Your files are never changed.")
            } actions: {
                Button("Add Music Folders…") { isChoosingFolders = true }
            }
        } else {
            LibraryStatusView(model: model) { isChoosingFolders = true }
        }
    }
}
