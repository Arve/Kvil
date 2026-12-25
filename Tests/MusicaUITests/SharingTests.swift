import MusicaNetwork
import Testing

@testable import MusicaUI

struct SharingTests {
    @Test("SRV-002: Settings tells whether Musica can be found here")
    func explanation() {
        var state = SharingState()
        #expect(SharingSettings.explanation(state) == "This Mac is not on a network.")
        state.place = .unidentified
        #expect(SharingSettings.explanation(state).contains("does not share"))
        state.place = .network
        #expect(SharingSettings.explanation(state) == "Musica is hidden on this network.")
        state.isOn = true
        #expect(SharingSettings.explanation(state).contains("Devices you allow"))
        state.hasFailed = true
        #expect(SharingSettings.explanation(state).contains("could not be started"))
    }
}
