import AVFoundation
import Accelerate

/// Turns a list of files into one continuous stream of buffers in the output's format.
///
/// The sample-rate converter is kept across tracks of the same format, so joins stay seamless.
/// Encoder delay and padding are trimmed by AVAudioFile where the file describes them (AUD-004).
/// Blocks while reading, so it must run on its own dispatch queue.
final class DecodePipeline {
    struct Chunk: @unchecked Sendable {  // The buffer is not touched after it is handed over.
        var buffer: AVAudioPCMBuffer
        var item: Int
        /// Where the chunk starts in its file.
        var sourceFrame: AVAudioFramePosition
        var sourceRate: Double
        /// Titles of unreadable tracks passed over just before this chunk.
        var skipped: [String]
    }

    enum End: Equatable, Sendable {
        case finished
        case folderUnavailable(name: String)
        /// The next track needs another output rate (AUD-009).
        case otherRate(item: Int)
    }

    enum Step: Sendable {
        case chunk(Chunk)
        case end(End, skipped: [String])
    }

    private var items: [SinkItem]
    private var index = 0
    private var startFrame: AVAudioFramePosition
    /// Added to `startFrame`, for when the file's rate is not known yet.
    private var startSeconds: Double
    private var file: AVAudioFile?
    private var skipped: [String] = []

    private var output: AVAudioFormat?
    /// Ends the stream before a track whose rate the output supports but is not using.
    private var switchableRates: Set<Double> = []
    private var converter: AVAudioConverter?
    /// The track the converter last read from.
    private var convertedItem = 0

    init(items: [SinkItem], startFrame: AVAudioFramePosition = 0, startSeconds: Double = 0) {
        self.items = items
        self.startFrame = startFrame
        self.startSeconds = startSeconds
    }

    func append(_ more: [SinkItem]) { items += more }

    /// The rate of the first readable track.
    func firstRate() -> Double? {
        while index < items.count {
            if openCurrent() { return file?.processingFormat.sampleRate }
            if unavailableFolder != nil { return nil }
            skipCurrent()
        }
        return nil
    }

    func configure(output: AVAudioFormat, switchableRates: Set<Double>) {
        self.output = output
        self.switchableRates = switchableRates
    }

    func next() -> Step {
        guard let output else { preconditionFailure("configure(output:) comes first") }
        while index < items.count {
            guard openCurrent(), let file else {
                if let name = unavailableFolder {
                    return end(.folderUnavailable(name: name))
                }
                skipCurrent()
                continue
            }
            let format = file.processingFormat
            if format.sampleRate != output.sampleRate, switchableRates.contains(format.sampleRate) {
                if let tail = flush() { return .chunk(tail) }
                return end(.otherRate(item: index))
            }
            if let converter, converter.inputFormat != format, let tail = flush() {
                return .chunk(tail)
            }
            let start = file.framePosition
            guard start < file.length else {
                advance()
                continue
            }
            let frames = AVAudioFrameCount(format.sampleRate * Self.chunkSeconds)
            let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            do {
                try file.read(into: source)
            } catch {
                if let name = unavailableFolder { return end(.folderUnavailable(name: name)) }
                skipCurrent()
                continue
            }
            guard source.frameLength > 0 else {  // Shorter than its header says.
                advance()
                continue
            }
            apply(items[index].gain, to: source)
            guard let buffer = convert(source, to: output) else { continue }
            return .chunk(chunk(buffer, at: start, rate: format.sampleRate))
        }
        if let tail = flush() { return .chunk(tail) }
        return end(.finished)
    }

    static let chunkSeconds = 0.25

    // MARK: - Files

    private func openCurrent() -> Bool {
        if file != nil { return true }
        guard let opened = try? AVAudioFile(forReading: items[index].track.url), opened.length > 0
        else { return false }
        let offset = AVAudioFramePosition(startSeconds * opened.processingFormat.sampleRate)
        opened.framePosition = min(startFrame + offset, opened.length)
        (startFrame, startSeconds) = (0, 0)
        file = opened
        return true
    }

    private func advance() {
        file = nil
        index += 1
        (startFrame, startSeconds) = (0, 0)
    }

    private func skipCurrent() {
        skipped.append(items[index].track.title)
        advance()
    }

    /// The current track's folder, if it is gone. Then every track would fail, so playback stops.
    private var unavailableFolder: String? {
        let folder = items[index].track.url.deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: folder.path) ? nil : folder.lastPathComponent
    }

    private func chunk(
        _ buffer: AVAudioPCMBuffer, at frame: AVAudioFramePosition, rate: Double
    ) -> Chunk {
        defer { skipped = [] }
        return Chunk(
            buffer: buffer, item: index, sourceFrame: frame, sourceRate: rate, skipped: skipped)
    }

    private func end(_ reason: End) -> Step {
        defer { skipped = [] }
        return .end(reason, skipped: skipped)
    }

    /// Before conversion, so that every album keeps its own gain where two of them join (NORM-030).
    private func apply(_ gain: Float, to buffer: AVAudioPCMBuffer) {
        guard gain != 1, let channels = buffer.floatChannelData else { return }
        for channel in 0..<Int(buffer.format.channelCount) {
            var gain = gain
            let samples = channels[channel]
            vDSP_vsmul(samples, 1, &gain, samples, 1, vDSP_Length(buffer.frameLength))
        }
    }

    // MARK: - Conversion

    /// Nil when the converter is still holding on to the audio.
    private func convert(_ source: AVAudioPCMBuffer, to output: AVAudioFormat) -> AVAudioPCMBuffer? {
        if source.format == output { return source }
        if converter == nil {
            converter = AVAudioConverter(from: source.format, to: output)
            converter?.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            converter?.downmix = source.format.channelCount > output.channelCount
            if source.format.channelCount == 1 { converter?.channelMap = [0, 0] }
        }
        convertedItem = index
        return run(source)
    }

    /// What the converter still holds, as part of the track that was playing.
    private func flush() -> Chunk? {
        guard converter != nil else { return nil }
        defer { converter = nil }
        guard let tail = run(nil) else { return nil }
        return Chunk(
            buffer: tail, item: convertedItem, sourceFrame: .max,
            sourceRate: converter?.inputFormat.sampleRate ?? 0, skipped: [])
    }

    private func run(_ source: AVAudioPCMBuffer?) -> AVAudioPCMBuffer? {
        guard let converter else { return nil }
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(source?.frameLength ?? 0) * ratio) + 16_384
        guard let result = AVAudioPCMBuffer(
            pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var pending = source
        let isFlush = source == nil
        converter.convert(to: result, error: nil) { _, status in
            defer { pending = nil }
            status.pointee = pending != nil ? .haveData : isFlush ? .endOfStream : .noDataNow
            return pending
        }
        return result.frameLength > 0 ? result : nil
    }
}
