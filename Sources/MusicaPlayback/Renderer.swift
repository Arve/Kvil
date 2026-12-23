import AVFoundation

/// Plays buffers on one output. Used from one dispatch queue only.
protocol Renderer: AnyObject {
    var format: AVAudioFormat { get }
    /// Rates worth switching to. Empty when switching is off.
    var switchableRates: Set<Double> { get }
    var gain: Float { get set }
    /// True when the output changed underneath and a new renderer is needed.
    var isStale: Bool { get }
    /// `onPlayed` may be called on any thread, also when stopping.
    func schedule(_ buffer: AVAudioPCMBuffer, onPlayed: @escaping @Sendable () -> Void)
    func play() throws
    func pause()
    func stop()
}

struct OutputUnavailable: Error {}

/// A player node in an AVAudioEngine. The app's gain sits on the player, never on the device
/// (AUD-007).
final class EngineRenderer: Renderer {
    let format: AVAudioFormat
    let switchableRates: Set<Double>
    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let deviceRate: () -> Double?
    private let initialRate: Double?
    private var observer: (any NSObjectProtocol)?
    private var shouldRun = false
    /// Played back counts the device's delay too, but is only reported with a device.
    private var playedCallback = AVAudioPlayerNodeCompletionCallbackType.dataPlayedBack

    /// Plays on a device.
    init(
        device: AudioDeviceID, switchableRates: Set<Double>, deviceRate: @escaping () -> Double?,
        onChange: @escaping @Sendable () -> Void
    ) throws {
        try engine.outputNode.withAUAudioUnit { try $0.setDeviceID(device) }
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
        else { throw OutputUnavailable() }
        self.format = format
        self.switchableRates = switchableRates
        self.deviceRate = deviceRate
        initialRate = deviceRate()
        try connect()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in onChange() }
    }

    /// Renders to memory without any device, for tests (TEST-001).
    init(offlineRate rate: Double) throws {
        format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        switchableRates = []
        deviceRate = { nil }
        initialRate = nil
        playedCallback = .dataRendered
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try connect()
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func connect() throws {
        engine.attach(player)
        try engine.connectNode(player, to: engine.mainMixerNode, format: format)
    }

    var gain: Float {
        get { player.volume }
        set { player.volume = newValue }
    }

    var isStale: Bool {
        if shouldRun, !engine.isRunning { return true }
        return deviceRate() != initialRate
    }

    func schedule(_ buffer: AVAudioPCMBuffer, onPlayed: @escaping @Sendable () -> Void) {
        player.scheduleBuffer(buffer, completionCallbackType: playedCallback) { _ in onPlayed() }
    }

    func play() throws {
        if !engine.isRunning { try engine.start() }
        try player.playAudio()
        shouldRun = true
    }

    func pause() {
        shouldRun = false
        player.pause()
        engine.pause()
    }

    func stop() {
        shouldRun = false
        player.stop()
        engine.stop()
    }
}
