import AppKit
import KvilLibrary
import SwiftUI

/// Search results as a table that can be pasted into a spreadsheet or a text (SRCH-022).
enum ResultsTable {
    static let counts = 1...1_000
    static let usualCount = 100

    /// The first of each kind, in the order they are shown. Tabs between the columns, and an empty line
    /// between the kinds.
    static func text(_ results: SearchResults, top count: Int, albums: (SearchHit) -> Int) -> String {
        let kinds: [SearchKind] = results.kind.map { [$0] } ?? [.track, .album, .artist]
        return kinds.filter { !results[$0].isEmpty }.map { kind in
            let rows = results[kind].prefix(max(0, count)).map { hit in
                about(hit, results.fields, albums) + values(hit, results)
            }
            return ([headings(kind, results.fields)] + rows).map { $0.map(cell).joined(separator: "\t") + "\n" }.joined()
        }.joined(separator: "\n")
    }

    /// All that was found, which can be the whole library, so it is not made on the main thread.
    /// - Parameter albums: How many albums each artist and genre has.
    @concurrent static func all(_ results: SearchResults, albums: [String: Int]) async -> String {
        text(results, top: .max) { albums[$0.id] ?? 0 }
    }

    private static func headings(_ kind: SearchKind, _ fields: [SearchField]) -> [String] {
        let own: [String] =
            switch kind {
            case .track:
                [String(localized: "Title"), String(localized: "Artist"), String(localized: "Album")]
                    + (fields.contains(.length) ? [] : [String(localized: "Length")])
            case .album: [String(localized: "Album"), String(localized: "Artist")]
            case .artist: [String(localized: "Artist"), String(localized: "Albums")]
            case .genre: [String(localized: "Genre"), String(localized: "Albums")]
            }
        // Artists and genres have no values of their own.
        return own + (kind == .track || kind == .album ? fields.map(\.rawValue) : [])
    }

    private static func about(_ hit: SearchHit, _ fields: [SearchField], _ albums: (SearchHit) -> Int) -> [String] {
        switch hit {
        case .track(let track):
            [PlaybackText.title(track), track.artist ?? "", track.album ?? ""]
                + (fields.contains(.length) ? [] : [PlaybackText.duration(track.duration)])
        case .album(let album): [PlaybackText.title(album), PlaybackText.artist(album)]
        case .artist(_, let name), .genre(let name): [name, "\(albums(hit))"]
        }
    }

    private static func values(_ hit: SearchHit, _ results: SearchResults) -> [String] {
        switch hit {
        case .artist, .genre: return []
        case .album, .track:
            let values = results.values[hit.id] ?? []
            return results.fields.indices.map { index in
                guard index < values.count, let value = values[index] else { return "" }
                return number(results.fields[index], value)
            }
        }
    }

    /// Measured values are more precise here than on the page, because they may be used in calculations.
    private static func number(_ field: SearchField, _ value: Double) -> String {
        let text =
            switch field {
            case .bpm, .dynamics, .range, .il, .peak, .attenuation, .bass, .brightness, .hardness, .busyness:
                MeasuredValue.text(value, decimals: 2...2)
            default: HitValues.text(field, value)
            }
        // A spreadsheet does not read a number with a space in it.
        return text.replacing(MeasuredValue.thousands, with: "")
    }

    /// A tag can hold tabs and line breaks, which would move the rest of the table.
    private static func cell(_ text: String) -> String {
        text.split { $0.isNewline || $0 == "\t" || $0.unicodeScalars.allSatisfy { $0.properties.generalCategory == .control } }
            .joined(separator: " ")
    }
}

/// "Copy top [100] results", or all of them. The number is kept between searches.
struct CopyResults: View {
    let session: AppSession
    /// Nil unless the user is changing it.
    @ViewState private var typed: String?
    @ViewState private var hasCopied = false

    var body: some View {
        HStack(spacing: 6) {
            Text("Copy top")
            TextField("Number of results", text: Binding { typed ?? String(session.copiedResults) } set: { new in
                // Counts at once, because a click on the button does not end the typing.
                let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(4))
                typed = digits
                if let count = Int(digits), count > 0 { session.copiedResults = count }
            })
            .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 52)
            .onSubmit { session.copyResults() }
            Text("results")
            Button(action: session.copyResults) {
                Label(hasCopied ? "Copied" : "Copy", systemImage: hasCopied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16)
            }
            .labelStyle(.iconOnly).help("Copy").disabled(!session.canCopyResults)
            Button("Copy All") { Task { await session.copyAllResults() } }
                .disabled(!session.canCopyResults || session.isCopyingAll)
        }
        .font(.callout).fixedSize()
        .onChange(of: session.copies) { hasCopied = true }
        .task(id: session.copies) {
            guard hasCopied else { return }
            typed = nil
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            hasCopied = false
        }
    }
}
