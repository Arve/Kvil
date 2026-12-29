import AppKit
import KvilLibrary
import KvilNetwork
import Observation
import SwiftUI

/// Searches online for missing album art, when the user asks for it (META-008, META-024). Works
/// through the albums one by one in the background, in rounds (META-030): first what only needs the
/// Cover Art Archive, then the disc IDs, and the names last. When a service is busy, what needs it
/// waits, also after a restart.
@MainActor
@Observable
final class AlbumArtFinder {
    typealias Search = @Sendable (AlbumArtQuery) async throws -> AlbumArtResult

    enum State: Equatable {
        case idle
        /// Looking for albums without album art. Takes a while on a network drive.
        case checking(done: Int, total: Int)
        case searching(done: Int, total: Int)
        /// A service is busy or cannot be reached.
        case waiting(String)
        case finished(String)
    }

    private(set) var state = State.idle
    /// SEC-003. Asked for once, and can be withdrawn in Settings.
    var isAllowed: Bool {
        didSet {
            defaults?.set(isAllowed, forKey: Self.key)
            if !isAllowed { stop() }
        }
    }

    /// Named anew when IDs were added to what is sent, so that everyone is asked again.
    private static let key = "searchesForAlbumArtWithIDs"
    @ObservationIgnored weak var window: NSWindow?
    /// Replaced in tests.
    @ObservationIgnored lazy var ask: @MainActor () async -> Bool = { [weak self] in
        guard let window = self?.window else { return false }
        return await Self.question().beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    /// Told what each search answered. Nil when art was found.
    @ObservationIgnored var note: (LibraryAlbum, AlbumArtLog.Answer?) -> Void = { _, _ in }
    private let model: LibraryModel
    private let search: Search?
    private let defaults: UserDefaults?
    /// Replaced in tests.
    struct Clock: Sendable {
        var now: @MainActor @Sendable () -> Date = { Date() }
        var sleep: @MainActor @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    }
    @ObservationIgnored var clock = Clock()
    @ObservationIgnored private var nap: Task<Void, Never>?
    /// Where the queue is kept.
    private let file: URL?
    /// Lists of albums, given when their turn comes.
    @ObservationIgnored private var requests: [() async -> [LibraryAlbum]] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var isAsking = false

    init(model: LibraryModel, search: Search?, defaults: UserDefaults?, file: URL? = nil) {
        self.model = model
        self.file = file
        self.search = search
        self.defaults = defaults
        isAllowed = defaults?.bool(forKey: Self.key) ?? false
    }

    /// Also if the user once removed what was found, because this album was asked for by itself.
    func find(_ album: LibraryAlbum) {
        request { [model] in await model.isMissingArt(album.id) ? [album] : [] }
    }

    func find(in folders: Set<String>) {
        request { [weak self, model] in
            await model.albumsWithoutArt(in: folders) { self?.state = .checking(done: $0, total: $1) }
        }
    }

    /// Goes on with what was left when Kvil was quit. Needs the library.
    func resume() {
        guard worker == nil, AlbumArtQueue.read(file) != nil else { return }
        guard isAllowed, search != nil else { return AlbumArtQueue().write(file) }
        worker = Task { await run() }
    }

    func stop() {
        requests = []
        worker?.cancel()
    }

    /// Takes the result away.
    func dismiss() { if case .finished = state { state = .idle } }

    private func request(_ albums: @escaping () async -> [LibraryAlbum]) {
        guard search != nil else { return }
        guard isAllowed else {
            guard !isAsking else { return }
            isAsking = true
            Task {
                let isAllowed = await ask()
                isAsking = false
                guard isAllowed else { return }
                self.isAllowed = true
                request(albums)
            }
            return
        }
        requests.append(albums)
        nap?.cancel()
        startIfNeeded()
    }

    private func startIfNeeded() {
        if worker == nil, !requests.isEmpty { worker = Task { await run() } }
    }

    private func run() async {
        guard let search else { return }
        // The file is only there if Kvil was quit before the end.
        var queue = AlbumArtQueue.read(file) ?? AlbumArtQueue()
        var (total, done, found, inRow) = (queue.items.count, 0, 0, 0)
        var failures: [String] = []
        var (failed, isOver) = (0, false)
        var unanswered: AlbumArtLog.Answer?  // The last album that nothing was found for.
        while !Task.isCancelled, !isOver {
            while !requests.isEmpty, !Task.isCancelled {
                state = .checking(done: 0, total: 0)
                let albums = await requests.removeFirst()()
                for (index, album) in albums.enumerated()
                where !Task.isCancelled && !queue.items.contains(where: { $0.id == album.id }) {
                    state = .checking(done: index, total: albums.count)
                    total += 1
                    guard var query = Self.query(album) else {
                        done += 1
                        continue
                    }
                    add(await model.identifiers(album.id), to: &query)  // Reads logs in the music folders.
                    queue.items.append(.init(id: album.id, query: query, steps: query.steps))
                }
            }
            guard !Task.isCancelled else { break }
            queue.write(file)
            guard !queue.items.isEmpty else { break }
            let now = clock.now()
            guard let index = queue.next(at: now) else {
                guard let wait = queue.wait(at: now) else { break }
                state = .waiting(Self.waiting(wait, albums: queue.items.count))
                await sleep(wait.until.timeIntervalSince(now))
                continue
            }
            state = .searching(done: done, total: total)
            var item = queue.items[index]
            guard let album = await model.album(item.id) else {
                queue.items.remove(at: index)  // Gone in the meantime.
                done += 1
                continue
            }
            // The user may have corrected the names since.
            if let query = Self.query(album) { (item.query.artist, item.query.title) = (query.artist, query.title) }
            // Without IDs, the names are the whole search.
            let step = item.steps[0]
            if item.steps.count > 1 || item.query.step != nil { item.query.step = step }
            if step == .names, item.query.discs.contains(where: { item.query.known[$0] == nil }) {
                // What was answered about the CDs since, also before Kvil was quit.
                var now = item.query
                add(await model.identifiers(album.id), to: &now)
                item.query.known.merge(now.known) { $1 }
            }
            do {
                let answer = try await search(item.query)
                inRow = 0
                queue.waits[.coverArtArchive] = nil
                if step != .known { queue.waits[.musicBrainz] = nil }
                if case .unfinished(let tried) = answer, item.steps.count > 1 {
                    item.query.tried = tried
                    item.steps.removeFirst()
                    queue.items[index] = item
                    continue
                }
                if case .found(let image) = answer, await model.keepFoundArt(image, for: album.id) {
                    found += 1
                    note(album, nil)
                } else {
                    unanswered = .init(
                        artist: item.query.artist, title: item.query.title, isUnmatched: answer == .noMatch)
                    note(album, unanswered)
                }
            } catch {
                if Task.isCancelled { break }
                let (reason, error) = (Self.reason(error), error as? AlbumArtError)
                if let error, error.isPassing, let service = error.service {
                    // MusicBrainz comes first, so it has answered.
                    if service == .coverArtArchive, step != .known { queue.waits[.musicBrainz] = nil }
                    queue.wait(for: service, reason, from: clock.now())
                    continue
                }
                if !failures.contains(reason) { failures.append(reason) }
                if error?.isPersonal == true {
                    isOver = true
                    continue
                }
                failed += 1
                inRow += 1
                if inRow >= 3 {
                    if let service = error?.service {
                        queue.wait(for: service, reason, from: clock.now())
                    } else {
                        isOver = true
                    }
                }
            }
            queue.items.remove(at: index)
            done += 1
        }
        let wasStopped = Task.isCancelled
        AlbumArtQueue().write(file)
        if wasStopped, total == 0 {
            state = .idle
        } else {
            state = .finished(
                Self.summary(
                    found: found, of: total, reason: unanswered.map { AlbumArtSaver.reason($0) },
                    failures: failures,
                    notSearched: wasStopped ? 0 : total - done + failed))
        }
        if !wasStopped, isOver { requests = [] }  // The rest would fail too.
        worker = nil
        startIfNeeded()  // Something may have been asked for right after stopping.
    }

    /// Ends early when there is something new to do, or the search is stopped.
    private func sleep(_ seconds: TimeInterval) async {
        let nap = Task { [clock] in await clock.sleep(seconds) }
        self.nap = nap
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
        self.nap = nil
    }

    private static func waiting(_ wait: AlbumArtQueue.Wait, albums: Int) -> String {
        let albums = LibraryText.count(albums, "album", "albums")
        let time = wait.until.formatted(date: .omitted, time: .shortened)
        return wait.reason + " " + String(localized: "Trying again at \(time). Left to search: \(albums).")
    }

    /// META-029
    private func add(_ ids: AlbumIdentifiers, to query: inout AlbumArtQuery) {
        query.release = ids.release
        query.discs = ids.discs
        query.known = ids.known.mapValues { $0.map { AlbumArtRelease(id: $0.id, group: $0.group) } }
    }

    /// Nil for what cannot be recognised with certainty: without an artist or a title, or a single
    /// whose title is only a guess.
    static func query(_ album: LibraryAlbum) -> AlbumArtQuery? {
        guard !(album.isSingle && album.isInferred), let title = album.title,
            let artist = album.artist ?? (album.isCompilation ? "Various Artists" : nil)
        else { return nil }
        return AlbumArtQuery(artist: artist, title: title, trackCount: album.trackCount, isSingle: album.isSingle)
    }

    /// Each reason why an album could not be looked up is given once. Why nothing was found is only
    /// told for a single album. For more, the list in Music Folders has it.
    static func summary(
        found: Int, of total: Int, reason: String? = nil, failures: [String], notSearched: Int
    ) -> String {
        guard total > 0 else { return String(localized: "No album art is missing.") }
        let albums = LibraryText.count(total, "album", "albums")
        let text = String(localized: "Found album art for \(found.formatted()) of \(albums).")
        guard !failures.isEmpty else { return total == 1 ? [text, reason].compactMap { $0 }.joined(separator: " ") : text }
        var parts = [text] + failures
        if notSearched > 0, total > 1 {
            let albums = LibraryText.count(notSearched, "album", "albums")
            parts.append(String(localized: "Not searched: \(albums)."))
        }
        return (parts + [String(localized: "Try again later.")]).joined(separator: " ")
    }

    /// Which service failed, and how, with the code that its documentation or macOS uses.
    static func reason(_ error: any Error) -> String {
        guard let error = error as? AlbumArtError, let service = error.service?.rawValue
        else { return String(localized: "The services could not be reached.") }
        if let network = error.network {
            var text = network.localizedDescription
            if text.hasSuffix(".") { text.removeLast() }
            return String(localized: "\(service) could not be reached: \(text) (error \(String(network.errorCode))).")
        }
        let status = String(error.status)
        if error.isForSearches {
            return String(localized: "\(service) is too busy for searches right now (HTTP \(status)).")
        }
        if error.isForEveryone {
            return String(localized: "\(service) is too busy for everyone right now (HTTP \(status)).")
        }
        if let limit = error.limit {
            return String(localized: "\(service) is limiting requests from Kvil or your address (HTTP \(status), \(limit)).")
        }
        if error.isRefusal { return String(localized: "\(service) refuses requests right now (HTTP \(status)).") }
        return error.status == 200
            ? String(localized: "\(service) sent an answer that Kvil cannot read.")
            : String(localized: "\(service) answered with an error (HTTP \(status)).")
    }

    static var explanation: String {
        String(localized: "For albums without album art, Kvil sends the artist and title, or the MusicBrainz ID of the release or the CD, to MusicBrainz, and fetches images from the Cover Art Archive, which is hosted by the Internet Archive. They also see your IP address, and that you use Kvil. Nothing else about you or your library is sent. Kvil only searches when you ask it to.")
    }

    static func question() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Search online for missing album art?")
        alert.informativeText = explanation
        alert.addButton(withTitle: String(localized: "Allow"))
        alert.addButton(withTitle: String(localized: "Don’t Allow")).keyEquivalent = "\u{1b}"
        // Quitting counts as no. Otherwise macOS refuses to quit, without saying why.
        alert.window.preventsApplicationTerminationWhenModal = false
        return alert
    }
}

