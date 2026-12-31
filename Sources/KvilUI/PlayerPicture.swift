import SwiftUI

/// The large picture in the full window player (VIN-013), in the order of its button.
enum PlayerPicture: String, CaseIterable {
    case art, vinyl, synthwave

    var next: Self {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
    var title: String {
        switch self {
        case .art: String(localized: "Album Art")
        case .vinyl: String(localized: "Vinyl")
        case .synthwave: String(localized: "Synthwave")
        }
    }
    var symbol: String {
        switch self {
        case .art: "photo"
        case .vinyl: "opticaldisc"
        case .synthwave: "mountain.2"
        }
    }
    /// What a button that leads to it is called.
    var action: String {
        switch self {
        case .art: String(localized: "Show Album Art")
        case .vinyl: String(localized: "Show Vinyl")
        case .synthwave: String(localized: "Show Synthwave")
        }
    }
    var help: String {
        switch self {
        case .art: String(localized: "Show the album art")
        case .vinyl: String(localized: "Show the vinyl record")
        case .synthwave: String(localized: "Show the synthwave landscape")
        }
    }
}

/// A button for the next picture, and a small one beside it to choose any of them.
struct PictureButtons: View {
    let session: AppSession

    var body: some View {
        let next = session.nextPicture
        HStack(spacing: 4) {
            Button(next.action, systemImage: next.symbol) { session.picture = next }
                .help(next.help)
            Menu {
                PictureChoices(session: session)
            } label: {
                Label("Choose Picture", systemImage: "chevron.up.chevron.down")
            }
            .menuIndicator(.hidden).fixedSize()
            .controlSize(.small)
            .help("Choose the picture")
        }
    }
}

struct PictureChoices: View {
    let session: AppSession

    var body: some View {
        Picker("Choose Picture", selection: Binding { session.shownPicture } set: { session.picture = $0 }) {
            ForEach(PlayerPicture.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline).labelsHidden()
    }
}
