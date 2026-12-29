import AppKit
import SwiftUI

/// Turns the record over. Shown only while playback waits for it (VIN-010).
struct TurnButton: View {
    let turn: () -> Void

    var body: some View {
        Button(action: turn) {
            Image(nsImage: TurnSymbol.image).resizable().scaledToFit()
                .foregroundStyle(.white.opacity(0.8)).frame(width: 60, height: 60).padding(8)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel("Turn the Record Over").help("Turn the Record Over")
    }
}

/// `Resources/turn-record.svg`: a record seen from the side, with arrows that go around it.
enum TurnSymbol {
    static let name = "turn-record"
    @MainActor static let image = load(Bundle.main.url(forResource: name, withExtension: "svg"))
        ?? NSImage(systemSymbolName: "arrow.trianglehead.2.clockwise", accessibilityDescription: nil)
        ?? NSImage()

    static func load(_ url: URL?) -> NSImage? {
        guard let url, let image = NSImage(contentsOf: url), image.isValid else { return nil }
        image.isTemplate = true
        return image
    }
}
