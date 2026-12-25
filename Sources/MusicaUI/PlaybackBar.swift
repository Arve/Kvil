import MusicaLibrary
import MusicaPlayback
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
                Text("Playing on \(player.outputName), not from Musica")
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
            ViewThatFits(in: .horizontal) {
                // The volume ends where the position slider ends.
                HStack(spacing: 0) {
                    transport
                    Spacer(minLength: 28)
                    volume.frame(minWidth: 130, maxWidth: 200)
                }
                VStack(alignment: .leading, spacing: 14) {
                    transport
                    volume
                }
            }
        }
    }

    private var transport: some View {
        TransportButtons(player: player, spacing: 26).font(.system(size: 30)).buttonStyle(.plain)
    }
    private var volume: some View {
        VolumeSlider(player: player)
    }
}

struct TransportButtons: View {
    let player: Player
    var spacing: CGFloat = 12

    var body: some View {
        HStack(spacing: spacing) {
            Button("Previous", systemImage: "backward.fill") { player.previous() }
                .disabled(player.queue.current == nil)
            // Both symbols keep their place, so the buttons beside them do not move.
            Button { player.togglePlay() } label: {
                ZStack {
                    Image(systemName: "pause.fill").opacity(player.state == .playing ? 1 : 0)
                    Image(systemName: "play.fill").opacity(player.state == .playing ? 0 : 1)
                }
                .contentShape(.rect)
            }
            .accessibilityLabel(player.state == .playing ? "Pause" : "Play")
            .disabled(!player.canPlay)
            Button("Next", systemImage: "forward.fill") { player.next() }
                .disabled(player.queue.current == nil)
        }
        .labelStyle(.iconOnly)
    }
}

/// Shows and changes the position in the track. Only shows it when seeking is off (PLAY-007).
struct PositionSlider: View {
    let player: Player
    /// With a knob and times, or else a thin line.
    let isLarge: Bool
    @ViewState private var drag: Drag?

    private struct Drag {
        var track: Int64?
        var seconds: Double
    }

    var body: some View {
        if player.hasPosition, let duration = player.queue.currentTrack?.duration {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let seconds = min(duration, drag?.seconds ?? player.position)
                if isLarge {
                    VStack(spacing: 2) {
                        slider(seconds, duration)
                        HStack {
                            Text(PlaybackText.duration(seconds))
                            Spacer()
                            Text(PlaybackText.duration(duration))
                        }
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    }
                } else {
                    line(seconds, duration)
                }
            }
        }
    }

    private func slider(_ seconds: Double, _ duration: Double) -> some View {
        Slider(value: Binding { seconds } set: { new in
            if drag == nil { player.seek(to: new) } else { drag?.seconds = new }
        }, in: 0...duration) {
            Text("Position")
        } onEditingChanged: { isEditing in
            if isEditing { begin(at: seconds) } else { end() }
        }
        .labelsHidden()
        .accessibilityValue(PlaybackText.duration(seconds))
        .disabled(!player.canSeek)
    }

    private func line(_ seconds: Double, _ duration: Double) -> some View {
        GeometryReader { area in
            let width = max(1, area.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.2))
                Capsule().fill(.primary.opacity(0.8)).frame(width: width * seconds / duration)
            }
            .frame(height: drag == nil ? 3 : 5)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if drag == nil { begin(at: seconds) }
                        drag?.seconds = min(1, max(0, value.location.x / width)) * duration
                    }
                    .onEnded { _ in end() })
        }
        .frame(height: 10)
        .allowsHitTesting(player.canSeek)
        .accessibilityRepresentation { slider(seconds, duration) }
    }

    private func begin(at seconds: Double) {
        drag = Drag(track: player.queue.currentTrack?.id, seconds: seconds)
    }

    /// The music moves when the user lets go, unless another track has started meanwhile.
    private func end() {
        if let drag, drag.track == player.queue.currentTrack?.id { player.seek(to: drag.seconds) }
        drag = nil
    }
}

struct OutputMenu: View {
    let player: Player
    var body: some View {
        Menu {
            Picker("Output", selection: Binding { player.selectedOutputID } set: { player.selectOutput($0) }) {
                Text("System Default").tag(String?.none)
                ForEach(player.outputs) { Text($0.name).tag(String?.some($0.id)) }
            }
            .pickerStyle(.inline)
            if player.isNetworkBlocked {
                Button("Allow Musica to Find WiiM Devices…") { NetworkPermission.openSettings() }
            } else if player.deviceSearch == .waiting {
                Button("Look for WiiM Devices on This Network") { player.scanForDevices() }
            }
            Toggle(
                "Match Sample Rate to Music",
                isOn: Binding { player.switchesSampleRate } set: { player.setSwitchesSampleRate($0) })
                .disabled(player.isOnNetwork)
        } label: {
            Label(
                player.outputs.first { $0.id == player.outputID }?.name ?? "No Output",
                systemImage: "hifispeaker")
        }
        .fixedSize()
    }
}

struct VolumeSlider: View {
    let player: Player
    private var help: String {
        if !player.isOnNetwork {
            "Volume in Musica for this output. The system volume is not changed."
        } else if player.isVolumeKnown {
            "Volume of \(player.outputName)"
        } else {
            "Waiting for \(player.outputName) to tell its volume"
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
        .disabled(!player.isVolumeKnown)
        .help(help)
    }
}

/// Where the user lets Musica use the local network.
@MainActor
enum NetworkPermission {
    static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        if let url = URL(string: pane + "?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
    }
}

/// The Playback menu, and the parts of other menus that Musica changes.
public struct PlaybackCommands: Commands {
    private let session: AppSession
    private var player: Player { session.player }
    public init(session: AppSession) { self.session = session }

    public var body: some Commands {
        // One player and one place in the library, so a second window would only mirror the first.
        CommandGroup(replacing: .newItem) {}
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
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button(session.isFullScreen ? "Exit Full Screen" : "Enter Full Screen") {
                session.toggleFullScreen()
            }
            .keyboardShortcut("f", modifiers: [.command, .control])  // KEY-006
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
