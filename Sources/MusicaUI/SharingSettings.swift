import MusicaNetwork
import Observation
import SwiftUI

/// Whether WiiM devices can browse the library (SRV-002, SRV-003).
@MainActor
@Observable
final class SharingModel {
    private(set) var state: SharingState
    @ObservationIgnored private let server: any LibrarySharing

    init(server: any LibrarySharing) {
        self.server = server
        state = server.state
        let changes = server.changes()
        Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                if state != self.server.state { state = self.server.state }
            }
        }
    }

    func setOn(_ isOn: Bool) {
        server.setOn(isOn)
        state = server.state
    }
}

/// Part of the WiiM settings. One switch, because Musica already knows the devices.
struct SharingSettings: View {
    let sharing: SharingModel

    var body: some View {
        let state = sharing.state
        Toggle(
            "Let WiiM browse the library on this network",
            isOn: Binding { state.isOn } set: { sharing.setOn($0) })
            .disabled(!state.isPossible)
        Text(Self.explanation(state)).font(.caption).foregroundStyle(.secondary)
    }

    static func explanation(_ state: SharingState) -> String {
        if !state.isPossible {
            "Musica cannot recognise this network, so it does not share anything here."
        } else if state.hasFailed {
            "Sharing could not be started. Turn it off and on to try again."
        } else {
            "Musica appears under Home Music Share in the WiiM Home app. Only WiiM devices can find it."
        }
    }
}
