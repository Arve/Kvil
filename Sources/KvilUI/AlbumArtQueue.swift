import Foundation
import KvilNetwork

/// What `AlbumArtFinder` has left to do, kept in a file so that it survives quitting (META-030).
struct AlbumArtQueue: Codable, Equatable {
    struct Item: Codable, Equatable {
        /// The album.
        var id: Int64
        var query: AlbumArtQuery
        /// What is left to try. Never empty.
        var steps: [AlbumArtQuery.Step]
    }
    /// A service that refused or could not be reached is left alone until then.
    struct Wait: Codable, Equatable {
        var until: Date
        /// How many times in a row.
        var count: Int
        var reason: String
    }

    var items: [Item] = []
    var waits: [AlbumArtError.Service: Wait] = [:]

    /// MusicBrainz does not say how long to wait, so this is on the careful side. A little is added
    /// at random, so that not every copy of Kvil comes back at the same time.
    private static let minutes: [Double] = [15, 30, 60]

    mutating func wait(for service: AlbumArtError.Service, _ reason: String, from now: Date) {
        let count = waits[service]?.count ?? 0
        let minutes = Self.minutes[min(count, Self.minutes.count - 1)] * .random(in: 1...1.2)
        waits[service] = Wait(until: now + minutes * 60, count: count + 1, reason: reason)
    }

    /// The first album in the earliest round that needs nothing that has to wait.
    func next(at now: Date) -> Int? {
        guard !isWaiting(.coverArtArchive, now) else { return nil }
        let isBusy = isWaiting(.musicBrainz, now)
        return items.indices.filter { !isBusy || items[$0].steps[0] == .known }
            .min { (items[$0].steps[0].rawValue, $0) < (items[$1].steps[0].rawValue, $1) }
    }

    /// What `next` waits for.
    func wait(at now: Date) -> Wait? {
        isWaiting(.coverArtArchive, now) ? waits[.coverArtArchive]
            : isWaiting(.musicBrainz, now) ? waits[.musicBrainz] : nil
    }

    private func isWaiting(_ service: AlbumArtError.Service, _ now: Date) -> Bool {
        waits[service].map { $0.until > now } ?? false
    }

    // MARK: - The file

    static func read(_ file: URL?) -> AlbumArtQueue? {
        file.flatMap { try? JSONDecoder().decode(Self.self, from: Data(contentsOf: $0)) }
    }

    /// The queue is also in memory, so a failure only means that it is gone after a restart.
    func write(_ file: URL?) {
        guard let file else { return }
        if items.isEmpty {
            try? FileManager.default.removeItem(at: file)
        } else {
            try? JSONEncoder().encode(self).write(to: file, options: .atomic)
        }
    }
}
