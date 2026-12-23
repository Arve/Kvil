import Foundation
import MusicaLibrary
import Testing

@testable import MusicaUI

@MainActor
struct LibraryTextTests {
    @Test("Counts use singular and plural forms")
    func counts() {
        #expect(LibraryText.count(1, "track", "tracks") == "1 track")
        #expect(LibraryText.count(0, "track", "tracks") == "0 tracks")
    }

    @Test("The model opens an empty library and reports its state")
    func modelStarts() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = LibraryModel(databaseURL: folder.appending(path: "Library.sqlite"))
        await model.start()
        for _ in 0..<100 where !model.isLoaded { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.isLoaded)
        #expect(model.openError == nil)
        #expect(model.snapshot.roots.isEmpty)
    }
}
