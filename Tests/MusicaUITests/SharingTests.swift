import MusicaNetwork
import Testing

@testable import MusicaUI

struct SharingTests {
    @Test("SRV-002, SRV-003: Settings tells who can find Musica")
    func explanation() {
        var state = SharingState()
        #expect(SharingSettings.explanation(state).contains("cannot recognise this network"))
        state.isPossible = true
        #expect(SharingSettings.explanation(state).contains("asks you the first time"))
        state.hasFailed = true
        #expect(SharingSettings.explanation(state).contains("could not be started"))
        #expect(SharingSettings.remembered(1).hasSuffix("1 device"))
        #expect(SharingSettings.remembered(2).hasSuffix("2 devices"))
    }

    @MainActor
    @Test("SRV-003: the question names the device")
    func question() {
        let alert = SharingPrompt.alert(DeviceQuestion(id: "x", name: "iphone"))
        #expect(alert.messageText == "“iphone” is trying to connect")
        #expect(alert.buttons.map(\.title) == ["Allow", "Don’t Allow"])
    }
}
