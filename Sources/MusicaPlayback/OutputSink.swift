import Foundation

/// What an output can do (section 6.1). The player asks instead of assuming.
public struct SinkCapabilities: Equatable, Sendable {
    /// Decodes on this Mac, so any format macOS can read will play.
    public var decodesLocally: Bool
    /// Accepts gain from the app. False for WiiM (WIIM-020).
    public var appliesGain: Bool
    public var switchesSampleRate: Bool
}

struct SinkItem: Equatable, Sendable {
    /// For renderers that show what they play.
    struct Album: Equatable, Sendable {
        var id: Int64
        var title: String
        var artist: String?
    }
    var position: PlaybackQueue.Position
    var track: PlayableTrack
    /// Linear gain of the album, applied to the samples. Separate from the volume (section 8).
    var gain: Float = 1
    var album: Album?
}

struct SinkSettings: Equatable, Sendable {
    var outputUID: String
    /// Linear gain, never above 1.
    var gain: Float
    var switchesSampleRate: Bool
}

struct SinkEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case started(PlaybackQueue.Position)
        case skipped(title: String)
        case finished
        case folderUnavailable(name: String)
        /// The music is on a share, and this Mac has no network.
        case networkUnavailable
        case outputFailed
        /// These come from someone using the renderer itself (WIIM-007).
        case paused, resumed, stopped
        /// Another source plays there now (WIIM-026).
        case takenOver
    }
    /// The run the event belongs to, so late events from an earlier one can be ignored.
    var run: Int
    var kind: Kind
}

/// Where playback is, as heard. Moves by itself between updates.
struct SinkClock: Equatable, Sendable {
    var run: Int
    var position: PlaybackQueue.Position
    /// Seconds into the track when the clock was last set.
    var seconds: Double
    /// How far it may move on its own: the length of the audio now playing.
    var limit: Double
    /// Nil while no sound comes out.
    var since: ContinuousClock.Instant?

    func seconds(at now: ContinuousClock.Instant) -> Double {
        guard let since else { return seconds }
        return seconds + min(limit, max(0, (now - since) / .seconds(1)))
    }

    mutating func set(isRunning: Bool, at now: ContinuousClock.Instant = .now) {
        let moved = seconds(at: now) - seconds
        seconds += moved
        limit -= moved
        since = isRunning ? now : nil
    }
}

/// Plays a list of tracks in order without gaps. Works at track level, so a network renderer that
/// fetches files itself can be a sink too.
protocol OutputSink: AnyObject, Sendable {
    var capabilities: SinkCapabilities { get }
    var events: AsyncStream<SinkEvent> { get }
    /// Replaces whatever is playing.
    func start(run: Int, items: [SinkItem], settings: SinkSettings)
    /// Like `start`, but begins within the first track, and stays paused if it was paused.
    func seek(run: Int, items: [SinkItem], to seconds: Double, settings: SinkSettings)
    /// Nil until sound is ready. Can be read from any thread.
    var clock: SinkClock? { get }
    /// Adds to the end of the running list.
    func append(run: Int, items: [SinkItem])
    /// Continues from the same place with other settings, such as another output.
    func change(_ settings: SinkSettings)
    func setGain(_ gain: Float)
    func pause()
    func resume()
    func stop()
}
