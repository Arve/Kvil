import Observation
import SwiftUI

/// Tells which albums left the queue because their files are gone (QUE-003).
@MainActor
@Observable
final class QueueNotice {
    /// Since Kvil was opened, for the overview of the library.
    private(set) var titles: [String] = []
    private var unseen: [String] = []

    var text: String? {
        guard let first = unseen.first else { return nil }
        return unseen.count == 1
            ? String(localized: "“\(first)” is no longer in the library and was removed from the queue.")
            : String(localized: "No longer in the library, and removed from the queue: \(unseen.joined(separator: ", ")).")
    }

    func add(_ new: [String]) {
        guard !new.isEmpty else { return }
        titles += new
        unseen += new
    }

    func dismiss() { unseen = [] }
}
