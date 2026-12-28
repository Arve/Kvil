import AVFAudio
import AudioToolbox
import CEBUR128
import CryptoKit
import Foundation

/// What the full pass finds out about one track (sections 9.1 and 9.2).
struct Measurement: Equatable, Sendable {
    /// SHA-256 of the encoded audio packets, without tags and artwork.
    var fingerprint: String
    /// Integrated Loudness in LUFS, Loudness Range in LU, Maximum True Peak in dBTP.
    var loudness: Double
    var range: Double
    var truePeak: Double
    var blocks: LoudnessBlocks
    /// Peak level of the left and right channel in turn, 20 times a second (VIN-011).
    var groove: Data
    /// Nil if the sound cannot be described, as in very short tracks.
    var sound: Sound?
}

/// The 400 ms blocks behind an Integrated Loudness, sorted into steps of 0.1 LU. Lets the combined
/// loudness of an album be found without reading its files again (NORM-026).
struct LoudnessBlocks: Equatable, Sendable {
    private static let floor = -70.0
    private static let steps = 1_000
    private(set) var counts: [Int: Int] = [:]

    mutating func add(_ loudness: Double) {
        guard loudness.isFinite, loudness >= Self.floor else { return }
        counts[min(Self.steps - 1, Int((loudness - Self.floor) * 10)), default: 0] += 1
    }

    mutating func add(_ other: LoudnessBlocks) { counts.merge(other.counts, uniquingKeysWith: +) }

    static func energy(_ step: Int) -> Double { pow(10, (floor + Double(step) / 10 + 0.05) / 10) }

    /// Gated as in ITU-R BS.1770: blocks more than 10 LU below the mean do not count.
    var integrated: Double? {
        let energy = Self.energy
        func mean(from threshold: Double) -> Double? {
            var (sum, count) = (0.0, 0)
            for (step, number) in counts where energy(step) >= threshold {
                sum += energy(step) * Double(number)
                count += number
            }
            return count > 0 ? sum / Double(count) : nil
        }
        return mean(from: 0).flatMap { mean(from: $0 / 10) }.map { 10 * log10($0) }
    }

    /// Pairs of step and count.
    var data: Data {
        var result = Data()
        for (step, count) in counts.sorted(by: { $0.key < $1.key }) {
            withUnsafeBytes(of: UInt32(step).littleEndian) { result.append(contentsOf: $0) }
            withUnsafeBytes(of: UInt32(count).littleEndian) { result.append(contentsOf: $0) }
        }
        return result
    }

    init() {}
    init(_ data: Data) {
        let values = data.withUnsafeBytes { bytes in
            (0..<bytes.count / 4).map {
                Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)))
            }
        }
        for i in stride(from: 0, to: values.count - 1, by: 2) { counts[values[i]] = values[i + 1] }
    }
}

enum MeasurementError: Error, Equatable {
    /// The file cannot be reached now. Nothing is known about its audio.
    case unavailable
    /// The audio cannot be measured. Trying again gives the same result.
    case failed(String)
}

/// Measures one file at its own sample rate (NORM-025) in a single read. Opens it read-only.
enum AudioMeasurer {
    static let grooveRate = 20

    static func measure(_ path: String) throws -> Measurement {
        try open(path) { try measure($0, $1, fingerprint($0, $1)) }
    }

    /// Only how the audio sounds, for tracks that already have their other values. Nil if that cannot
    /// be described.
    static func sound(_ path: String) throws -> Sound? {
        try open(path) { file, source in
            var analyzer: SoundAnalyzer?
            try decode(file, source) { _, rate, channels in
                analyzer = SoundAnalyzer(rate: Double(rate), channels: channels)
            } step: { samples, frames in
                analyzer?.add(samples, frames)
            }
            return analyzer?.finish()
        }
    }

