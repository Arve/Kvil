import MusicaNetwork
import MusicaPlayback
import Observation
import SwiftUI

/// What Settings shows about sharing the library (SRV-002, SRV-003).
@MainActor
@Observable
final class SharingModel {
    private(set) var state: SharingState
    @ObservationIgnored private let server: any LibrarySharing

    /// - Parameter player: Knows the WiiM devices, which are suggested for approval.
    init(server: any LibrarySharing, player: Player) {
        self.server = server
        state = server.state
        let changes = server.changes()
        Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                if state != self.server.state { state = self.server.state }
            }
        }
        // Again when sharing is turned on, because players are found only by asking them.
        let known = Observations { [weak self, player] in
            (self?.state.isOn == true, player.networkOutputs.map(\.id))
        }
        Task {
            for await (isOn, _) in known where isOn {
                await server.suggest(await player.rendererAddresses())
            }
        }
    }

    func setOn(_ isOn: Bool) {
        server.setOn(isOn)
        state = server.state
    }
    func approve(_ device: String, _ isApproved: Bool) {
        server.approve(device, isApproved)
        state = server.state
    }
}

struct SharingSettings: View {
    let sharing: SharingModel

    var body: some View {
        let state = sharing.state
        Section("Sharing") {
            Toggle("Share the library on this network", isOn: Binding { state.isOn } set: { sharing.setOn($0) })
                .disabled(state.place != .network)
            Text(Self.explanation(state)).font(.caption).foregroundStyle(.secondary)
            ForEach(state.devices) { device in
                Toggle(
                    isOn: Binding { device.isApproved } set: { sharing.approve(device.id, $0) }
                ) {
                    Text(device.name)
                    if let address = device.address, !device.name.contains(address) { Text(address) }
                }
            }
            if state.isOn {
                Text("Devices that look for a music server appear here. They get no answer until you allow them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    static func explanation(_ state: SharingState) -> String {
        switch state.place {
        case .none: "This Mac is not on a network."
        case .unidentified: "Musica cannot recognise this network, so it does not share anything here."
        case .network where state.hasFailed:
            "Sharing could not be started. Turn it off and on to try again."
        case .network where state.isOn:
            "Devices you allow below can find Musica on this network. On other networks it stays hidden."
        case .network: "Musica is hidden on this network."
        }
    }
}
