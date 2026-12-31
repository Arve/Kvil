import AVFAudio
import QuartzCore
import os

/// How music moves under a needle: it plays, stands still, or follows a hand.
struct Platter: Sendable {
    /// In samples.
    var position = 0.0
    /// 1 is the normal speed, and less than 0 is backwards.
    var speed = 0.0
    var isPlaying = false
    /// Where the hand is, in samples.
    var hand: Double?
    static let fastest = 12.0

    /// Fills the output, one sample at a time.
    mutating func render(
        _ sound: [[Float]], rate: Double, volume: Float, to output: [UnsafeMutableBufferPointer<Float>]
    ) {
        let length = sound.first?.count ?? 0
        guard length > 1 else {
            for side in output { side.update(repeating: 0) }
            return
        }
        let last = Double(length - 1)
        let softness = 1 / (rate * 0.004)
        for frame in 0..<(output.first?.count ?? 0) {
            let wanted =
                if let hand { min(Self.fastest, max(-Self.fastest, (hand - position) / (rate * 0.03))) } else { isPlaying ? 1.0 : 0 }
            speed += (wanted - speed) * softness
            if abs(speed) < 1e-5 { speed = 0 }
            position = min(last, max(0, position + speed))
            if position == last, hand == nil { (isPlaying, speed) = (false, 0) }
            let first = min(length - 2, Int(position))
            let part = Float(position - Double(first))
            // A needle that stands still is silent.
            let level = volume * Float(min(1, abs(speed) * 8))
            for (index, side) in output.enumerated() {
                let samples = sound[min(index, sound.count - 1)]
                side[frame] = (samples[first] * (1 - part) + samples[first + 1] * part) * level
            }
        }
    }
}

/// Where the music is, for everything that is shown.
public struct Moment: Equatable, Sendable {
    public var seconds: Double
    public var speed: Double
    public init(seconds: Double, speed: Double) { (self.seconds, self.speed) = (seconds, speed) }
}

/// Plays one recording, and is the only clock.
public final class Deck: @unchecked Sendable {
    private struct State {
        var platter = Platter()
        var volume: Float = 0.5
        /// When the position was true.
        var time = 0.0
    }
    public let duration: Double
    private let rate: Double
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let engine = AVAudioEngine()
    private var observer: (any NSObjectProtocol)?

    /// Reads the whole file. Not for the main thread.
    /// - Parameter gain: In dB, to let quiet and loud recordings sound alike.
    public init(_ file: URL, gain: Double = 0) throws {
        let audio = try AVAudioFile(forReading: file)
        let format = audio.processingFormat
        guard audio.length > 0, audio.length < 400_000_000,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try audio.read(into: buffer)
        guard let channels = buffer.floatChannelData, buffer.frameLength > 1 else { throw CocoaError(.fileReadCorruptFile) }
        let factor = Float(pow(10, gain / 20))
        let sound = (0..<min(2, Int(format.channelCount))).map { channel in
            UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)).map { $0 * factor }
        }
        let rate = format.sampleRate
        self.rate = rate
        duration = Double(buffer.frameLength) / rate
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let source = AVAudioSourceNode(format: stereo) { [state] silence, _, _, list in
            let output = UnsafeMutableAudioBufferListPointer(list).map { UnsafeMutableBufferPointer<Float>($0) }
            let isDone: Void? = state.withLockIfAvailableUnchecked { state in
                state.platter.render(sound, rate: rate, volume: state.volume, to: output)
                state.time = CACurrentMediaTime()
            }
            if isDone == nil {
                for side in output { side.update(repeating: 0) }
                silence.pointee = true
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: stereo)
        // Another output was chosen in macOS.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.start() }
    }
    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine.stop()
    }

    private func start() { if !engine.isRunning { try? engine.start() } }

    public var isPlaying: Bool {
        get { state.withLock { $0.platter.isPlaying } }
        set {
            if newValue { start() }
            state.withLock { state in
                if newValue, state.platter.position >= (duration - 0.05) * rate { state.platter.position = 0 }
                state.platter.isPlaying = newValue
            }
        }
    }
    public var volume: Double {
        get { state.withLock { Double($0.volume) } }
        set { state.withLock { $0.volume = Float(min(1, max(0, newValue))) } }
    }
    /// The music follows the hand, and is heard while it moves.
    public func hold(at seconds: Double) {
        start()
        state.withLock { $0.platter.hand = min(duration, max(0, seconds)) * rate }
    }
    public func release() { state.withLock { $0.platter.hand = nil } }
    /// Moves without a sound.
    public func jump(to seconds: Double) {
        state.withLock {
            $0.platter.position = min(duration - 0.01, max(0, seconds)) * rate
            $0.time = CACurrentMediaTime()
        }
    }
    public func stop() {
        isPlaying = false
        release()
        engine.stop()
    }

    public var moment: Moment {
        // The sound is made in portions, so the time since the last one is added.
        let (platter, time) = state.withLock { ($0.platter, $0.time) }
        let speed = engine.isRunning ? platter.speed : 0
        let since = min(0.1, max(0, CACurrentMediaTime() - time))
        return Moment(seconds: min(duration, max(0, platter.position / rate + since * speed)), speed: speed)
    }
}
