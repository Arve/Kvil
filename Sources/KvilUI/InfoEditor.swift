import Foundation
import KvilLibrary
import Observation

/// The state of the Edit Info sheet for one or more tracks (META-002, META-018).
@MainActor
@Observable
final class InfoEditor: Identifiable {
    enum Shared: Equatable {
        case same(String?)
        case several
    }

    struct Field: Identifiable {
        let id: CorrectableField
        /// What the tags say, and what is in use now.
        let tag: Shared
        let current: Shared
        fileprivate(set) var change: Correction?
        fileprivate let isCorrected: Bool

        /// The value after saving.
        var result: Shared {
            switch change {
            case .value(let text): .same(text)
            case .unknown: .same(nil)
            case .original: tag
            case nil: current
            }
        }
        var text: String {
            if case .same(let text?) = result { return text }
            return ""
        }
        var isValid: Bool {
            if case .value(let text) = change { return id.accepts(text) }
            return true
        }
        /// The value in use differs from the tag, or would after saving.
        var canReset: Bool {
            change == .original ? false : change != nil || isCorrected
        }
        var canClear: Bool { result != .same(nil) }
        var placeholder: String {
            result == .several ? String(localized: "Several values") : String(localized: "Unknown")
        }

        /// What the tag says, if something else is in use.
        var note: String? {
            guard isValid else {
                return id == .releaseYear || id == .originalYear
                    ? String(localized: "Use a year with four digits") : String(localized: "Use a whole number above zero")
            }
            guard change != .original, change != nil || isCorrected else { return nil }
            return switch tag {
            case .same(let text?): String(localized: "Tag: \(text)")
            case .same(nil): String(localized: "No tag")
            case .several: String(localized: "Tags: several values")
            }
        }
    }

    /// The tempo is not a tag, so it is kept apart from the fields (META-032).
    struct Tempo {
        let stored: TrackTempo
        var text: String

        init(_ stored: TrackTempo) {
            self.stored = stored
            text = stored.chosen.map(Self.text) ?? ""
        }

        static func text(_ tempo: Double) -> String { MeasuredValue.text(tempo, decimals: 0...1) }

        /// Nil for the measured tempo.
        var result: Double? {
            let text = trimmed.replacing(",", with: ".")
            // Also refuses what Swift reads as a number, but people do not write, such as `1e2` and `nan`.
            guard text.count <= 8, text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
                let tempo = Double(text), TrackTempo.allowed.contains(tempo)
            else { return nil }
            return tempo
        }
        private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var isValid: Bool { trimmed.isEmpty || result != nil }
        var isChanged: Bool { text != (stored.chosen.map(Self.text) ?? "") }
        /// The measured one is among them, because it can be chosen again. Half and double are always offered,
        /// also when the track was analysed before the others were stored.
        var choices: [Double] {
            guard let measured = stored.measured else { return stored.likely.sorted() }
            let others = stored.likely.isEmpty ? [measured / 2, measured * 2] : stored.likely
            return (others.filter(TrackTempo.allowed.contains) + [measured]).sorted()
        }
        var note: String? {
            guard isValid else { return String(localized: "Use a number from 20 to 400") }
            guard !trimmed.isEmpty, let measured = stored.measured else { return nil }
            return String(localized: "Measured: \(Self.text(measured))")
        }
    }

    var tempo: Tempo?
    let tracks: [Int64]
    let title: String
    private(set) var fields: [Field]
    private var resetsAll = false
    private let isAnyCorrected: Bool

    init?(_ details: [TrackDetails], tempo: TrackTempo? = nil) {
        guard let first = details.first else { return nil }
        self.tempo = details.count == 1 ? tempo.map(Tempo.init) : nil
        tracks = details.map(\.id)
        isAnyCorrected = details.contains { !$0.corrections.isEmpty }
        title =
            details.count > 1
            ? LibraryText.count(details.count, "track", "tracks")
            : first.value(.title) ?? (first.path as NSString).lastPathComponent
        // One title or number for several tracks is never what is meant.
        let own: Set<CorrectableField> = [.title, .trackNumber]
        fields = CorrectableField.allCases.filter { details.count == 1 || !own.contains($0) }.map { field in
            func shared(_ value: (TrackDetails) -> String?) -> Shared {
                let values = Set(details.map(value))
                return values.count == 1 ? .same(values.first!) : .several
            }
            return Field(
                id: field, tag: shared { $0.tags[field] }, current: shared { $0.value(field) },
                isCorrected: details.contains { $0.corrections[field] != nil })
        }
    }

    func field(_ id: CorrectableField) -> Field? { fields.first { $0.id == id } }

    /// Empty text means unknown, but leaving a field alone never does.
    func setText(_ text: String, _ id: CorrectableField) {
        change(id) { field in
            guard text != field.text else { return }
            let new: Correction = text.isEmpty ? .unknown : .value(text)
            let isCurrent = field.current == .same(text.isEmpty ? nil : text)
            field.change = isCurrent && !resetsAll ? nil : new
        }
    }

    func clear(_ id: CorrectableField) { change(id) { $0.change = .unknown } }
    func reset(_ id: CorrectableField) { change(id) { $0.change = .original } }

    /// Also resets the fields that are not shown for several tracks.
    func resetAll() {
        resetsAll = true
        for index in fields.indices { fields[index].change = .original }
    }

    var canResetAll: Bool { !resetsAll && isAnyCorrected || fields.contains(where: \.canReset) }
    var canSave: Bool {
        (!changes.isEmpty || tempo?.isChanged == true) && fields.allSatisfy(\.isValid) && tempo?.isValid != false
    }

    var changes: [CorrectableField: Correction] {
        var result: [CorrectableField: Correction] = [:]
        if resetsAll { for field in CorrectableField.allCases { result[field] = .original } }
        for field in fields { if let change = field.change { result[field.id] = change } }
        return result
    }

    private func change(_ id: CorrectableField, _ body: (inout Field) -> Void) {
        guard let index = fields.firstIndex(where: { $0.id == id }) else { return }
        body(&fields[index])
    }

    static func label(_ field: CorrectableField) -> String {
        switch field {
        case .title: String(localized: "Title")
        case .artist: String(localized: "Artist")
        case .album: String(localized: "Album")
        case .albumArtist: String(localized: "Album artist")
        case .genre: String(localized: "Genre")
        case .releaseYear: String(localized: "Release year")
        case .originalYear: String(localized: "Original year")
        case .trackNumber: String(localized: "Track number")
        case .discNumber: String(localized: "Disc number")
        }
    }
}
