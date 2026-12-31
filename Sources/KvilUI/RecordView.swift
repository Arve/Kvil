import KvilPlayback
import KvilVinyl
import SwiftUI

/// The side of the record that is playing, in place of the cover (VIN-013). Clicking or dragging places
/// the light (VIN-012).
struct RecordView: View {
    let album: PlayableAlbum
    let track: Int64
    let session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @ViewState private var pressing: Pressing?
    @ViewState private var isPointing = false
    @ViewState private var pointed = 0

    private struct Pressing {
        var id: SideID
        var speed: Double
        var renderer: VinylRenderer
    }
    struct SideID: Hashable {
        var album: Int64
        var tracks: [Int64]
        var cover: Int
    }

    var body: some View {
        ZStack {
            Circle().fill(.black).padding(3)
                .shadow(color: .black.opacity(0.6), radius: 30, y: 12)
                .opacity(pressing == nil ? 0 : 1)
            if let pressing {
                Turning(
                    renderer: pressing.renderer, speed: pressing.speed,
                    isTurning: session.player.state == .playing && !reducesMotion,
                    light: session.recordLight
                )
                .id(pressing.id.album).transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay { GeometryReader { lamp(in: $0.size) } }
        .accessibilityHidden(true)
        .task(id: sideID) { await press() }
    }

    // MARK: - The light

    private func lamp(in size: CGSize) -> some View {
        ZStack {
            Color.clear.contentShape(.circle)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { change in
                            session.recordLight = Self.light(at: change.location, in: size)
                            withAnimation(.easeOut(duration: 0.1)) { isPointing = true }
                        }
                        .onEnded { _ in pointed += 1 })
            Circle().fill(.white).frame(width: 12, height: 12)
                .shadow(color: .white, radius: 8).shadow(color: .orange.opacity(0.8), radius: 16)
                .position(
                    x: size.width / 2 * (1 + session.recordLight.x),
                    y: size.height / 2 * (1 - session.recordLight.y))
                .opacity(isPointing ? 1 : 0)
                .allowsHitTesting(false)
        }
        .task(id: pointed) {
            guard (try? await Task.sleep(for: .seconds(0.8))) != nil else { return }
            withAnimation(.easeInOut(duration: 0.6)) { isPointing = false }
        }
    }

    static func light(at point: CGPoint, in size: CGSize) -> VinylLight {
        guard size.width > 0, size.height > 0 else { return .standard }
        return VinylLight(x: point.x / size.width * 2 - 1, y: 1 - point.y / size.height * 2)
    }

    // MARK: - The side

    /// The last track of each side, except the last side.
    static func sideEnds(_ album: PlayableAlbum) -> Set<Int> {
        Set(VinylLayout(durations: album.tracks.map { $0.duration ?? 0 }).sides.dropLast().map { $0.upperBound - 1 })
    }

    static func side(_ album: PlayableAlbum, playing track: Int64) -> (tracks: [PlayableTrack], speed: Double) {
        let layout = VinylLayout(durations: album.tracks.map { $0.duration ?? 0 })
        guard let index = album.tracks.firstIndex(where: { $0.id == track }),
            let side = layout.side(of: index)
        else { return ([], layout.speed) }
        return (Array(album.tracks[layout.sides[side]]), layout.speed)
    }
    private var sideID: SideID {
        SideID(
            album: album.id, tracks: Self.side(album, playing: track).tracks.map(\.id),
            cover: session.model.coverRevision[album.id] ?? 0)
    }

    /// Everything about the side that is drawn. The level is the same for every side of
    /// the album (VIN-017).
    static func surface(_ album: PlayableAlbum, playing track: Int64, in model: LibraryModel) async -> VinylSide {
        let (tracks, speed) = side(album, playing: track)
        let levels = await model.grooves(tracks.map(\.id))
        let level = await model.vinylLevel(album.id)
        let cover = await model.cover(album.id, .large)?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
        let (title, artist) = (album.title, album.artist ?? "")
        let plain = plainInks(title + artist)
        return await Task.detached(priority: .userInitiated) {
            VinylSide(
                tracks.map { VinylTrack(duration: $0.duration ?? 0, levels: levels[$0.id] ?? Data()) },
                speed: speed, level: level,
                label: VinylLabel(
                    cover: cover, title: title, artist: artist, upper: plain.upper, lower: plain.lower))
        }.value
    }

    private func press() async {
        let (id, speed) = (sideID, Self.side(album, playing: track).speed)
        let side = await Self.surface(album, playing: track, in: session.model)
        let renderer = await Task.detached(priority: .userInitiated) {
            let renderer = VinylRenderer()
            renderer?.show(side)
            return renderer
        }.value
        guard !Task.isCancelled, let renderer else { return }
        let new = Pressing(id: id, speed: speed, renderer: renderer)
        // The other side of the same record is simply there, and goes on turning.
        if pressing?.id.album == album.id {
            pressing = new
        } else {
            withAnimation(.easeInOut(duration: 0.5)) { pressing = new }
        }
    }

    /// Without a cover: the colour of the plain one, and a lighter one beside it.
    static func plainInks(_ text: String) -> (upper: VinylLabel.Ink, lower: VinylLabel.Ink) {
        func ink(_ hue: Double, _ saturation: Double, _ brightness: Double) -> VinylLabel.Ink {
            let colour = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
                .usingColorSpace(.sRGB)!
            return .init(colour.redComponent, colour.greenComponent, colour.blueComponent)
        }
        let hue = CoverView.hue(text)
        return (ink(hue, 0.5, 0.5), ink((hue + 0.12).truncatingRemainder(dividingBy: 1), 0.45, 0.72))
    }
}

private struct Turning: NSViewRepresentable {
    let renderer: VinylRenderer
    let speed: Double
    let isTurning: Bool
    let light: VinylLight

    func makeNSView(context: Context) -> VinylDisplay {
        let view = VinylDisplay(renderer: renderer, turnsPerMinute: speed, light: light)
        view.isTurning = isTurning
        return view
    }
    func updateNSView(_ view: VinylDisplay, context: Context) {
        view.renderer = renderer
        view.isTurning = isTurning
        view.light = light
    }
}

extension LibraryModel {
    /// What the album is drawn at, on the record and in the synthwave landscape (VIN-017).
    func vinylLevel(_ album: Int64) async -> VinylLevel {
        guard let level = await albumLevel(album) else { return .unchanged }
        return VinylLevel(loudness: level.loudness, peak: level.peak)
    }
}
