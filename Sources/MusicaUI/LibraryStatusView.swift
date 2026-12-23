import MusicaLibrary
import SwiftUI

/// Folders, scan progress, suggested groupings and problems.
struct LibraryStatusView: View {
    let model: LibraryModel
    let addFolders: () -> Void

    private var snapshot: LibrarySnapshot { model.snapshot }

    var body: some View {
        List {
            Section("Library") {
                Text(LibraryText.summary(snapshot))
                if let scan = snapshot.scan { ScanProgressRow(scan: scan) }
                if let failure = snapshot.failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                }
            }
            Section("Folders") {
                ForEach(snapshot.roots) { root in
                    FolderRow(root: root) { model.removeFolder(root) }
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
            Button("Add Folders", systemImage: "plus", action: addFolders)
            Button("Rescan", systemImage: "arrow.clockwise") { model.rescan() }
                .disabled(snapshot.scan != nil)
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
                        value: Double(status.measured + status.failureCount),
                        total: Double(max(1, status.total))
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
                    "\(LibraryText.count(status.temporary, "track uses", "tracks use")) values from an earlier scan until then."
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

    @ViewBuilder private func list(
        _ title: String, _ count: Int, @ViewBuilder rows: @escaping () -> some View
    ) -> some View {
        if count > 0 { DisclosureGroup("\(title) (\(count.formatted()))", content: rows) }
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
                Text(detail)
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
                Text(suggestion.reason).font(.caption).foregroundStyle(.secondary)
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
    static func count(_ number: Int, _ one: String, _ many: String) -> String {
        "\(number.formatted()) \(number == 1 ? one : many)"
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
        return root.isOnline ? tracks : "Offline, \(tracks) kept"
    }

    static func question(_ suggestion: GroupingSuggestion) -> String {
        switch suggestion.kind {
        case .merge: "Is this one album: “\(suggestion.title)”?"
        case .compilation: "Is “\(suggestion.title)” a compilation?"
        }
    }

    static func loudness(_ status: LoudnessStatus) -> String {
        let progress =
            "\(status.measured.formatted()) of \(count(status.total, "track", "tracks")) measured"
        if status.isPaused { return progress + ". Paused." }
        return status.measured < status.total || status.total == 0
            ? progress : "Every track has been measured"
    }

    static func difference(_ difference: LoudnessDifference) -> String {
        func text(_ values: LoudnessDifference.Values) -> String {
            String(
                format: "%.1f LUFS, range %.1f LU, peak %.1f dBTP", values.loudness, values.range,
                values.truePeak)
        }
        return "Log: \(text(difference.logged))\nMeasured: \(text(difference.measured))"
    }

    static func issues(_ snapshot: LibrarySnapshot) -> String {
        let all = count(snapshot.issueCount, "file", "files") + " could not be read"
        return snapshot.issues.count < snapshot.issueCount
            ? all + " (first \(snapshot.issues.count) shown)" : all
    }
}
