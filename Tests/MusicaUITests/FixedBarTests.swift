import AppKit
import SwiftUI
import Testing

@testable import MusicaUI

@MainActor
struct FixedBarTests {
    private final class Found { var frame = CGRect.zero }

    @Test("UI-037: the bar stays at the bottom, however little the page contains", arguments: [false, true])
    func bottom(scrolls: Bool) async {
        let found = Found()
        let page = Group {
            if scrolls {
                ScrollView { Color.clear.frame(width: 50, height: 5000) }
            } else {
                Text("No albums")
            }
        }
            .fixedBar {
                Color.clear.frame(height: 40)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        found.frame = $0
                    }
            }
        let view = NSHostingView(rootView: page.frame(width: 400, height: 600))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        for _ in 0..<100 where found.frame == .zero {
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(found.frame == CGRect(x: 0, y: 560, width: 400, height: 40))
    }
}
