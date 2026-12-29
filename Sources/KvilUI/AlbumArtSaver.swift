import AppKit
import KvilLibrary
import Observation

/// What the last run of `AlbumArtSaver` could not do, and what searches for album art answered.
struct AlbumArtLog: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        /// The album.
        var id: Int64
        var name: String
        var folder: String
        /// What a search would ask for. Nil if there is too little to go by.
        var artist: String?
        var title: String?
        var problem: FolderArtProblem?
        /// The user removed what was found online.
        var wasRemoved = false
    }
    struct Run: Codable, Equatable {
        var date = Date()
        var saved = 0
        var wasStopped = false
        var problems: [Entry] = []
        var withoutArt: [Entry] = []
    }
    struct Answer: Codable, Equatable {
        var artist: String
        var title: String
        /// False if there was a match, but it had no image.
        var isUnmatched: Bool
    }

    var run: Run?
    /// By album. Only counts for as long as the album has the same artist and title.
    var answers: [Int64: Answer] = [:]

    func answer(for entry: Entry) -> Answer? {
        answers[entry.id].flatMap { $0.artist == entry.artist && $0.title == entry.title ? $0 : nil }
    }
}

/// Saves the album art that Kvil keeps as `cover.jpg` beside the music, when the user asks for it
/// (META-009), and lists what could not be saved and what has no album art.
@MainActor
@Observable
final class AlbumArtSaver {
    enum State: Equatable {
        case idle
        case saving(done: Int, total: Int)
        /// Looking for what is not saved yet.
        case preparing(done: Int, total: Int)
        /// Looking for albums without album art.
        case checking(done: Int, total: Int)
        case finished(String)
    }

    private(set) var state = State.idle
    private(set) var log: AlbumArtLog
    var isRunning: Bool { worker != nil }
    /// The log lacks the albums without album art until this is done.
    var isChecking: Bool { if case .checking = state { true } else { false } }
    private var worker: Task<Void, Never>?