    private static func open<Result>(
        _ path: String, _ body: (AudioFileID, Source) throws -> Result
    ) throws -> Result {
        let source = try Source(path)
        defer { withExtendedLifetime(source) {} }
        func open(as type: AudioFileTypeID) -> AudioFileID? {
            var file: AudioFileID?
            let status = AudioFileOpenWithCallbacks(
                Unmanaged.passUnretained(source).toOpaque(),
                { source, position, count, buffer, actual in
                    let source = Unmanaged<Source>.fromOpaque(source).takeUnretainedValue()
                    actual.pointee = UInt32(source.read(at: position, Int(count), into: buffer))
                    return source.failed ? kAudioFileUnspecifiedError : noErr
                }, nil,
                { Unmanaged<Source>.fromOpaque($0).takeUnretainedValue().size }, nil, type, &file)
            return status == noErr ? file : nil
        }
        // From the contents alone, macOS does not recognise an MP3 with loose bytes before the music.
        let isMP3 = (path as NSString).pathExtension.lowercased() == "mp3"
        if let file = open(as: 0) ?? (isMP3 ? open(as: kAudioFileMP3Type) : nil) {
            defer { AudioFileClose(file) }
            return try body(file, source)
        }
        guard !source.failed else { throw MeasurementError.unavailable }

        // By name, macOS also opens an MP3 wrapped as WAV behind its tags. Only such files are read twice.
        var opened: AudioFileID?
        let status = AudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, .readPermission, 0, &opened)
        do {
            guard status == noErr, let file = opened else {
                throw source.error("The file cannot be opened as audio")
            }
            defer { AudioFileClose(file) }
            return try body(file, source)
        } catch MeasurementError.failed(let reason) {
            // Here the drive may be lost without `source` noticing.
            guard FileManager.default.isReadableFile(atPath: path) else {
                throw MeasurementError.unavailable
            }
            throw MeasurementError.failed(reason)
        }
    }

    private static func fingerprint(_ file: AudioFileID, _ source: Source) throws -> String {
        var largest = UInt32(0)
        var size = UInt32(4)
        guard AudioFileGetProperty(file, kAudioFilePropertyPacketSizeUpperBound, &size, &largest) == noErr,
            largest > 0
        else { throw source.error("The file contains no readable audio") }
        let packets = max(1, 1_000_000 / largest)
        var buffer = [UInt8](repeating: 0, count: Int(packets * largest))
        var descriptions = [AudioStreamPacketDescription](
            repeating: AudioStreamPacketDescription(), count: Int(packets))
        var hash = SHA256()
        var position = Int64(0)
        while true {
            try Task.checkCancellation()
            var bytes = UInt32(buffer.count)
            var count = packets
            let status = AudioFileReadPacketData(
                file, false, &bytes, &descriptions, position, &count, &buffer)
            guard status == noErr || status == kAudioFileEndOfFileError else {
                throw source.error("The audio data cannot be read")
            }
            guard count > 0 else { break }
            hash.update(data: buffer[..<Int(bytes)])
            position += Int64(count)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func measure(
        _ file: AudioFileID, _ source: Source, _ fingerprint: String
    ) throws -> Measurement {
        var state: UnsafeMutablePointer<ebur128_state>?
        defer { if state != nil { ebur128_destroy(&state) } }
        var blocks = LoudnessBlocks()
        var groove: Groove?
        var analyzer: SoundAnalyzer?
        var (steps, step, channels) = (0, 0, 0)
        try decode(file, source) { reader, rate, count in
            let mode = EBUR128_MODE_I.rawValue | EBUR128_MODE_LRA.rawValue
                | EBUR128_MODE_TRUE_PEAK.rawValue
            state = ebur128_init(UInt32(count), UInt(rate), Int32(mode))
            guard state != nil else {
                throw MeasurementError.failed("This sample rate or number of channels cannot be measured.")
            }
            if count > 2 { mapChannels(reader, state!, count) }
            (step, channels) = (stepLength(rate), count)
            groove = Groove(rate: rate, channels: count)
            analyzer = SoundAnalyzer(rate: Double(rate), channels: count)
        } step: { samples, filled in
            guard ebur128_add_frames_float(state, samples, filled) == Int32(EBUR128_SUCCESS.rawValue)
            else { throw MeasurementError.failed("The loudness cannot be measured.") }
            groove?.add(samples, filled)
            analyzer?.add(samples, filled)
            guard filled == step else { return }
            steps += 1
            var momentary = 0.0
            if steps >= 4, ebur128_loudness_momentary(state, &momentary) == 0 { blocks.add(momentary) }
        }

        var (loudness, range, peak) = (0.0, 0.0, 0.0)
        guard ebur128_loudness_global(state, &loudness) == 0, ebur128_loudness_range(state, &range) == 0
        else { throw MeasurementError.failed("The loudness cannot be measured.") }
        for channel in 0..<channels {
            var value = 0.0
            if ebur128_true_peak(state, UInt32(channel), &value) == 0 { peak = max(peak, value) }
        }
        guard loudness.isFinite, peak > 0 else {
            throw MeasurementError.failed("Silent or very short, so it has no loudness.")
        }
        return Measurement(
            fingerprint: fingerprint, loudness: loudness, range: range, truePeak: 20 * log10(peak),
            blocks: blocks, groove: groove?.finish() ?? Data(), sound: analyzer?.finish())
    }

    /// The same 100 ms step as the loudness library, so that every block is seen.
    private static func stepLength(_ rate: Int) -> Int { (rate + 5) / 10 }

    /// Decodes the whole file. `start` gets the sample rate and the number of channels, and `step` the
    /// interleaved samples, 100 ms at a time.
    private static func decode(
        _ file: AudioFileID, _ source: Source, start: (ExtAudioFileRef, Int, Int) throws -> Void,
        step: ([Float], Int) throws -> Void
    ) throws {
        var wrapped: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(file, false, &wrapped) == noErr, let reader = wrapped else {
            throw source.error("The audio cannot be decoded")
        }
        defer { ExtAudioFileDispose(reader) }
        var native = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileGetProperty(reader, kExtAudioFileProperty_FileDataFormat, &size, &native) == noErr
        else { throw source.error("The audio cannot be decoded") }
        let (rate, channels) = (Int(native.mSampleRate), Int(native.mChannelsPerFrame))
        let frameBytes = UInt32(channels * 4)
        var client = AudioStreamBasicDescription(
            mSampleRate: native.mSampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: frameBytes,
            mFramesPerPacket: 1, mBytesPerFrame: frameBytes, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileSetProperty(reader, kExtAudioFileProperty_ClientDataFormat, size, &client) == noErr
        else { throw source.error("The audio cannot be decoded") }
        try start(reader, rate, channels)
        var declared = Int64(0)
        size = UInt32(MemoryLayout<Int64>.size)
        guard ExtAudioFileGetProperty(reader, kExtAudioFileProperty_FileLengthFrames, &size, &declared) == noErr
        else { throw source.error("The audio cannot be decoded") }

        let length = stepLength(rate)
        var samples = [Float](repeating: 0, count: length * channels)
        var decoded = 0
        while true {
            try Task.checkCancellation()
            var filled = 0
            while filled < length {  // A decoder may return less than asked.
                var frames = UInt32(length - filled)
                let status = samples.withUnsafeMutableBytes { bytes in
                    var list = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(
                            mNumberChannels: UInt32(channels), mDataByteSize: frames * frameBytes,
                            mData: bytes.baseAddress! + filled * Int(frameBytes)))
                    return ExtAudioFileRead(reader, &frames, &list)
                }
                guard status == noErr else { throw source.error("The audio is damaged") }
                if frames == 0 { break }
                filled += Int(frames)
            }
            guard filled > 0 else { break }
            try step(samples, filled)
            decoded += filled
            guard filled == length else { break }
        }

        // Some decoders stop at damaged data without an error. Encoders pad by far less than this.
        if Int(declared) - decoded > rate / 2 {
            let seconds = [decoded, Int(declared)].map { MeasuredValue.text(Double($0) / Double(rate)) }
            throw source.error("The audio is damaged. Only \(seconds[0]) of \(seconds[1]) seconds can be read")
        }
    }

    /// Surround channels weigh more, and the bass channel does not count.
    private static func mapChannels(
        _ reader: ExtAudioFileRef, _ state: UnsafeMutablePointer<ebur128_state>, _ channels: Int
    ) {
        var size = UInt32(0)
        guard
            ExtAudioFileGetPropertyInfo(reader, kExtAudioFileProperty_FileChannelLayout, &size, nil) == noErr,
            size > 0
        else { return }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { memory.deallocate() }
        guard ExtAudioFileGetProperty(reader, kExtAudioFileProperty_FileChannelLayout, &size, memory) == noErr
        else { return }
        let layout = AVAudioChannelLayout(layout: memory.assumingMemoryBound(to: AudioChannelLayout.self)).labels
        guard layout.count == channels else { return }
        // The only pair of surround channels counts as such, also when it is called "rear".
        let hasSides = layout.contains(kAudioChannelLabel_LeftSurround)
            || layout.contains(kAudioChannelLabel_LeftSideSurround)
        for (index, label) in layout.enumerated() {
            let role: channel =
                switch label {
                case kAudioChannelLabel_Left: EBUR128_LEFT
                case kAudioChannelLabel_Right: EBUR128_RIGHT
                case kAudioChannelLabel_Center, kAudioChannelLabel_Mono: EBUR128_CENTER
                case kAudioChannelLabel_LeftSurround, kAudioChannelLabel_LeftSideSurround:
                    EBUR128_LEFT_SURROUND
                case kAudioChannelLabel_RightSurround, kAudioChannelLabel_RightSideSurround:
                    EBUR128_RIGHT_SURROUND
                case kAudioChannelLabel_RearSurroundLeft:
                    hasSides ? EBUR128_Mp135 : EBUR128_LEFT_SURROUND
                case kAudioChannelLabel_RearSurroundRight:
                    hasSides ? EBUR128_Mm135 : EBUR128_RIGHT_SURROUND
                case kAudioChannelLabel_CenterSurround: EBUR128_Mp180
                default: EBUR128_UNUSED
                }
            ebur128_set_channel(state, UInt32(index), Int32(role.rawValue))
        }
    }
}

private struct Groove {
    let channels: Int
    let rate: Int
    private var data = Data()
    private var peaks: (Float, Float) = (0, 0)
    private var frame = 0
    private var points = 0

    init(rate: Int, channels: Int) {
        (self.rate, self.channels) = (rate, channels)
    }

    mutating func add(_ samples: [Float], _ frames: Int) {
        let right = channels > 1 ? 1 : 0
        samples.withUnsafeBufferPointer { samples in
            for i in 0..<frames {
                peaks.0 = max(peaks.0, abs(samples[i * channels]))
                peaks.1 = max(peaks.1, abs(samples[i * channels + right]))
                frame += 1
                // Counted from the start, so uneven rates do not drift.
                if frame * AudioMeasurer.grooveRate >= (points + 1) * rate { flush() }
            }
        }
    }

    private mutating func flush() {
        // The square root keeps quiet passages apart in one byte.
        for peak in [peaks.0, peaks.1] { data.append(UInt8((min(1, peak).squareRoot() * 255).rounded())) }
        peaks = (0, 0)
        points += 1
    }

    mutating func finish() -> Data {
        if frame * AudioMeasurer.grooveRate > points * rate { flush() }
        return data
    }
}

/// The file's bytes, read once.
private final class Source {
    let size: Int64
    private(set) var failed = false
    private let data: Data?
    private let handle: FileHandle

    init(_ path: String) throws {
        guard let handle = FileHandle(forReadingAtPath: path),
            let size = try? handle.seekToEnd(), (try? handle.seek(toOffset: 0)) != nil
        else { throw MeasurementError.unavailable }
        self.handle = handle
        self.size = Int64(size)
        // Larger files are read as needed instead of being held in memory.
        guard size <= 500_000_000 else {
            data = nil
            return
        }
        var data = Data(capacity: Int(size))
        while data.count < Int(size) {
            try Task.checkCancellation()
            guard let part = try? handle.read(upToCount: 4_000_000), !part.isEmpty else {
                throw MeasurementError.unavailable
            }
            data.append(part)
        }
        self.data = data
    }

    deinit { try? handle.close() }

    func read(at position: Int64, _ count: Int, into buffer: UnsafeMutableRawPointer) -> Int {
        let count = max(0, min(count, Int(size - position)))
        guard count > 0 else { return 0 }
        if let data {
            data.copyBytes(
                to: buffer.assumingMemoryBound(to: UInt8.self), from: Int(position)..<Int(position) + count)
            return count
        }
        let actual = pread(handle.fileDescriptor, buffer, count, off_t(position))
        if actual < 0 { failed = true }
        return max(0, actual)
    }

    /// Losing the drive partway says nothing about the audio.
    func error(_ reason: String) -> MeasurementError { failed ? .unavailable : .failed(reason + ".") }
}

extension AVAudioChannelLayout {
    /// What each channel is for, also for layouts that are only named by a tag.
    fileprivate var labels: [AudioChannelLabel] {
        var tag = layoutTag
        var size = UInt32(0)
        guard tag != kAudioChannelLayoutTag_UseChannelBitmap else { return [] }
        if tag == kAudioChannelLayoutTag_UseChannelDescriptions {
            return Self.labels(layout)
        }
        let specifier = UInt32(MemoryLayout<AudioChannelLayoutTag>.size)
        guard AudioFormatGetPropertyInfo(
            kAudioFormatProperty_ChannelLayoutForTag, specifier, &tag, &size) == noErr
        else { return [] }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { memory.deallocate() }
        guard AudioFormatGetProperty(
            kAudioFormatProperty_ChannelLayoutForTag, specifier, &tag, &size, memory) == noErr
        else { return [] }
        return Self.labels(memory.assumingMemoryBound(to: AudioChannelLayout.self))
    }

    private static func labels(_ layout: UnsafePointer<AudioChannelLayout>) -> [AudioChannelLabel] {
        let start = MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!
        let first = (UnsafeRawPointer(layout) + start)
            .assumingMemoryBound(to: AudioChannelDescription.self)
        return (0..<Int(layout.pointee.mNumberChannelDescriptions)).map { first[$0].mChannelLabel }
    }
}
