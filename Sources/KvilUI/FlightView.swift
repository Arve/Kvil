import KvilLibrary
import KvilPlayback
import KvilVinyl
import SwiftUI

/// The synthwave landscape: a flight through the grooves of the playing album (VIN-013, VIN-016).
struct FlightView: View {
    let album: PlayableAlbum
    let session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @ViewState private var flight: Flight?
    /// This Mac has no Metal.
    @ViewState private var isMissing = false

    struct Flight {
        var album: PlayableAlbum
        var renderer: FlightRenderer
        var land: FlightLand
    }

    var body: some View {
        if isMissing {
            CoverView(album, .large, model: session.model)
        } else {
            picture
        }
    }

    private var picture: some View {
        ZStack {
            Color(red: 0.05, green: 0.03, blue: 0.1)
            if let flight {
                Flying(
                    flight: flight, player: session.player,
                    isFlying: session.player.state == .playing && !reducesMotion,
                    moment: [session.player.queue.trackIndex, session.player.positionJumps]
                )
                .transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        .accessibilityHidden(true)
        .task(id: album.id) { await prepare() }
    }

    private func prepare() async {
        let album = album
        let land = await Self.land(album, in: session.model)
        let made = await Task.detached(priority: .userInitiated) {
            FlightRenderer(land).map { Flight(album: album, renderer: $0, land: land) }
        }.value
        guard !Task.isCancelled else { return }
        guard let made else { return isMissing = true }
        withAnimation(.easeInOut(duration: 0.8)) { flight = made }
    }

    /// The ground of the whole album, at the same level as the record (VIN-017).
    static func land(_ album: PlayableAlbum, in model: LibraryModel) async -> FlightLand {
        let tracks = album.tracks
        let levels = await model.grooves(tracks.map(\.id))
        let characters = await model.characters(tracks.map(\.id))
        let level = await model.vinylLevel(album.id)
        return await Task.detached(priority: .userInitiated) {
            FlightLand(
                tracks.map { VinylTrack(duration: $0.duration ?? 0, levels: levels[$0.id] ?? Data()) },
                moods: tracks.map { mood(characters[$0.id] ?? SoundCharacter()) }, level: level)
        }.value
    }

    nonisolated static func mood(_ sound: SoundCharacter) -> FlightMood {
        FlightMood(
            pace: sound.pace, bass: sound.bass, hardness: sound.hardness, brightness: sound.brightness,
            dynamics: sound.dynamics, movement: sound.movement)
    }

    /// Where the music is in the land, or nil while another album plays.
    static func row(_ album: PlayableAlbum, _ land: FlightLand, _ player: Player) -> Double? {
        guard player.queue.current?.album.id == album.id else { return nil }
        return land.row(track: player.queue.trackIndex, seconds: player.position)
    }
}

private struct Flying: NSViewRepresentable {
    let flight: FlightView.Flight
    let player: Player
    let isFlying: Bool
    /// Changes when the music is suddenly somewhere else.
    let moment: [Int]

    final class Coordinator { var moment: [Int] = [] }
    func makeCoordinator() -> Coordinator { Coordinator() }

    private var heard: () -> Double? {
        { [flight, weak player] in player.flatMap { FlightView.row(flight.album, flight.land, $0) } }
    }
    func makeNSView(context: Context) -> FlightDisplay {
        let view = FlightDisplay(renderer: flight.renderer, heard: heard)
        view.isFlying = isFlying
        context.coordinator.moment = moment
        return view
    }
    func updateNSView(_ view: FlightDisplay, context: Context) {
        view.heard = heard
        view.renderer = flight.renderer
        view.isFlying = isFlying
        // A flying ship finds its own way.
        if context.coordinator.moment != moment, !isFlying { view.jump() }
        context.coordinator.moment = moment
    }
}