/// The command for one album. Says why when there is too little to search for.
struct FindAlbumArtButton: View {
    let album: LibraryAlbum
    let finder: AlbumArtFinder

    var body: some View {
        let canSearch = AlbumArtFinder.query(album) != nil
        Button { finder.find(album) } label: {
            Text("Find Missing Album Art")
            if !canSearch { Text("Needs an artist and an album tag") }
        }
        .disabled(!canSearch)
    }
}

extension View {
    /// An overlay, because it must not take part in the size of the page. As a safe area it once
    /// pushed all of the content out of the window: macOS asked for its height at almost no width.
    func albumArtStatus(
        _ finder: AlbumArtFinder, _ queue: QueueNotice? = nil, _ saver: AlbumArtSaver? = nil
    ) -> some View {
        overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if let queue, let text = queue.text {
                    StatusRow(text: text) {
                        Button("Close", systemImage: "xmark.circle.fill") { queue.dismiss() }.help("Close")
                    }
                }
                if let saver { SavingStatus(saver: saver) }
                AlbumArtStatus(finder: finder)
            }
        }
    }
}

private struct StatusRow<Action: View>: View {
    let text: String
    @ViewBuilder let button: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            button.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .padding(12)
    }
}

/// Progress and result, at the bottom of the sidebar, where they cover nothing.
private struct AlbumArtStatus: View {
    let finder: AlbumArtFinder