    @ObservationIgnored weak var window: NSWindow?
    /// Replaced in tests.
    @ObservationIgnored lazy var ask: @MainActor (_ albums: Int) async -> Bool = { [weak self] in
        guard let window = self?.window else { return false }
        return await Self.question($0).beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    private let model: LibraryModel
    /// Beside the database, which has nothing about this.
    private let file: URL

    init(model: LibraryModel, file: URL) {
        self.model = model
        self.file = file
        log = (try? JSONDecoder().decode(AlbumArtLog.self, from: Data(contentsOf: file))) ?? AlbumArtLog()
    }

    /// Everywhere if `folders` is nil.
    func save(in folders: Set<String>? = nil) {
        guard worker == nil else { return }
        worker = Task {
            await run(folders)
            worker = nil
        }
    }

    func stop() { worker?.cancel() }

    /// Takes the message away, but not the log.
    func dismiss() { if case .finished = state { state = .idle } }

    func dismissLog() {
        log.run = nil
        keep()
        dismiss()
    }

    /// Remembers what a search answered, for the list of albums without art.
    func note(_ album: LibraryAlbum, _ answer: AlbumArtLog.Answer?) {
        log.answers[album.id] = answer
        if let answer, let index = log.run?.withoutArt.firstIndex(where: { $0.id == album.id }) {
            // The user may have corrected the names since the list was made.
            log.run?.withoutArt[index].artist = answer.artist
            log.run?.withoutArt[index].title = answer.title
            log.run?.withoutArt[index].name = PlaybackText.artistAndTitle(album)
        } else if answer == nil {
            log.run?.withoutArt.removeAll { $0.id == album.id }
        }
        keep()
    }

    private func run(_ folders: Set<String>?) async {
        state = .preparing(done: 0, total: 0)
        let albums = await model.everyAlbum(in: folders)
        let kept = await model.albumsWithKeptArt()
        let own = albums.filter { kept.contains($0.id) }
        var run = AlbumArtLog.Run()
        func note(_ problem: FolderArtProblem, _ album: LibraryAlbum) async {
            var entry = await entry(album)
            entry.problem = problem
            run.problems.append(entry)
        }
        // First without writing, so that the question is only about what is left to save.
        var waiting: [LibraryAlbum] = []
        for (index, album) in own.enumerated() {
            if Task.isCancelled { break }
            state = .preparing(done: index, total: own.count)
            switch await model.saveArtInFolder(album.id, isTrial: true) {
            case .saved: waiting.append(album)
            case .alreadySaved: break
            case .failed(let problem): await note(problem, album)
            }
        }
        if !waiting.isEmpty {
            guard !Task.isCancelled, await ask(waiting.count), !Task.isCancelled else {
                state = .idle
                return
            }
        }
        for (index, album) in waiting.enumerated() {
            if Task.isCancelled { break }
            state = .saving(done: index, total: waiting.count)
            switch await model.saveArtInFolder(album.id) {
            case .saved: run.saved += 1
            case .alreadySaved: break
            case .failed(let problem): await note(problem, album)
            }
        }
        // Shown at once, because the rest takes minutes on a network drive.
        run.date = Date()
        log.run = run
        let others = albums.filter { !kept.contains($0.id) }
        for (index, album) in others.enumerated() {
            if Task.isCancelled { break }
            state = .checking(done: index, total: others.count)
            guard await model.isMissingArt(album.id) else { continue }
            var entry = await entry(album)
            entry.wasRemoved = await model.wasFoundArtRemoved(album.id)
            run.withoutArt.append(entry)
        }
        run.wasStopped = Task.isCancelled
        run.date = Date()
        log.run = run
        keep()
        state = .finished(Self.summary(run))
    }

    private func entry(_ album: LibraryAlbum) async -> AlbumArtLog.Entry {
        let track = await model.allTracks(album.id).first
        let query = AlbumArtFinder.query(album)
        let title = album.title ?? track.map { PlaybackText.title($0) } ?? PlaybackText.title(album)
        return AlbumArtLog.Entry(
            id: album.id, name: PlaybackText.artist(album) + " – " + title,
            folder: track.map { ($0.path as NSString).deletingLastPathComponent } ?? "",
            artist: query?.artist, title: query?.title)
    }

    /// The log is also in memory, so a failure only means that it is gone after a restart.
    private func keep() { try? JSONEncoder().encode(log).write(to: file, options: .atomic) }

    // MARK: - Wording

    static func summary(_ run: AlbumArtLog.Run) -> String {
        func albums(_ number: Int) -> String { LibraryText.count(number, "album", "albums") }
        var parts: [String] = []
        if run.wasStopped { parts.append(String(localized: "Stopped before the end.")) }
        parts.append(
            run.saved == 0 && run.problems.isEmpty
                ? String(localized: "No new album art to save.")
                : String(localized: "Saved album art for \(albums(run.saved))."))
        if !run.problems.isEmpty { parts.append(String(localized: "Not saved: \(albums(run.problems.count)).")) }
        if !run.withoutArt.isEmpty {
            parts.append(String(localized: "Without album art: \(albums(run.withoutArt.count))."))
        }
        return parts.joined(separator: " ")
    }

    static func reason(_ problem: FolderArtProblem) -> String {
        switch problem {
        case .unclearFolder: String(localized: "The album is in several folders, and it is not clear which one to use.")
        case .sharedFolder: String(localized: "There are other albums in the same folder.")
        case .hasImage: String(localized: "There is already an image in the folder.")
        case .unavailable: String(localized: "The folder is not available.")
        case .unreadable: String(localized: "Kvil’s own copy of the image cannot be read.")
        case .notWritten(let code):
            String(localized: "The image could not be written: \(String(cString: strerror(code))) (error \(String(code))).")
        }
    }

    /// Why an album has no art.
    static func reason(_ entry: AlbumArtLog.Entry, _ log: AlbumArtLog) -> String {
        if entry.artist == nil { return String(localized: "Needs an artist and an album tag") }
        if entry.wasRemoved { return String(localized: "You removed what was found online.") }
        guard let answer = log.answer(for: entry) else { return String(localized: "Not searched for yet.") }
        return reason(answer)
    }

    static func reason(_ answer: AlbumArtLog.Answer) -> String {
        answer.isUnmatched
            ? String(localized: "No clear match at MusicBrainz.")
            : String(localized: "Found at MusicBrainz, but the Cover Art Archive has no image.")
    }

    static func question(_ albums: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(
            localized: "Save album art for \(LibraryText.count(albums, "album", "albums")) in your music folders?")
        alert.informativeText = explanation
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        // Quitting counts as no. Otherwise macOS refuses to quit, without saying why.
        alert.window.preventsApplicationTerminationWhenModal = false
        return alert
    }

    static var explanation: String {
        String(localized: "Album art that you chose, or that Kvil found online, is saved as cover.jpg beside the music. Images that are already there are never replaced, and your music files are not changed.")
    }
}
