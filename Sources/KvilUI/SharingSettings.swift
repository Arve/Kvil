import AppKit
import KvilNetwork
import Observation
import SwiftUI

/// Whether other devices can browse the library (SRV-002, SRV-003).
@MainActor
@Observable
final class SharingModel {
    private(set) var state: SharingState
    @ObservationIgnored private let server: any LibrarySharing
    @ObservationIgnored private let prompt = SharingPrompt()

    init(server: any LibrarySharing) {
        self.server = server
        state = server.state
        let changes = server.changes()
        Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                refresh()
            }
        }
    }

    /// The window that questions are shown in.
    func attach(_ window: NSWindow?) {
        prompt.window = window
        ask()
    }
    private func refresh() {
        if state != server.state { state = server.state }
        ask()
    }
    private func ask() {
        prompt.show(state.question) { [weak self] device, isAllowed in
            guard let self else { return }
            server.answer(device, isAllowed: isAllowed)
            refresh()
        }
    }
    func forgetAnswers() {
        server.forgetAnswers()
        refresh()
    }

    func setOn(_ isOn: Bool) {
        server.setOn(isOn)
        refresh()
    }
}

/// Part of the WiiM settings. One switch, and no list of devices (D-069).
struct SharingSettings: View {
    let sharing: SharingModel

    var body: some View {
        let state = sharing.state
        Toggle(
            "Let WiiM browse the library on this network",
            isOn: Binding { state.isOn } set: { sharing.setOn($0) })
            .disabled(!state.isPossible)
        Text(Self.explanation(state)).font(.caption).foregroundStyle(.secondary)
        if state.answered > 0 {
            LabeledContent(Self.remembered(state.answered)) {
                Button("Ask Again") { sharing.forgetAnswers() }
            }
        }
    }

    static func remembered(_ count: Int) -> String {
        String(localized: "Kvil remembers your answer for \(LibraryText.count(count, "device", "devices"))")
    }

    static func explanation(_ state: SharingState) -> String {
        if !state.isPossible {
            String(localized: "Kvil cannot recognise this network, so it does not share anything here.")
        } else if state.hasFailed {
            String(localized: "Sharing could not be started. Turn it off and on to try again.")
        } else {
            String(localized: """
            Kvil appears under Home Music Share in the WiiM Home app. Kvil asks you the first time \
            a WiiM, a phone or another device wants to browse.
            """)
        }
    }
}
