import Foundation
import KvilLibrary
import Testing

@testable import KvilUI

@MainActor
struct LibraryTextTests {
    @Test("Counts use singular and plural forms")
    func counts() {
        #expect(LibraryText.count(1, "track", "tracks") == "1 track")
        #expect(LibraryText.count(0, "track", "tracks") == "0 tracks")
    }

    @Test("The overview tells measuring from analysing the sound of tracks measured earlier")
    func soundProgress() {
        var status = LoudnessStatus()
        (status.total, status.measured, status.failureCount, status.soundWaiting) = (10, 4, 1, 3)
        #expect(LibraryText.loudness(status) == "4 of 10 tracks measured")
        #expect(LibraryText.progress(status) == 0.5)
        (status.measured, status.soundWaiting) = (9, 6)
        #expect(LibraryText.loudness(status) == "The sound of 3 of 9 tracks analysed")
        #expect(abs(LibraryText.progress(status) - 1.0 / 3) < 0.001)
        status.isPaused = true
        #expect(LibraryText.loudness(status) == "The sound of 3 of 9 tracks analysed. Paused.")
        (status.isPaused, status.soundWaiting, status.measured, status.failureCount) = (false, 0, 10, 0)
        #expect(LibraryText.loudness(status) == "Every track has been measured")
    }

    @Test("LIB-014: a new scan of everything shows how far it has come")
    func againProgress() {
        var status = LoudnessStatus()
        (status.total, status.measured, status.soundWaiting, status.againWaiting) = (10, 10, 6, 6)
        #expect(LibraryText.loudness(status) == "4 of 10 tracks measured again")
        #expect(abs(LibraryText.progress(status) - 0.4) < 0.001)
        status.isPaused = true
        #expect(LibraryText.loudness(status) == "4 of 10 tracks measured again. Paused.")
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
