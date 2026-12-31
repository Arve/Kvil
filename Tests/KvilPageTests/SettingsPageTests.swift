import AppKit
import KvilLibrary
import KvilNetwork
import SwiftUI
import Testing

@testable import KvilPlayback
@testable import KvilUI

@MainActor
@Suite("Settings and outputs", .onePageAtATime)
struct SettingsPageTests {
    nonisolated private static let wiim = AudioOutput(id: WiiMFinder.prefix + "1", name: "Kitchen")

    private func player(_ rig: Rig, _ network: PretendNetwork) -> Player {
        Player(
            sink: rig.output.sink(), devices: rig.devices,
            defaults: UserDefaults(suiteName: "kvil-test-\(rig.folder.lastPathComponent)")!, network: network)
    }
    private func forget(_ rig: Rig) {
        UserDefaults.standard.removePersistentDomain(forName: "kvil-test-\(rig.folder.lastPathComponent)")
    }
    private func session(_ rig: Rig, _ player: Player, _ sharing: PretendSharing? = nil) -> AppSession {
        AppSession(
            model: rig.model, player: player, media: SilentMedia(), sleep: SleepGuard(),
            sharing: sharing.map { SharingModel(server: $0) })
    }
    private func settings(_ session: AppSession) -> Screen {
        Screen(SettingsView(session: session), width: 460, height: 2_400)
    }

    /// The switch on the line of a text.
    private func flip(_ text: String, on screen: Screen) async throws {
        await screen.waitFor(text)
        let elements = screen.elements
        let start = try #require(elements.firstIndex { $0.value == text || $0.label == text })
        let toggle = try #require(elements[start...].first { $0.role == "AXCheckBox" })
        _ = toggle.object.accessibilityPerformPress?()
    }

    @Test("PLAY-007, VIN-010, AUD-012, LIB-010, LIB-011, SEC-003: every switch changes its own setting")
    func switches() async throws {
        let rig = try Rig()
        let session = session(rig, rig.player)
        let screen = settings(session)
        let settings: [(String, @MainActor () -> Bool)] = [
            ("Allow seeking within tracks", { rig.player.allowsSeeking }),
            ("Pause until I turn the record over", { rig.player.pausesBetweenSides }),
            ("Keep the display on while Now Playing is in full screen", { session.keepsDisplayAwake }),
            ("Allow searching online for missing album art", { session.artFinder.isAllowed }),
            ("Hide lossy music", { rig.model.filter.hidesLossy }),
            ("Hide singles", { rig.model.filter.hidesSingles }),
        ]
        for (index, setting) in settings.enumerated() {
            let before = settings.map { $0.1() }
            try await flip(setting.0, on: screen)
            #expect(await soon { setting.1() != before[index] }, "\(setting.0)")
            for (other, value) in before.enumerated() where other != index {
                #expect(settings[other].1() == value, "\(settings[other].0) changed with \(setting.0)")
            }
        }
    }

    @Test("Section 8: each way to normalize is explained, and other targets can be stepped to")
    func normalization() async throws {
        let rig = try Rig()
        let screen = settings(session(rig, rig.player))
        await screen.waitFor("Music plays at its own level.")
        rig.player.setNormalization(Normalization(mode: .preventClipping, protection: 0))
        await screen.waitFor("Turns an album down only if its peaks could overload the converter in your DAC.")
        #expect(!screen.shows("Target"))
        rig.player.setNormalization(Normalization(mode: .integratedLoudness, target: -16))
        await screen.waitFor("Turns louder albums down to the target. Quieter albums are never turned up.")
        await screen.waitFor("−16 LUFS (similar to Apple Music)")
        rig.player.setNormalization(Normalization(mode: .integratedLoudness, target: -14))
        await screen.waitFor("−14 LUFS (Spotify and YouTube)")
        rig.player.setNormalization(Normalization(mode: .integratedLoudness, target: -20))
        await screen.waitFor("Other")
        await screen.waitFor("-20 LUFS")
    }

