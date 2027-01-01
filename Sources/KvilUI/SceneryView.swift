import KvilLibrary
import KvilPlayback
import KvilVinyl
import SwiftUI

/// The synthwave landscape or the northern lights, which follow the grooves of the playing album (VIN-013).
struct SceneryView: View {
    let album: PlayableAlbum
    let isAurora: Bool
    let session: AppSession
    /// Fills all the room there is, instead of a square (VIN-016).
    var isFilling = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @ViewState private var shown: Shown?
    /// This Mac has no Metal.
    @ViewState private var isMissing = false

    struct Shown {
        var album: PlayableAlbum
        var renderer: any Scenery
    }
    private struct Wanted: Equatable {
        var album: Int64
        var isAurora: Bool
        var tempos: Int
    }

    var body: some View {
        if isMissing {
            CoverView(album, .large, model: session.model)
        } else {
            picture
                .accessibilityHidden(true)
                .task(id: Wanted(album: album.id, isAurora: isAurora, tempos: session.model.tempoRevision)) { await prepare() }
        }
    }

    @ViewBuilder private var picture: some View {
        if isFilling {
            scene
        } else {
            scene
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 12))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        }
    }

    private var scene: some View {
        ZStack {
            isAurora ? Color(red: 0.01, green: 0.02, blue: 0.05) : Color(red: 0.05, green: 0.03, blue: 0.1)
            if let shown {
                Following(
                    shown: shown, player: session.player,
                    isFlying: session.player.state == .playing && !reducesMotion,
                    moment: [session.player.queue.trackIndex, session.player.positionJumps]
                )
                .transition(.opacity)
            }
        }
    }

    private func prepare() async {
        let (album, model) = (album, session.model)
        let made: (any Scenery)?
        if isAurora {
            let sky = await Self.sky(album, in: model)
            made = await Task.detached(priority: .userInitiated) { AuroraRenderer(sky) }.value
        } else {
            let land = await Self.land(album, in: model)
            made = await Task.detached(priority: .userInitiated) { FlightRenderer(land) }.value
        }
        guard !Task.isCancelled else { return }
        guard let made else { return isMissing = true }
        withAnimation(.easeInOut(duration: 0.8)) { shown = Shown(album: album, renderer: made) }
    }

    private static func music(
        _ album: PlayableAlbum, _ model: LibraryModel
    ) async -> (tracks: [VinylTrack], moods: [FlightMood], level: VinylLevel) {
        let levels = await model.grooves(album.tracks.map(\.id))
        let characters = await model.characters(album.tracks.map(\.id))
        return (
            album.tracks.map { VinylTrack(duration: $0.duration ?? 0, levels: levels[$0.id] ?? Data()) },
            album.tracks.map { mood(characters[$0.id] ?? SoundCharacter()) }, await model.vinylLevel(album.id)
        )
    }
    /// The ground of the whole album, for synthwave (VIN-017).
    static func land(_ album: PlayableAlbum, in model: LibraryModel) async -> FlightLand {
        let music = await music(album, model)
        return await Task.detached(priority: .userInitiated) {
            FlightLand(music.tracks, moods: music.moods, level: music.level)
        }.value
    }
    /// The northern lights of the whole album (VIS-005).
    static func sky(_ album: PlayableAlbum, in model: LibraryModel) async -> AuroraSky {
        let music = await music(album, model)
        return await Task.detached(priority: .userInitiated) {
            AuroraSky(music.tracks, moods: music.moods, level: music.level)
        }.value
    }

    nonisolated static func mood(_ sound: SoundCharacter) -> FlightMood {
        FlightMood(
            pace: sound.pace, bass: sound.bass, hardness: sound.hardness, brightness: sound.brightness,
            dynamics: sound.dynamics, movement: sound.movement)
    }

    /// Where the music is in the picture, or nil while another album plays.
    static func row(_ album: PlayableAlbum, _ scenery: any Scenery, _ player: Player) -> Double? {
        guard player.queue.current?.album.id == album.id else { return nil }
        return scenery.row(track: player.queue.trackIndex, seconds: player.position)
    }
}

private struct Following: NSViewRepresentable {
    let shown: SceneryView.Shown
    let player: Player
    let isFlying: Bool
    /// Changes when the music is suddenly somewhere else.
    let moment: [Int]

    final class Coordinator { var moment: [Int] = [] }
    func makeCoordinator() -> Coordinator { Coordinator() }

    private var heard: () -> Double? {
        { [shown, weak player] in player.flatMap { SceneryView.row(shown.album, shown.renderer, $0) } }
    }
    func makeNSView(context: Context) -> FlightDisplay {
        let view = FlightDisplay(renderer: shown.renderer, heard: heard)
        view.isFlying = isFlying
        context.coordinator.moment = moment
        return view
    }
    func updateNSView(_ view: FlightDisplay, context: Context) {
        view.heard = heard
        view.renderer = shown.renderer
        view.isFlying = isFlying
        // While it moves, it finds its own way.
        if context.coordinator.moment != moment, !isFlying { view.jump() }
        context.coordinator.moment = moment
    }
}
