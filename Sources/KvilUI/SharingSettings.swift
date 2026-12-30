import AppKit
import KvilNetwork
import Observation
import SwiftUI

/// Whether other devices can browse the library (SRV-001 to SRV-003).
@MainActor
@Observable
final class SharingModel {
    private(set) var state: SharingState
    @ObservationIgnored private let server: any LibrarySharing
    @ObservationIgnored private let prompt: SharingPrompt
    @ObservationIgnored private let defaults: UserDefaults?
    /// Those that are open, also when minimized or covered.
    @ObservationIgnored private var windows: [WindowKind: NSWindow] = [:]
    private static let key = "sharesWithoutWindow"
    /// SRV-001. Off by default.
    var keepsSharing: Bool {
        didSet {
            defaults?.set(keepsSharing, forKey: Self.key)
            pauseOrResume()
            if keepsSharing, !oldValue { Task { await checkNotices() } }
        }
    }
    /// The user has refused notifications, and may miss a question.
    private(set) var hasNoNotices = false
    @ObservationIgnored private var hasAsked = false
    enum WindowKind { case main, settings }

    /// Without `defaults`, nothing is kept between launches.
    init(server: any LibrarySharing, defaults: UserDefaults? = nil, prompt: SharingPrompt = SharingPrompt()) {
        self.server = server
        self.defaults = defaults
        self.prompt = prompt
        keepsSharing = defaults?.bool(forKey: Self.key) == true
        state = server.state
        pauseOrResume()
        let changes = server.changes()
        Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                refresh()
            }
        }
    }

    /// Called when a window opens, and with nil when it closes. Questions are shown in the main window
    /// if it is open.
    func attach(_ window: NSWindow?, as kind: WindowKind = .main) {
        windows[kind] = window
        prompt.window = windows[.main] ?? windows[.settings]
        pauseOrResume()
        ask()
        // The user may come back from System Settings.
        if window != nil { Task { await checkNotices() } }
    }
    /// Asks whenever the setting is on and macOS has not asked yet, because the setting can be older
    /// than the permission. Once each time Kvil runs, in case the user does not answer.
    private func checkNotices() async {
        guard let notices = prompt.notices else { return }
        if keepsSharing, !hasAsked, await notices.permission() == .notAsked, !hasAsked {
            hasAsked = true
            await notices.askForPermission()
        }
        let isRefused = await notices.permission() == .refused
        if hasNoNotices != isRefused { hasNoNotices = isRefused }
    }
    private func pauseOrResume() { server.setPaused(windows.isEmpty && !keepsSharing) }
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
        if state.isOn {
            @Bindable var sharing = sharing
            Toggle("Keep sharing when all windows are closed", isOn: $sharing.keepsSharing)
            Text("Otherwise sharing stops with the last window, and so does music that was started from the WiiM Home app.")
                .font(.caption).foregroundStyle(.secondary)
            if sharing.keepsSharing, sharing.hasNoNotices {
                Text("Kvil may not show notifications, so you can miss a question about a new device. You can change this under Notifications in System Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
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
            String(localized: "Sharing is not working right now. Kvil keeps trying.")
        } else {
            String(localized: """
            Kvil appears under Home Music Share in the WiiM Home app. Kvil asks you the first time \
            a WiiM, a phone or another device wants to browse.
            """)
        }
    }
}
