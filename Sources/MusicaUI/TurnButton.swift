import SwiftUI

/// Turns the record over. Shown only while playback waits for it (VIN-010).
struct TurnButton: View {
    let turn: () -> Void

    var body: some View {
        Button(action: turn) {
            TurnSymbol().fill(.white).frame(width: 60, height: 60).padding(8)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel("Turn the Record Over")
    }
}

/// A record seen from the side, with arrows that go around it.
struct TurnSymbol: Shape {
    func path(in rect: CGRect) -> Path {
        func disc(_ width: Double) -> Path {
            Path(ellipseIn: CGRect(x: -width / 2, y: -width * 0.17, width: width, height: width * 0.34))
        }
        var record = disc(78).subtracting(disc(9))
        for (width, line) in [(62.0, 2.2), (46, 2.2), (30, 3)] {
            record = record.subtracting(disc(width).strokedPath(.init(lineWidth: line)))
        }
        record = record.applying(CGAffineTransform(rotationAngle: -14 * .pi / 180))

        let line = Path {
            $0.addArc(
                center: .zero, radius: 44, startAngle: .degrees(-150), endAngle: .degrees(-46),
                clockwise: false)
        }
        let head = Path {
            $0.addLines([CGPoint(x: 34, y: -5), CGPoint(x: 54, y: -5), CGPoint(x: 44, y: 11)])
            $0.closeSubpath()
        }
        let arrow = line.strokedPath(.init(lineWidth: 5, lineCap: .round))
            .union(head.applying(CGAffineTransform(rotationAngle: -40 * .pi / 180)))

        var symbol = record
        symbol.addPath(arrow)
        symbol.addPath(arrow.applying(CGAffineTransform(rotationAngle: .pi)))
        let unit = min(rect.width, rect.height) / 100
        return symbol.applying(
            CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: unit, y: unit))
    }
}
