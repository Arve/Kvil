import MusicaPlayback
import SwiftUI

/// Transport, output and volume. Has no position slider, because there is no seeking (PLAY-001).
struct PlaybackBar: View {
    let player: Player
    let showAlbum: (Int64) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if let notice = player.notice {
                HStack {
                    Label(notice, systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Dismiss") { player.dismissNotice() }
                }
                .padding(.horizontal).padding(.top, 8)
            }
            HStack(spacing: 16) {
                transport
                nowPlaying
                Spacer()
                outputMenu
                volume
            }
            .padding()
        }
        .background(.bar)
    }

    private var transport: some View {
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

    @ViewBuilder private var nowPlaying: some View {
        if let entry = player.queue.current, let track = player.queue.currentTrack {
            Button { showAlbum(entry.album.id) } label: {
                VStack(alignment: .leading) {
                    Text(track.title).lineLimit(1)
                    Text("\(track.artist ?? entry.album.artist ?? "") — \(entry.album.title)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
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

    private var outputMenu: some View {
        Menu {
            Picker("Output", selection: output) {
                Text("System Default").tag(String?.none)
                ForEach(player.outputs) { Text($0.name).tag(String?.some($0.id)) }
            }
            .pickerStyle(.inline)
            Toggle("Match Sample Rate to Music", isOn: rate)
        } label: {
            Label(outputName, systemImage: "hifispeaker")
        }
        .fixedSize()
    }

    private var volume: some View {
        Slider(value: level, in: 0...1) {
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

    private var outputName: String {
        player.outputs.first { $0.id == player.outputID }?.name ?? "No Output"
    }
    private var output: Binding<String?> {
        Binding { player.selectedOutputID } set: { player.selectOutput($0) }
    }
    private var rate: Binding<Bool> {
        Binding { player.switchesSampleRate } set: { player.setSwitchesSampleRate($0) }
    }
    private var level: Binding<Double> {
        Binding { player.volume } set: { player.setVolume($0) }
    }
}

/// The Playback menu.
public struct PlaybackCommands: Commands {
    private let player: Player
    public init(player: Player) { self.player = player }

    public var body: some Commands {
        CommandMenu("Playback") {
            Button(player.state == .playing ? "Pause" : "Play") { player.togglePlay() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!player.canPlay)
            Button("Next Track") { player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(player.queue.current == nil)
            Button("Previous Track") { player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(player.queue.current == nil)
        }
    }
}
