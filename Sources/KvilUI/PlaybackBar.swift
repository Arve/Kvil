import KvilLibrary
import KvilPlayback
import SwiftUI

/// Floats over the content, which scrolls underneath (UI-028).
struct PlaybackBar: View {
    let session: AppSession
    private var player: Player { session.player }

    var body: some View {
        GlassEffectContainer {
            VStack(spacing: 8) {
                if player.notice != nil {
                    NoticeRow(player: player)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                }
                HStack(spacing: 14) {
                    TransportButtons(player: player).font(.title2)
                    nowPlaying
                    OutputMenu(player: player).labelStyle(.iconOnly)
                    VolumeSlider(player: player).frame(width: 110)
                    Button("Full Window Player", systemImage: "arrow.up.left.and.arrow.down.right") {
                        session.browser.isNowPlaying = true
                    }
                    .labelStyle(.iconOnly).help("Show the full window player")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .frame(height: 58)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .frame(maxWidth: 860)
        .padding(.horizontal, 20).padding(.bottom, 14).padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var nowPlaying: some View {
        if player.state == .stopped, let other = player.otherPlayback {
            VStack(alignment: .leading, spacing: 1) {
                Text(PlaybackText.title(other)).fontWeight(.semibold).lineLimit(1)
                Text("Playing on \(player.outputName), not from Kvil")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let entry = player.queue.current, let track = player.queue.currentTrack {
            HStack(spacing: 10) {
                Button { session.browser.showPlaying() } label: {
                    CoverView(entry.album, .grid, model: session.model).frame(width: 42)
                }
                .help("Show Now Playing").accessibilityLabel("Show Now Playing")
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).fontWeight(.semibold).lineLimit(1)
                    Text([track.artist ?? entry.album.artist, entry.album.title]
                        .compactMap { $0 }.joined(separator: " — "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    PositionSlider(player: player, isLarge: false)
                }
                // There is no line for the position if the length is unknown (UI-037).
                .frame(maxWidth: .infinity, alignment: .leading)
                if !player.queue.upcoming.isEmpty {
                    Menu("Next: \(player.queue.upcoming.count)", systemImage: "list.bullet") {
                        Section("Next") {
                            ForEach(player.queue.upcoming) { entry in Text(entry.album.title) }
                        }
                    }
                    .labelStyle(.iconOnly).menuStyle(.button).menuIndicator(.hidden).fixedSize()
                    .help("Albums waiting: \(player.queue.upcoming.count)")
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            Text("Not playing").foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }
}

struct NoticeRow: View {
    let player: Player
    var body: some View {
        if let notice = player.notice {
            HStack {
                Label(notice, systemImage: "exclamationmark.triangle")
                Spacer()
                Button("Dismiss") { player.dismissNotice() }
            }
        }
    }
}

/// For Now Playing and the page of the playing album (UI-027).
struct LargeControls: View {
    let player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PositionSlider(player: player, isLarge: true)
            // Always one row. In a small window it only gets tighter.
            ViewThatFits(in: .horizontal) {
                row(spacing: 26, gap: 28, volume: 130)
                row(spacing: 14, gap: 12, volume: 90)
            }
        }
    }

    /// The volume ends where the position slider ends.
    private func row(spacing: CGFloat, gap: CGFloat, volume: CGFloat) -> some View {
        HStack(spacing: 0) {
            TransportButtons(player: player, spacing: spacing).font(.system(size: 30)).buttonStyle(.plain)
                .fixedSize()
            Spacer(minLength: gap)
            VolumeSlider(player: player).frame(minWidth: volume, maxWidth: 200)
        }
    }
}

struct TransportButtons: View {
    let player: Player
    var spacing: CGFloat = 12

    var body: some View {
        HStack(spacing: spacing) {
            Button("Previous", systemImage: "backward.fill") { player.previous() }
                .help("Previous Track").disabled(player.queue.current == nil)
            // Both symbols keep their place, so the buttons beside them do not move.
            Button { player.togglePlay() } label: {
                ZStack {
                    Image(systemName: "pause.fill").opacity(player.state == .playing ? 1 : 0)
                    Image(systemName: "play.fill").opacity(player.state == .playing ? 0 : 1)
                }
                .contentShape(.rect)
            }
            .accessibilityLabel(player.state == .playing ? "Pause" : "Play")
            .help(player.state == .playing ? "Pause" : "Play")
            .disabled(!player.canPlay)
            Button("Next", systemImage: "forward.fill") { player.next() }
                .help("Next Track").disabled(player.queue.current == nil)
        }
        .labelStyle(.iconOnly)
    }
}

struct OutputMenu: View {
    let player: Player
    private var name: String {
        player.outputs.first { $0.id == player.outputID }?.name ?? String(localized: "No Output")
    }
    var body: some View {
        Menu {
            Picker("Output", selection: Binding { player.selectedOutputID } set: { player.selectOutput($0) }) {
                Text("System Default").tag(String?.none)
                ForEach(player.outputs) { Text($0.name).tag(String?.some($0.id)) }
            }
            .pickerStyle(.inline)
            if player.isNetworkBlocked {
                Button("Allow Kvil to Find WiiM Devices…") { NetworkPermission.openSettings() }
            } else if player.deviceSearch == .waiting {
                Button("Look for WiiM Devices on This Network") { player.scanForDevices() }
            }
            Toggle(
                "Match Sample Rate to Music",
                isOn: Binding { player.switchesSampleRate } set: { player.setSwitchesSampleRate($0) })
                .disabled(player.isOnNetwork)
        } label: {
            Label(name, systemImage: "hifispeaker")
        }
        .fixedSize().help("Output: \(name)")
    }
}

struct VolumeSlider: View {
    let player: Player
    private var help: String {
        if !player.isOnNetwork {
            String(localized: "Volume in Kvil for this output. The system volume is not changed.")
        } else if player.isVolumeKnown {
            String(localized: "Volume of \(player.outputName)")
        } else {
            String(localized: "Waiting for \(player.outputName) to tell its volume")
        }
    }
    var body: some View {
        Slider(value: Binding { player.isVolumeKnown ? player.volume : 0 } set: { player.setVolume($0) }, in: 0...max(0.01, player.maximumVolume, player.volume)) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill")
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill")
        }
        .labelsHidden()
        .tint(Color(nsColor: SliderColor.native))
        .disabled(!player.isVolumeKnown)
        .help(help)
    }
}

/// Where the user lets Kvil use the local network.
@MainActor
enum NetworkPermission {
    static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        if let url = URL(string: pane + "?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
    }
}

/// The Playback menu, and the parts of other menus that Kvil changes.
public struct PlaybackCommands: Commands {
    private let session: AppSession
    private var player: Player { session.player }
    /// KEY-007, as in Apple Music.
    static let fullWindowPlayer = KeyboardShortcut("f", modifiers: [.command, .shift])
    static let fullScreen = KeyboardShortcut("f", modifiers: [.command, .control])  // KEY-006
    /// Without Shift it copies text, as everywhere.
    static let copyResults = KeyboardShortcut("c", modifiers: [.command, .shift])
    static let copyAllResults = KeyboardShortcut("c", modifiers: [.command, .shift, .option])
    public init(session: AppSession) { self.session = session }

    public var body: some Commands {
        // One player and one place in the library, so a second window would only mirror the first.
        CommandGroup(replacing: .newItem) {
            Button("Add Music Folders…") { session.chooseFolders() }
                .disabled(!session.canChooseFolders)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Search Results") { session.copyResults() }
                .keyboardShortcut(Self.copyResults)
                .disabled(!session.canCopyResults)
            Button("Copy All Search Results") { Task { await session.copyAllResults() } }
                .keyboardShortcut(Self.copyAllResults)
                .disabled(!session.canCopyResults || session.isCopyingAll)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") {
                session.browser.isNowPlaying = false
                session.browser.isSearching = true
            }
            .keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            Button(session.browser.isNowPlaying ? "Hide Full Window Player" : "Show Full Window Player") {
                session.browser.isNowPlaying.toggle()
            }
            .keyboardShortcut(Self.fullWindowPlayer)
            Button(session.isFullScreen ? "Exit Full Screen" : "Enter Full Screen") {
                session.toggleFullScreen()
            }
            .keyboardShortcut(Self.fullScreen)
        }
        CommandMenu("Playback") {
            // Space works too. As a menu shortcut it would block spaces in the search field.
            Button(player.state == .playing ? "Pause" : "Play") { player.togglePlay() }
                .disabled(!player.canPlay)
            Button("Next Track") { player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(player.queue.current == nil)
            Button("Previous Track") { player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(player.queue.current == nil)
            Divider()
            Button("Volume Up") { player.setVolume(player.volume + KeyAction.volumeStep) }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(!player.isVolumeKnown)
            Button("Volume Down") { player.setVolume(player.volume - KeyAction.volumeStep) }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(!player.isVolumeKnown)
        }
    }
}
