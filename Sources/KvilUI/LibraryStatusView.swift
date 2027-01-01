import KvilLibrary
import SwiftUI

/// Folders, scan progress, suggested groupings and problems.
struct LibraryStatusView: View {
    let model: LibraryModel
    let removedFromQueue: [String]
    let addFolders: () -> Void
    var saver: AlbumArtSaver? = nil
    var showInFinder: ([String]) -> Void = { _ in }

    @ViewState private var asksToScanAgain = false
    private var snapshot: LibrarySnapshot { model.snapshot }

    var body: some View {
        List {
            Section("Library") {
                Text(LibraryText.summary(snapshot))
                if let scan = snapshot.scan { ScanProgressRow(scan: scan) }
                if let failure = snapshot.failure {
                    Label(StoredText.translated(failure), systemImage: "exclamationmark.triangle")
                }
                Button("Scan Everything Again…") { asksToScanAgain = true }
                    .disabled(snapshot.scan != nil || snapshot.roots.isEmpty)
            }
            Section("Folders") {
                ForEach(snapshot.roots) { root in
                    FolderRow(root: root) { model.removeFolder(root) }
                }
                Button("Add Music Folders…", action: addFolders)
            }
            if !removedFromQueue.isEmpty {
                Section("Removed from the queue") {
                    ForEach(removedFromQueue.indices, id: \.self) { index in
                        VStack(alignment: .leading) {
                            Text(removedFromQueue[index])
                            Text("No longer in the library").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Suggested albums") {
                if snapshot.suggestions.isEmpty {
                    Text("Nothing to review. Unclear groupings appear here with Yes and No.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.suggestions, id: \.self) { suggestion in
                        SuggestionRow(suggestion: suggestion) { accept in
                            model.answer(suggestion, accept: accept)
                        }
                    }
                }
            }
            if let saver { AlbumArtSection(saver: saver, showInFinder: showInFinder) }
            LoudnessSection(model: model)
            if snapshot.issueCount > 0 {
                Section(LibraryText.issues(snapshot)) {
                    ForEach(snapshot.issues) { issue in
                        PathRow(path: issue.path, detail: issue.reason)
                    }
                }
            }
        }
        .toolbar {
            Button("Rescan", systemImage: "arrow.clockwise") { model.rescan() }
                .disabled(snapshot.scan != nil)
        }
        .confirmationDialog("Scan everything again?", isPresented: $asksToScanAgain) {
            Button("Scan Everything Again") { model.scanEverythingAgain() }
        } message: {
            Text(LibraryText.scanAgain)
        }
    }
}

/// The full pass and what it found out (section 9).
private struct LoudnessSection: View {
    let model: LibraryModel
    private var status: LoudnessStatus { model.snapshot.loudness }

    var body: some View {
        Section("Loudness") {
            HStack {
                if status.isRunning {
                    ProgressView(
                        value: LibraryText.progress(status), total: 1
                    ) { Text(LibraryText.loudness(status)) }
                } else {
                    Text(LibraryText.loudness(status))
                }
                Spacer()
                if status.isRunning || status.isPaused {
                    Button(status.isPaused ? "Resume" : "Pause") {
                        model.pausesMeasuring = !status.isPaused
                    }
                }
            }
            if status.temporary > 0 {
                Text(
                    LibraryText.count(
                        status.temporary, "track uses values from an earlier scan until then.",
                        "tracks use values from an earlier scan until then.")
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            list("Could not be measured", status.failureCount) {
                ForEach(status.failures) { PathRow(path: $0.path, detail: $0.reason) }
            }
            list("Differ from an earlier log", status.differenceCount) {
                ForEach(status.differences) {
                    PathRow(path: $0.path, detail: LibraryText.difference($0))
                }
            }
            list("Results could not be saved beside the music", status.sidecarProblemCount) {
                ForEach(status.sidecarProblems) { PathRow(path: $0.path, detail: $0.reason) }
            }
            list("Log entries and files without a match", status.unmatchedCount) {
                ForEach(status.unmatched) { PathRow(path: $0.path, detail: $0.reason) }
            }
        }
    }
}

/// A list with its length in the title, or nothing if it is empty.
@MainActor @ViewBuilder private func list(
    _ title: LocalizedStringResource, _ count: Int, @ViewBuilder rows: @escaping () -> some View
) -> some View {
    if count > 0 { DisclosureGroup("\(String(localized: title)) (\(count.formatted()))", content: rows) }
}

/// The command to save album art beside the music, and what came of it (META-009).
private struct AlbumArtSection: View {
    let saver: AlbumArtSaver
    let showInFinder: ([String]) -> Void

    var body: some View {
        Section("Album Art") {
            VStack(alignment: .leading, spacing: 8) {
                Text(AlbumArtSaver.explanation).font(.callout).foregroundStyle(.secondary)
                Button("Save Album Art in Folders…") { saver.save() }.disabled(saver.isRunning)
            }
            if let run = saver.log.run {
                HStack {
                    VStack(alignment: .leading) {
                        Text(AlbumArtSaver.summary(run))
                        Text(run.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                        if saver.isChecking {
                            Text("Checking for missing album art").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Clear") { saver.dismissLog() }.disabled(saver.isRunning)
                }
                list("Album art that was not saved", run.problems.count) {
                    ForEach(run.problems) { entry in
                        row(entry, entry.problem.map { AlbumArtSaver.reason($0) } ?? "")
                    }
                }
                list("Without album art", run.withoutArt.count) {
                    ForEach(run.withoutArt) { row($0, AlbumArtSaver.reason($0, saver.log)) }
                }
            }
        }
    }

    private func row(_ entry: AlbumArtLog.Entry, _ reason: String) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(entry.name)
                Text(entry.folder).font(.caption).foregroundStyle(.secondary)
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            Spacer()
            Button("Show in Finder") { showInFinder([entry.folder]) }
        }
    }
}

/// A file and what is wrong with it. The full path can be selected and copied.
private struct PathRow: View {
    let path: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading) {
            Text((path as NSString).lastPathComponent)
            Group {
                Text(path)
                Text(StoredText.translated(detail))
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
    }
}

private struct ScanProgressRow: View {
    let scan: ScanProgress

    var body: some View {
        if let total = scan.total, total > 0 {
            ProgressView(value: Double(scan.processed), total: Double(total)) {
                Text("Reading \(scan.processed) of \(total) files")
            }
        } else {
            ProgressView { Text("Looking for music in \((scan.folder as NSString).lastPathComponent)") }
                .progressViewStyle(.linear)
        }
    }
}

private struct FolderRow: View {
    let root: LibraryRoot
    let remove: () -> Void

    var body: some View {
        HStack {
            Image(systemName: root.isOnline ? "folder" : "externaldrive.badge.xmark")
            VStack(alignment: .leading) {
                Text(root.name)
                // The path tells folders with the same name apart (UI-016).
                Text(root.path).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(LibraryText.folderStatus(root)).foregroundStyle(.secondary)
            Button("Remove", action: remove)
                .help("Stops showing this folder. Your files are not changed.")
        }
    }
}

private struct SuggestionRow: View {
    let suggestion: GroupingSuggestion
    let answer: (Bool) -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(LibraryText.question(suggestion))
                Text(StoredText.translated(suggestion.reason)).font(.caption).foregroundStyle(.secondary)
                Text(suggestion.folders.joined(separator: "\n"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("No") { answer(false) }
            Button("Yes") { answer(true) }
        }
    }
}

/// Wording, kept apart from the views so it can be tested.
enum LibraryText {
    /// Such as "1 track" and "2 tracks". Translations have their forms in `Localizable.stringsdict`,
    /// under the plural form in English, because languages differ in how many forms they need.
    static func count(_ number: Int, _ one: String, _ many: String) -> String {
        let key = "%lld \(many)"
        let format = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        return format == key
            ? "\(number.formatted()) \(number == 1 ? one : many)"
            : String.localizedStringWithFormat(format, number)
    }

    static func summary(_ snapshot: LibrarySnapshot) -> String {
        [
            count(snapshot.trackCount, "track", "tracks"),
            count(snapshot.albumCount, "album", "albums"),
            count(snapshot.singleCount, "single", "singles"),
        ].joined(separator: ", ")
    }

    static func folderStatus(_ root: LibraryRoot) -> String {
        let tracks = count(root.trackCount, "track", "tracks")
        return root.isOnline ? tracks : String(localized: "Offline, \(tracks) kept")
    }

    static func question(_ suggestion: GroupingSuggestion) -> String {
        switch suggestion.kind {
        case .merge: String(localized: "Is this one album: “\(suggestion.title)”?")
        case .compilation: String(localized: "Is “\(suggestion.title)” a compilation?")
        }
    }

    /// From 0 to 1, for what is being done now: measuring first, then analysing the rest.
    static func progress(_ status: LoudnessStatus) -> Double {
        let done = status.measured + status.failureCount
        guard done >= status.total, status.soundWaiting > 0 else {
            return Double(done) / Double(max(1, status.total))
        }
        return Double(status.measured - status.soundWaiting) / Double(max(1, status.measured))
    }

    static var scanAgain: String {
        String(
            localized:
                "Kvil reads the tags of every file and measures every track again. This can take hours. Old values are used until there are new ones. What you have changed or chosen is kept, and your music files are not changed."
        )
    }

    static func loudness(_ status: LoudnessStatus) -> String {
        let (measured, total) = (status.measured.formatted(), count(status.total, "track", "tracks"))
        // Tracks measured before Kvil could analyse how they sound are read once more.
        if status.measured + status.failureCount >= status.total, status.soundWaiting > 0 {
            let analysed = (status.measured - status.soundWaiting).formatted()
            let all = count(status.measured, "track", "tracks")
            if status.againWaiting > 0 {
                return status.isPaused
                    ? String(localized: "\(analysed) of \(all) measured again. Paused.")
                    : String(localized: "\(analysed) of \(all) measured again")
            }
            return status.isPaused
                ? String(localized: "The sound of \(analysed) of \(all) analysed. Paused.")
                : String(localized: "The sound of \(analysed) of \(all) analysed")
        }
        if status.isPaused { return String(localized: "\(measured) of \(total) measured. Paused.") }
        return status.measured < status.total || status.total == 0
            ? String(localized: "\(measured) of \(total) measured")
            : String(localized: "Every track has been measured")
    }

    static func difference(_ difference: LoudnessDifference) -> String {
        func text(_ values: LoudnessDifference.Values) -> String {
            let numbers = [values.loudness, values.range, values.truePeak].map { MeasuredValue.text($0) }
            return String(localized: "\(numbers[0]) LUFS, range \(numbers[1]) LU, peak \(numbers[2]) dBTP")
        }
        return String(localized: "Log: \(text(difference.logged))") + "\n"
            + String(localized: "Measured: \(text(difference.measured))")
    }

    static func issues(_ snapshot: LibrarySnapshot) -> String {
        let files = count(snapshot.issueCount, "file", "files")
        return snapshot.issues.count < snapshot.issueCount
            ? String(localized: "\(files) could not be read (first \(snapshot.issues.count.formatted()) shown)")
            : String(localized: "\(files) could not be read")
    }
}