    @Test("VIN-013: the picture in the full window player is shown in Settings, and follows the choice")
    func picture() async throws {
        let rig = try Rig()
        let session = session(rig, rig.player)
        let screen = settings(session)
        await screen.waitFor("Picture in the Full Window Player")
        for picture in PlayerPicture.allCases {
            session.picture = picture
            #expect(await soon {
                screen.elements.contains { $0.role == "AXPopUpButton" && $0.value == picture.title }
            }, "\(picture)")
        }
    }

    @Test("UI-031: the appearance is chosen, and has a macOS counterpart")
    func appearance() async throws {
        let rig = try Rig()
        let session = session(rig, rig.player)
        let screen = settings(session)
        await screen.waitFor("Appearance")
        #expect(Appearance.system.native == nil)
        #expect(Appearance.light.native?.name == .aqua)
        #expect(Appearance.dark.native?.name == .darkAqua)
        #expect(Appearance.allCases.allSatisfy { screen.shows($0.title) })
    }

    @Test("WIIM-013, WIIM-030: what Kvil says about WiiM on known, unknown and blocked networks")
    func network() async throws {
        let rig = try Rig()
        defer { forget(rig) }
        let network = PretendNetwork()
        let player = player(rig, network)
        let screen = settings(session(rig, player, PretendSharing(SharingState())))
        await screen.waitFor("Playback")
        #expect(!screen.shows("WiiM"))
        network.set { $0.search = .waiting }
        await screen.waitFor("Kvil does not know this network, so it is not looking for devices.")
        try await screen.press("Look for Devices")
        #expect(network.state.withLock { $0.scans } == 1)
        await screen.waitFor("No WiiM has been found on this network yet.")
        await screen.waitFor("Once you choose a WiiM here, Kvil remembers this network.")
        network.set { $0.outputs = [Self.wiim] }
        await screen.waitFor("Maximum volume of Kitchen")
        await screen.waitFor("Kvil never turns the device up beyond this.")
        player.setMaximumVolume(0.4, of: Self.wiim.id)
        await settings(session(rig, player)).waitFor("40 %")
        network.set { $0.isBlocked = true }
        await screen.waitFor("macOS does not let Kvil look for devices on your network.")
        #expect(screen.buttons("Open Privacy Settings…").count == 1)
    }

    @Test("SRV-002, SRV-003: sharing is turned on here, and answers can be asked for again")
    func sharing() async throws {
        let rig = try Rig()
        defer { forget(rig) }
        var state = SharingState()
        (state.isPossible, state.answered) = (true, 2)
        let server = PretendSharing(state)
        let player = player(rig, PretendNetwork { $0.outputs = [Self.wiim] })
        let session = session(rig, player, server)
        let screen = settings(session)
        await screen.waitFor("Kvil remembers your answer for 2 devices")
        try await flip("Let WiiM browse the library on this network", on: screen)
        #expect(await soon { server.state.isOn && session.sharing?.state.isOn == true })
        try await screen.press("Ask Again")
        #expect(server.state.answered == 0)
        await screen.waitUntilGone("Kvil remembers your answer")
        server.set { $0.hasFailed = true }
        await screen.waitFor("Sharing is not working right now. Kvil keeps trying.")
        // Without a window, a question waits, and nothing is answered for the user.
        server.set { $0.question = DeviceQuestion(id: "x", name: "phone") }
        #expect(await soon { session.sharing?.state.question != nil })
        #expect(server.state.answered == 0)
        server.set { $0.question = nil }
        #expect(await soon { session.sharing?.state.question == nil })
    }

    @Test("SRV-001: sharing stops with the last window, unless the user has chosen to keep it")
    func sharingWithoutWindow() async throws {
        let rig = try Rig()
        defer { forget(rig) }
        let name = "kvil-test-windows-\(rig.folder.lastPathComponent)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        var state = SharingState()
        state.isPossible = true
        let server = PretendSharing(state)
        let model = SharingModel(server: server, defaults: defaults)
        let session = AppSession(
            model: rig.model, player: player(rig, PretendNetwork { $0.outputs = [Self.wiim] }),
            media: SilentMedia(), sleep: SleepGuard(), sharing: model)
        func window() -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: -20_000, y: -20_000, width: 100, height: 100),
                styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        let (main, settingsWindow) = (window(), window())
        #expect(server.isPaused, "No window has opened yet")
        session.attach(main)
        #expect(!server.isPaused)
        session.attachSettings(settingsWindow)
        main.close()
        #expect(!server.isPaused, "Settings is still open")
        settingsWindow.close()
        #expect(server.isPaused)
        // macOS shows the same window again.
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: settingsWindow)
        #expect(!server.isPaused)

        let screen = settings(session)
        await screen.waitFor("Let WiiM browse the library on this network")
        #expect(!screen.shows("Keep sharing when all windows are closed"))
        try await flip("Let WiiM browse the library on this network", on: screen)
        try await flip("Keep sharing when all windows are closed", on: screen)
        #expect(await soon { model.keepsSharing })
        // It was never really on the screen, so closing it once more would not be reported.
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: settingsWindow)
        #expect(!server.isPaused)
        // It is remembered, and turning it off without a window stops sharing.
        let next = PretendSharing(state)
        #expect(SharingModel(server: next, defaults: defaults).keepsSharing && !next.isPaused)
        model.keepsSharing = false
        #expect(server.isPaused)
        #expect(!SharingModel(server: next, defaults: defaults).keepsSharing && next.isPaused)
    }

    @Test("SRV-001, SRV-003: without a window, a question makes the icon in the Dock bounce until it is gone")
    func questionWithoutWindow() async throws {
        var (started, stopped) = (0, [Int]())
        let prompt = SharingPrompt(startCalling: { started += 1; return started }, stopCalling: { stopped.append($0) })
        let server = PretendSharing(SharingState())
        let model = SharingModel(server: server, prompt: prompt)
        model.keepsSharing = true
        server.set { $0.question = DeviceQuestion(id: "a", name: "phone") }
        #expect(await soon { started == 1 })
        // News about something else does not call again.
        server.set { $0.answered = 3 }
        #expect(await soon { model.state.answered == 3 })
        #expect(started == 1 && stopped.isEmpty)
        server.set { $0.question = DeviceQuestion(id: "b", name: "tablet") }
        #expect(await soon { started == 2 && stopped == [1] })
        server.set { $0.question = nil }
        #expect(await soon { stopped == [1, 2] })
        #expect(started == 2)
    }

    @Test("SRV-003: a question that the user cannot see is told in a notification, until it is gone")
    func notices() async throws {
        var isInFront = true
        let notices = PretendNotices()
        let prompt = SharingPrompt(
            notices: notices, isInFront: { isInFront }, startCalling: { 1 }, stopCalling: { _ in })
        func ask(_ id: String?) {
            prompt.show(id.map { DeviceQuestion(id: $0, name: $0) }) { _, _ in Issue.record("Nobody answered") }
        }
        // Without a window, also when Kvil is in front. News about something else does not repeat it.
        ask("phone")
        ask("phone")
        #expect(notices.shown == ["“phone” is trying to connect"] && notices.removed == 0)
        ask("tablet")
        #expect(notices.shown.count == 2 && notices.removed == 1)
        ask(nil)
        #expect(notices.removed == 2)
        // With a window, only when another app is in front. The question itself is off the screen here.
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 500, height: 400),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        prompt.window = window
        ask("radio")
        #expect(notices.shown.count == 2)
        ask(nil)
        #expect(await soon { window.attachedSheet == nil })
        try await Task.sleep(for: .milliseconds(100))
        isInFront = false
        ask("speaker")
        #expect(notices.shown.last == "“speaker” is trying to connect")
        ask(nil)
        #expect(await soon { window.attachedSheet == nil })
    }

    @Test("SRV-001, SRV-003: Kvil asks to show notifications with the setting, and tells what a refusal means")
    func noticePermission() async throws {
        let rig = try Rig()
        defer { forget(rig) }
        var state = SharingState()
        (state.isPossible, state.isOn) = (true, true)
        let notices = PretendNotices()
        notices.answer = .refused
        let model = SharingModel(server: PretendSharing(state), prompt: SharingPrompt(notices: notices))
        let session = AppSession(
            model: rig.model, player: player(rig, PretendNetwork { $0.outputs = [Self.wiim] }),
            media: SilentMedia(), sleep: SleepGuard(), sharing: model)
        let screen = settings(session)
        let warning = "Kvil may not show notifications"
        await screen.waitFor("Keep sharing when all windows are closed")
        #expect(notices.asked == 0 && !screen.shows(warning))
        try await flip("Keep sharing when all windows are closed", on: screen)
        await screen.waitFor(warning)
        #expect(notices.asked == 1 && model.keepsSharing)
        // The user changes it in System Settings and comes back.
        notices.current = .allowed
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 100, height: 100),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        model.attach(window, as: .settings)
        await screen.waitUntilGone(warning)
        #expect(notices.asked == 1)
        model.keepsSharing = false
        try await Task.sleep(for: .milliseconds(50))
        #expect(notices.asked == 1)
    }

    @Test("SRV-003: Kvil also asks to show notifications if the setting was on already, but only once")
    func noticePermissionLater() async throws {
        let name = "kvil-test-notices-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        func window() -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: -20_000, y: -20_000, width: 100, height: 100),
                styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        func open(_ notices: PretendNotices) -> SharingModel {
            let model = SharingModel(
                server: PretendSharing(SharingState()), defaults: defaults, prompt: SharingPrompt(notices: notices))
            model.attach(window())
            return model
        }
        // Off: opening Kvil asks nothing.
        let quiet = PretendNotices()
        let first = open(quiet)
        try await Task.sleep(for: .milliseconds(100))
        #expect(quiet.asked == 0 && !first.keepsSharing)
        // On since before, and the user does not answer.
        defaults.set(true, forKey: "sharesWithoutWindow")
        let notices = PretendNotices()
        notices.answer = .notAsked
        let model = open(notices)
        #expect(await soon { notices.asked == 1 })
        model.attach(window())
        model.attach(window(), as: .settings)
        try await Task.sleep(for: .milliseconds(100))
        #expect(notices.asked == 1)
        // Already answered: nothing to ask.
        let answered = PretendNotices()
        answered.current = .refused
        let later = open(answered)
        #expect(await soon { later.hasNoNotices })
        #expect(answered.asked == 0)
    }

    @Test("AUD-006, AUD-009, WIIM-030: the output menu chooses outputs, and offers what each network allows")
    func outputs() async throws {
        let rig = try Rig()
        defer { forget(rig) }
        let network = PretendNetwork { $0.outputs = [Self.wiim]; $0.search = .waiting }
        let player = player(rig, network)
        func menu() -> MenuReader { MenuReader { OutputMenu(player: player) } }
        let title = try #require(menu().titles().first)
        #expect(await soon { menu().titles(menu().titles()[0]).contains("Kitchen") })
        for name in ["System Default", "Speakers", "Headphones", "Look for WiiM Devices on This Network"] {
            #expect(menu().titles(title).contains(name))
        }
        try menu().choose(title, "Match Sample Rate to Music")
        #expect(await soon { player.switchesSampleRate })
        try menu().choose(title, "Look for WiiM Devices on This Network")
        #expect(await soon { network.state.withLock { $0.scans } == 1 })
        network.set { $0.isBlocked = true }
        #expect(await soon { menu().titles(menu().titles()[0]).contains("Allow Kvil to Find WiiM Devices…") })
        player.selectOutput("headphones")
        #expect(menu().titles().first == "Headphones")
        player.selectOutput(Self.wiim.id)
        #expect(menu().titles().first == "Kitchen")
        #expect(!menu().isEnabled("Kitchen", "Match Sample Rate to Music"))
    }

    @Test("WIIM-015, WIIM-016, AUD-008: the bar tells whose volume it is, and what plays that is not Kvil's")
    func bar() async throws {
        let rig = try Rig()
        defer { forget(rig) }
        let network = PretendNetwork { $0.outputs = [Self.wiim] }
        let player = player(rig, network)
        let session = session(rig, player)
        let screen = Screen(PlaybackBar(session: session), height: 200)
        await screen.waitFor("Not playing")
        func volume() -> String { screen.elements.first { $0.role == "AXSlider" }?.value ?? "" }
        #expect(await soon { volume() == "1" })
        #expect(await soon { player.networkOutputs.count == 1 })
        player.selectOutput(Self.wiim.id)
        #expect(!player.isVolumeKnown)
        #expect(await soon { volume() == "0" })
        network.tell(.init(outputID: Self.wiim.id, volume: 0.3, other: .init(title: "Radio", artist: "Host")))
        #expect(await soon { volume().hasPrefix("0.3") })
        await screen.waitFor("Radio — Host")
        await screen.waitFor("Playing on Kitchen, not from Kvil")
        network.tell(.init(outputID: Self.wiim.id, volume: 0.3, other: .init(title: nil, artist: nil)))
        await screen.waitFor("Another source")
    }

    @Test("AUD-014, AUD-015: a notice is shown in the bar until it is dismissed")
    func notice() async throws {
        let shop = try await Shop()
        shop.rig.output.hold(at: 4_000)
        let screen = Screen(PlaybackBar(session: shop.session), height: 200)
        shop.rig.player.setNormalization(Normalization(mode: .preventClipping))
        await shop.session.play(try shop.album("Alpha"))
        await screen.waitFor("is not known yet")
        try await screen.press("Dismiss")
        #expect(shop.rig.player.notice == nil)
        await screen.waitUntilGone("is not known yet")
    }

    @Test("KEY-001, KEY-002: Space plays and pauses, letters choose in lists, and other keys are left alone")
    func keys() async throws {
        let shop = try await Shop()
        shop.rig.output.hold(at: 4_000)
        await shop.session.play(try shop.album("Alpha"), opensAlbum: false)
        #expect(await soon { shop.rig.player.state == .playing })
        let screen = shop.open(.artists)
        await screen.waitFor("Gamma")
        func press(_ key: String, _ flags: NSEvent.ModifierFlags = []) throws {
            NSApp.sendEvent(try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: screen.window.windowNumber,
                    context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)))
        }
        try press(" ")
        #expect(await soon { shop.rig.player.state == .paused })
        try press(" ", .command)
        #expect(shop.rig.player.state == .paused)
        try press("j")
        #expect(shop.session.browser.selectedGroup[.artists] == "Jan")
        #expect(await soon { !screen.buttons("Alpha, Jan").isEmpty })
    }
}
