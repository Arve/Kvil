import KvilPlayback
import SwiftUI

/// The settings in their own window, which counts as an open window for sharing (SRV-001).
public struct SettingsWindow: View {
    private let session: AppSession
    public init(session: AppSession) { self.session = session }

    public var body: some View {
        SettingsView(session: session).background(WindowReader { session.attachSettings($0) })
    }
}

struct SettingsView: View {
    let session: AppSession

    var body: some View {
        @Bindable var model = session.model
        @Bindable var session = session
        Form {
            Section("Playback") {
                Toggle(
                    "Allow seeking within tracks",
                    isOn: Binding { session.player.allowsSeeking } set: {
                        session.player.setAllowsSeeking($0)
                    })
                Text("When off, the position slider shows where you are but cannot be moved.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(
                    "Pause until I turn the record over",
                    isOn: Binding { session.player.pausesBetweenSides } set: {
                        session.player.setPausesBetweenSides($0)
                    })
                Text("Stops at the end of each side of a record. Press the button beside the record, or Play, to hear the next side.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(
                    "Keep the display on while Now Playing is in full screen",
                    isOn: $session.keepsDisplayAwake)
            }
            NetworkSettings(player: session.player, sharing: session.sharing)
            NormalizationSettings(player: session.player)
            Section("Appearance") {
                Picker("Appearance", selection: $session.appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Picture in the Full Window Player", selection: $session.picture) {
                    ForEach(PlayerPicture.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            if let language = AppLanguage.main { LanguageSettings(language: language) }
            AlbumArtSettings(finder: session.artFinder)
            Section("Browsing") {
                Toggle("Hide lossy music", isOn: $model.filter.hidesLossy)
                Toggle("Hide singles", isOn: $model.filter.hidesSingles)
            }
        }
        .formStyle(.grouped)
        // Scrolls, because everything at once is taller than the screen of a small Mac.
        .frame(width: 440)
        .frame(minHeight: 640, idealHeight: 720, maxHeight: .infinity)
    }
}

/// UI-041
private struct LanguageSettings: View {
    let language: AppLanguage
    @ViewState private var chosen: String?

    init(language: AppLanguage) {
        self.language = language
        _chosen = ViewState(wrappedValue: language.chosen)
    }

    var body: some View {
        Section("Language") {
            Picker("Language", selection: Binding { chosen } set: { new in
                language.choose(new)
                chosen = new
            }) {
                Text("System").tag(String?.none)
                ForEach(language.available.sorted(), id: \.self) { code in
                    Text(verbatim: AppLanguage.name(code)).tag(String?.some(code))
                }
            }
            Text("Applies the next time Kvil opens.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// WIIM-013
private struct NetworkSettings: View {
    let player: Player
    let sharing: SharingModel?

    var body: some View {
        if player.isNetworkBlocked {
            Section("WiiM") {
                Text("macOS does not let Kvil look for devices on your network.")
                Button("Open Privacy Settings…") { NetworkPermission.openSettings() }
            }
        } else if !player.networkOutputs.isEmpty || player.deviceSearch != .automatic {
            Section("WiiM") {
                if player.deviceSearch == .waiting {
                    Text("Kvil does not know this network, so it is not looking for devices.")
                    Button("Look for Devices") { player.scanForDevices() }
                } else if player.networkOutputs.isEmpty {
                    Text("No WiiM has been found on this network yet.")
                }
                if player.deviceSearch != .automatic {
                    Text("Once you choose a WiiM here, Kvil remembers this network.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(player.networkOutputs) { output in
                    MaximumVolumePicker(player: player, output: output)
                }
                if !player.networkOutputs.isEmpty {
                    Text("Kvil never turns the device up beyond this. Volume normalization does not apply to a WiiM.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let sharing { SharingSettings(sharing: sharing) }
                }
            }
        }
    }
}

/// WIIM-013
struct MaximumVolumePicker: View {
    let player: Player
    let output: AudioOutput

    var body: some View {
        let maximum = Self.percent(player.maximumVolume(of: output.id))
        Picker(
            "Maximum volume of \(output.name)",
            selection: Binding { maximum } set: {
                player.setMaximumVolume(Double($0) / 100, of: output.id)
            }
        ) {
            ForEach(Self.choices(with: maximum), id: \.self) { Text("\($0) %").tag($0) }
        }
    }

    static func percent(_ volume: Double) -> Int { Int((volume * 100).rounded()) }

    /// A limit from before the choices were fixed stays until the user picks another.
    static func choices(with current: Int) -> [Int] {
        Set([100, 80, 60, 50, 40, 30, 20, 10] + [current]).sorted(by: >)
    }
}

/// Section 8. Albums keep the differences between their own tracks.
private struct NormalizationSettings: View {
    let player: Player
    @ViewState private var isCustom = false

    private static let apple = -16.0
    private static let streaming = -14.0

    var body: some View {
        Section("Volume normalization") {
            Picker("Mode", selection: value(\.mode)) {
                Text("Off").tag(Normalization.Mode.off)
                Text("Prevent DAC Clipping").tag(Normalization.Mode.preventClipping)
                Text("Integrated Loudness").tag(Normalization.Mode.integratedLoudness)
            }
            Text(explanation).font(.caption).foregroundStyle(.secondary)
            if player.normalization.mode == .integratedLoudness {
                Picker("Target", selection: target) {
                    Text("−16 LUFS (similar to Apple Music)").tag(Self.apple as Double?)
                    Text("−14 LUFS (Spotify and YouTube)").tag(Self.streaming as Double?)
                    Text("Other").tag(nil as Double?)
                }
                if target.wrappedValue == nil {
                    Stepper(value: value(\.target), in: Normalization.targets, step: 1) {
                        Text("\(Int(player.normalization.target)) LUFS")
                    }
                }
            }
            Picker("Inter-sample over protection", selection: value(\.protection)) {
                ForEach(Normalization.protections, id: \.self) { Text("\(Int($0)) dB").tag($0) }
            }
            .disabled(player.normalization.mode == .off)
        }
    }

    private var explanation: String {
        switch player.normalization.mode {
        case .off: String(localized: "Music plays at its own level.")
        case .preventClipping:
            String(localized: "Turns an album down only if its peaks could overload the converter in your DAC.")
        case .integratedLoudness:
            String(localized: "Turns louder albums down to the target. Quieter albums are never turned up.")
        }
    }

    private func value<T>(_ path: WritableKeyPath<Normalization, T>) -> Binding<T> {
        Binding { player.normalization[keyPath: path] } set: {
            var new = player.normalization
            new[keyPath: path] = $0
            player.setNormalization(new)
        }
    }

    private var target: Binding<Double?> {
        Binding {
            let target = player.normalization.target
            return !isCustom && [Self.apple, Self.streaming].contains(target) ? target : nil
        } set: { new in
            isCustom = new == nil
            if let new { value(\.target).wrappedValue = new }
        }
    }
}