    var body: some View {
        switch finder.state {
        case .idle: EmptyView()
        case .checking(let done, let total):
            WorkingRow(
                text: String(localized: "Checking for missing album art"), done: done, total: total,
                stop: finder.stop)
        case .searching(let done, let total):
            WorkingRow(
                text: String(localized: "Searching for album art: \((done + 1).formatted()) of \(total.formatted())"),
                done: done, total: total, stop: finder.stop)
        case .waiting(let text):
            StatusRow(text: text) {
                Button("Stop", systemImage: "stop.circle.fill", action: finder.stop).help("Stop")
            }
        case .finished(let text):
            StatusRow(text: text) {
                Button("Close", systemImage: "xmark.circle.fill") { finder.dismiss() }.help("Close")
            }
        }
    }
}

/// META-009
private struct SavingStatus: View {
    let saver: AlbumArtSaver

    var body: some View {
        switch saver.state {
        case .idle: EmptyView()
        case .preparing(let done, let total):
            WorkingRow(
                text: String(localized: "Checking which album art is already saved"), done: done, total: total,
                stop: saver.stop)
        case .saving(let done, let total):
            WorkingRow(
                text: String(localized: "Saving album art: \((done + 1).formatted()) of \(total.formatted())"),
                done: done, total: total, stop: saver.stop)
        case .checking(let done, let total):
            WorkingRow(
                text: String(localized: "Checking for missing album art"), done: done, total: total,
                stop: saver.stop)
        case .finished(let text):
            StatusRow(text: text + " " + String(localized: "See Music Folders.")) {
                Button("Close", systemImage: "xmark.circle.fill") { saver.dismiss() }.help("Close")
            }
        }
    }
}

private struct WorkingRow: View {
    let text: String
    let done: Int
    let total: Int
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StatusRow(text: text) {
                Button("Stop", systemImage: "stop.circle.fill", action: stop).help("Stop")
            }
            ProgressView(value: Double(done), total: Double(max(1, total)))
                .controlSize(.small).padding([.horizontal, .bottom], 12)
        }
    }
}

/// SEC-003
struct AlbumArtSettings: View {
    @Bindable var finder: AlbumArtFinder

    var body: some View {
        Section("Album Art") {
            Toggle("Allow searching online for missing album art", isOn: $finder.isAllowed)
            Text(AlbumArtFinder.explanation).font(.caption).foregroundStyle(.secondary)
        }
    }
}
