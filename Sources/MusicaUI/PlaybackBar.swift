import MusicaLibrary
import MusicaPlayback
import SwiftUI

/// Transport, output and volume. Has no position slider, because there is no seeking (PLAY-001).
struct PlaybackBar: View {
    let session: AppSession
    private var player: Player { session.player }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            NoticeRow(player: player).padding(.horizontal).padding(.top, player.notice == nil ? 0 : 8)
            HStack(spacing: 16) {
                TransportButtons(player: player)
                nowPlaying
                Spacer()
                OutputMenu(player: player)
                VolumeSlider(player: player)
                Button("Now Playing", systemImage: "arrow.up.left.and.arrow.down.right") {
                    session.browser.isNowPlaying = true
                }
                .labelStyle(.iconOnly).help("Show Now Playing")
            }
            .padding()
        }
        .background(.bar)
    }

    @ViewBuilder private var nowPlaying: some View {
        if let entry = player.queue.current, let track = player.queue.currentTrack {
            Button { session.browser.showAlbum(entry.album.id) } label: {
                HStack {
                    CoverView(
                        album: entry.album.id, title: entry.album.title,
                        artist: entry.album.artist ?? "", size: .grid, model: session.model
                    )
                    .frame(width: 40)
                    VStack(alignment: .leading) {
                        Text(track.title).lineLimit(1)
                        Text("\(track.artist ?? entry.album.artist ?? "") — \(entry.album.title)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Show the album")
        }
        if !player.queue.upcoming.isEmpty {
            Menu("Next: \(player.queue.upcoming.count)") {
                ForEach(player.queue.upcoming) { entry in Text(entry.album.title) }
            }
            .fixedSize()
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

struct TransportButtons: View {
    let player: Player
    var body: some View {
        HStack {
            Button("Previous", systemImage: "backward.fill") { player.previous() }
                .disabled(player.queue.current == nil)
            Button(
                player.state == .playing ? "Pause" : "Play",
                systemImage: player.state == .playing ? "pause.fill" : "play.fill"
            ) { player.togglePlay() }
            .disabled(!player.canPlay)
            Button("Next", systemImage: "forward.fill") { player.next() }
                .disabled(player.queue.current == nil)
        }
        .labelStyle(.iconOnly)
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
            Toggle(
                "Match Sample Rate to Music",
                isOn: Binding { player.switchesSampleRate } set: { player.setSwitchesSampleRate($0) })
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
    var body: some View {
        Slider(value: Binding { player.volume } set: { player.setVolume($0) }, in: 0...1) {
            Text("Volume")
        } minimumValueLabel: {
            Image(systemName: "speaker.fill")
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill")
        }
        .labelsHidden()
        .frame(width: 160)
        .help("Volume in Musica for this output. The system volume is not changed.")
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
            Button(session.browser.isNowPlaying ? "Hide Now Playing" : "Show Now Playing") {
                session.browser.isNowPlaying.toggle()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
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
            Button("Volume Down") { player.setVolume(player.volume - KeyAction.volumeStep) }
                .keyboardShortcut(.downArrow, modifiers: .command)
        }
    }
}
