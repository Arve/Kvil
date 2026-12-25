import Foundation
import MusicaNetwork

/// Music that a renderer plays without Musica (WIIM-016).
public struct OtherPlayback: Equatable, Sendable {
    public var title: String?
    public var artist: String?
}

/// What a renderer said about itself.
struct RendererReport: Equatable, Sendable {
    var outputID: String
    /// 0 to 1
    var volume: Double
    var other: OtherPlayback?
}

/// Outputs on the network that fetch the files themselves and have a volume of their own.
protocol NetworkOutput: OutputSink {
    var outputs: [AudioOutput] { get }
    var isBlocked: Bool { get }
    /// Whether Musica looks for outputs on this network (WIIM-030).
    var search: DeviceSearch { get }
    func scan()
    /// The names of the outputs by network address.
    func addresses() async -> [String: String]
    /// The last output was lost because this Mac has no network, not because of the renderer.
    var hasLostNetwork: Bool { get }
    /// Yields when outputs appear or disappear.
    func changes() -> AsyncStream<Void>
    var reports: AsyncStream<RendererReport> { get }
    /// Starts to follow a renderer, or none. The one left behind stops if it plays Musica's music.
    func select(_ id: String?)
    /// 0 to 1
    func setVolume(_ volume: Double)
    /// Applied when music starts (WIIM-025).
    func setMaximumVolume(_ volume: Double)
    /// Pictures for the renderer's own display, by album.
    func setCovers(_ covers: @escaping @Sendable (Int64) async -> Data?)
    /// The tracks of the album before the ones that are about to start, so that going back stays
    /// within the same playlist. Set just before `start` and `seek`.
    func setEarlier(_ items: [SinkItem])
    /// Stops what Musica plays on the renderer, before Musica quits (WIIM-028).
    func shutDown() async
}
