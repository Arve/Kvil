import MusicaNetwork
import Testing

@testable import MusicaUI

struct SharingTests {
    @Test("SRV-002, SRV-003: Settings tells who can find Musica")
    func explanation() {
        var state = SharingState()
        #expect(SharingSettings.explanation(state).contains("cannot recognise this network"))
        state.isPossible = true
        #expect(SharingSettings.explanation(state).contains("Only WiiM devices"))
        state.hasFailed = true
        #expect(SharingSettings.explanation(state).contains("could not be started"))
    }
}
