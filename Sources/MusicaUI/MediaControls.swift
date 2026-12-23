import AppKit
import MediaPlayer
import MusicaPlayback

enum MediaCommand: CaseIterable, Sendable { case play, pause, togglePlay, next, previous }

struct MediaInfo: Equatable, Sendable {
    var title: String
    var artist: String?
    var album: String
    var isPlaying: Bool
    var cover: Data?
}

/// macOS media keys and Control Center (AUD-010). Faked in tests.
@MainActor
protocol MediaCenter: AnyObject {
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void)
    /// Nil when nothing is playing.
    func show(_ info: MediaInfo?)
}

@MainActor
final class SystemMediaCenter: MediaCenter {
    func connect(_ handle: @escaping @MainActor (MediaCommand) -> Void) {
        let center = MPRemoteCommandCenter.shared()
        for command in MediaCommand.allCases {
            let remote =
                switch command {
                case .play: center.playCommand
                case .pause: center.pauseCommand
                case .togglePlay: center.togglePlayPauseCommand
                case .next: center.nextTrackCommand
                case .previous: center.previousTrackCommand
                }
            remote.isEnabled = true
            remote.addTarget(handler: Self.handler(command, handle))
        }
        // There is no seeking (PLAY-001).
        for remote in [
            center.changePlaybackPositionCommand, center.seekForwardCommand,
            center.seekBackwardCommand, center.skipForwardCommand, center.skipBackwardCommand,
        ] { remote.isEnabled = false }
    }

    func show(_ info: MediaInfo?) {
        let center = MPNowPlayingInfoCenter.default()
        guard let info else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        // No duration, so that Control Center shows no position slider.
        var values: [String: Any] = [
            MPMediaItemPropertyTitle: info.title, MPMediaItemPropertyAlbumTitle: info.album,
            MPNowPlayingInfoPropertyPlaybackRate: info.isPlaying ? 1.0 : 0.0,
        ]
        values[MPMediaItemPropertyArtist] = info.artist
        if let cover = info.cover, let size = NSImage(data: cover)?.size {
            values[MPMediaItemPropertyArtwork] = Self.artwork(cover, size)
        }
        center.nowPlayingInfo = values
        center.playbackState = info.isPlaying ? .playing : .paused
    }

    // macOS calls these closures on threads of its own, so they must not belong to the main actor.
    nonisolated private static func handler(
        _ command: MediaCommand, _ handle: @escaping @MainActor (MediaCommand) -> Void
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            Task { @MainActor in handle(command) }
            return .success
        }
    }
    nonisolated private static func artwork(_ data: Data, _ size: CGSize) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: size) { @Sendable _ in NSImage(data: data) ?? NSImage() }
    }
}

extension Player {
    func perform(_ command: MediaCommand) {
        switch command {
        case .play: if state != .playing, canPlay { togglePlay() }
        case .pause: if state == .playing { togglePlay() }
        case .togglePlay: if canPlay { togglePlay() }
        case .next: next()
        case .previous: previous()
        }
    }

    var mediaInfo: MediaInfo? {
        guard let entry = queue.current, let track = queue.currentTrack else { return nil }
        return MediaInfo(
            title: track.title, artist: track.artist ?? entry.album.artist,
            album: entry.album.title, isPlaying: state == .playing)
    }
}
