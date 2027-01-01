import AVFAudio
import Accelerate

/// How a track sounds, apart from how loud it is (`Specs/RECOMMENDATIONS.md`).
struct Sound: Equatable, Sendable {
    /// Raised when the numbers get another meaning, so that every track is analysed again.
    static let version = 3

    /// The order is that of the stored numbers. A change needs a new version.
    enum Feature: Int, CaseIterable {
        /// Share of the energy below 120 Hz, and how much it varies.
        case bass, bassSpread
        /// How hard the hits are, how far they stand out, and how much changes from moment to moment.
        case attack, punch, flux
        /// Hits per second.
        case busy
        /// Centre of the spectrum, and how much it looks like noise.
        case bright, brightSpread, flat, flatSpread
        /// How many of the twelve notes are in use, and how they change. Independent of the key.
        case notes, chordMoves, wanders, scale
        /// How fast bass and treble pulse, from slow to fast.
        case low0, low1, low2, low3, low4
        case high0, high1, high2, high3, high4
        /// Beats per minute, or 0 if there are too few hits, and how clear the beat is. May be half or
        /// double of what a listener would say.
        case tempo, beat
        /// Mean level in dB.
        case level
        case seconds
    }

    private(set) var values = [Float](repeating: 0, count: Feature.allCases.count)
    /// Other tempos that fit, the slowest first (META-032). Stored beside the numbers above.
    var likelyTempos: [Float] = []

    subscript(_ feature: Feature) -> Float {
        get { values[feature.rawValue] }
        set { values[feature.rawValue] = newValue }
    }

    var data: Data {
        values.reduce(into: Data()) { data, value in
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
    }

    /// The tempo that the user has chosen. The beat counts as clear, because the user has heard it.
    func with(tempo: Double?) -> Sound {
        guard let tempo else { return self }
        var sound = self
        sound[.tempo] = Float(tempo)
        sound[.beat] = max(self[.beat], 0.4)
        return sound
    }

    init() {}
    init?(_ data: Data) {
        guard data.count == values.count * 4 else { return nil }
        data.withUnsafeBytes { bytes in
            for i in values.indices {
                let bits = bytes.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                values[i] = Float(bitPattern: UInt32(littleEndian: bits))
            }
        }
    }
}

/// Finds the sound of one track while it is decoded. Keeps a summary of each moment, not the audio.
final class SoundAnalyzer {
    private static let rate = 22_050.0
    private static let bands = 30
    /// Moments are 10 ms apart.
    private static let hop = 220
    private static let perSecond = rate / Double(hop)
    /// The first hour is enough, and limits the memory used for very long files.
    private static let longest = Int(rate) * 3_600
    /// Moments quieter than this, against the whole track, are not described.
    private static let floor = Float(-45)

    private let native: AVAudioFormat
    private let mono: AVAudioFormat
    private let converter: AVAudioConverter
    private let output: AVAudioPCMBuffer
    private var input: AVAudioPCMBuffer
    private let channels: Int

    /// Samples at the lower rate that are still needed. `start` is the place of the first in the track.
    private var samples: [Float] = []
    private var start = 0
    private var count = 0
    private var energy = 0.0

    private let short = Spectrum(1_024)
    private let long = Spectrum(4_096)
    private let spans: [Range<Int>]
    private let ramp: [Float]
    private var nextMoment = 0
    private var level: [Float] = []
    private var bass: [Float] = []
    private var bright: [Float] = []
    private var flat: [Float] = []
    private var spectra: [Float] = []

    private let noteOf: [Double]
    private var nextChord = 0
    private var chord = [Double](repeating: 0, count: 12)
    private var chordParts = 0
    private var chords: [[Double]] = []

    /// Nil if the format cannot be converted.
    init?(rate: Double, channels: Int) {
        guard let native = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
            let mono = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1),
            let converter = AVAudioConverter(from: native, to: mono),
            let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 32_768),
            let input = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: AVAudioFrameCount(rate))
        else { return nil }
        (self.native, self.mono, self.converter) = (native, mono, converter)
        (self.output, self.input, self.channels) = (output, input, channels)

        // Evenly spaced as the ear hears it, from 30 Hz to 10 kHz.
        func mel(_ hertz: Double) -> Double { 2_595 * log10(1 + hertz / 700) }
        let width = Self.rate / 1_024
        let edges = (0...Self.bands).map { i in
            let place = mel(30) + (mel(10_000) - mel(30)) * Double(i) / Double(Self.bands)
            return max(1, Int((700 * (pow(10, place / 2_595) - 1) / width).rounded()))
        }
        spans = (0..<Self.bands).map { edges[$0]..<max(edges[$0] + 1, edges[$0 + 1]) }
        ramp = (0..<512).map { Float($0) * Float(width) }
        noteOf = (0..<2_048).map {
            $0 == 0 ? 0 : 12 * log2(Double($0) * Self.rate / 4_096 / 440) + 120
        }
    }

    /// Interleaved samples at the rate of the file.
    func add(_ interleaved: [Float], _ frames: Int) {
        guard count < Self.longest else { return }
        var done = 0
        while done < frames {
            let filled = Int(input.frameLength)
            let part = min(frames - done, Int(input.frameCapacity) - filled)
            let target = input.floatChannelData![0] + filled
            interleaved.withUnsafeBufferPointer { source in
                let first = source.baseAddress! + done * channels
                vDSP_vclr(target, 1, vDSP_Length(part))
                for channel in 0..<channels {
                    vDSP_vadd(target, 1, first + channel, channels, target, 1, vDSP_Length(part))
                }
            }
            var share = 1 / Float(channels)
            vDSP_vsmul(target, 1, &share, target, 1, vDSP_Length(part))
            input.frameLength += AVAudioFrameCount(part)
            done += part
            if input.frameLength == input.frameCapacity { convert(isLast: false) }
        }
    }

    private func convert(isLast: Bool) {
        // The converter runs the block before it returns, on this thread.
        nonisolated(unsafe) var waiting: AVAudioPCMBuffer? = input.frameLength > 0 ? input : nil
        while true {
            let status = converter.convert(to: output, error: nil) { _, status in
                if let next = waiting {
                    waiting = nil
                    status.pointee = .haveData
                    return next
                }
                status.pointee = isLast ? .endOfStream : .noDataNow
                return nil
            }
            let new = UnsafeBufferPointer(
                start: output.floatChannelData![0], count: Int(output.frameLength))
            if !new.isEmpty {
                samples.append(contentsOf: new)
                count += new.count
                energy += Double(vDSP.sumOfSquares(new))
                describe()
            }
            guard status == .haveData else { break }
        }
        input.frameLength = 0
    }

    /// Describes every moment that is complete, and forgets the samples before the next.
    private func describe() {
        samples.withUnsafeBufferPointer { samples in
            while nextMoment + 1_024 <= start + samples.count {
                describeMoment(samples.baseAddress! + nextMoment - start)
                nextMoment += Self.hop
            }
            while nextChord + 4_096 <= start + samples.count {
                describeChord(samples.baseAddress! + nextChord - start)
                nextChord += 2_048
            }
        }
        let unused = min(nextMoment, nextChord) - start
        if unused > 0 {
            samples.removeFirst(min(unused, samples.count))
            start += unused
        }
    }

    private func describeMoment(_ samples: UnsafePointer<Float>) {
        let power = short.power(samples)
        let width = Float(Self.rate / 1_024)
        let sum = vDSP.sum(power) + 1e-20
        level.append(sum)
        bass.append(vDSP.sum(power[1..<Int(120 / width) + 1]) / sum)
        bright.append(log2(max(50, vDSP.dot(power, ramp) / sum)))
        let middle = power[Int(200 / width)..<Int(8_000 / width)]
        let mean = vDSP.mean(middle) + 1e-20
        flat.append(10 * (vDSP.mean(vForce.log10(vDSP.add(mean * 1e-4, middle))) - log10(mean)))
        power.withUnsafeBufferPointer { power in
            for span in spans {
                var sum = Float(0)
                for bin in span { sum += power[bin] }
                spectra.append(sum)
            }
        }
    }

    private func describeChord(_ samples: UnsafePointer<Float>) {
        let power = long.power(samples)
        let width = Self.rate / 4_096
        let range = Int(110 / width)..<Int(2_000 / width)
        let top = vDSP.maximum(power[range])
        guard top > 1e-10 else { return }
        var notes = [Double](repeating: 0, count: 12)
        // Only peaks, placed between the bins, so that noise and the width of a bin count little.
        power.withUnsafeBufferPointer { power in
            for bin in range
            where power[bin] > top * 1e-3 && power[bin] > power[bin - 1] && power[bin] >= power[bin + 1] {
                let before = log(Double(power[bin - 1]) + 1e-20)
                let peak = log(Double(power[bin]) + 1e-20)
                let after = log(Double(power[bin + 1]) + 1e-20)
                let offset = 0.5 * (before - after) / (before - 2 * peak + after)
                let note = noteOf[bin] + 12 * log2((Double(bin) + offset) / Double(bin))
                // A quarter power keeps one strong note from hiding the others.
                notes[Int(note.rounded()) % 12] += pow(Double(power[bin]), 0.25)
            }
        }
        guard let notes = Self.normalized(notes) else { return }
        for i in 0..<12 { chord[i] += notes[i] }
        chordParts += 1
        guard chordParts == 11 else { return }  // About a second.
        if let whole = Self.normalized(chord) { chords.append(whole) }
        chord = [Double](repeating: 0, count: 12)
        chordParts = 0
    }

    // MARK: - The whole track

    /// Nil if the track is too short or too quiet to be described.
    func finish() -> Sound? {
        if count < Self.longest { convert(isLast: true) }
        let mean = energy / Double(max(1, count))
        let moments = level.count
        guard mean > 1e-10, moments > 400, chords.count > 5 else { return nil }
        // Volume is removed here.
        let scale = Float(1 / mean)
        level.toLogarithms(scale: scale, offset: 1e-12)
        vDSP.multiply(10, level, result: &level)
        spectra.toLogarithms(scale: 1e4 * scale, offset: 1)
        let heard = level.indices.filter { level[$0] > Self.floor }
        guard heard.count > 200 else { return nil }
        func spread(_ values: [Float], _ share: Double) -> Float {
            values.quantile(1 - share) - values.quantile(share)
        }

        var sound = Sound()
        let flux = rises(0..<Self.bands).map { $0 / Float(Self.bands) }
        let (hits, onsets) = findHits(flux)
        let (heardBass, heardBright) = (heard.map { bass[$0] }, heard.map { bright[$0] })
        let (heardFlat, heardFlux) = (heard.map { flat[$0] }, heard.map { flux[$0] })
        sound[.bass] = heardBass.quantile(0.5)
        sound[.bassSpread] = spread(heardBass, 0.1)
        sound[.attack] = hits.quantile(0.75)
        sound[.flux] = heardFlux.quantile(0.5)
        sound[.punch] = heardFlux.quantile(0.95) - sound[.flux]
        sound[.busy] = Float(Double(hits.count) / (Double(heard.count) / Self.perSecond))
        sound[.bright] = heardBright.quantile(0.5)
        sound[.brightSpread] = spread(heardBright, 0.25)
        sound[.flat] = heardFlat.quantile(0.5)
        sound[.flatSpread] = spread(heardFlat, 0.25)
        describeHarmony(&sound)
        for (i, share) in pulses(0..<5).enumerated() {
            sound.set(Sound.Feature.low0.rawValue + i, share)
        }
        for (i, share) in pulses(14..<Self.bands).enumerated() {
            sound.set(Sound.Feature.high0.rawValue + i, share)
        }
        if Double(sound[.busy]) > 0.3 { (sound[.tempo], sound[.beat], sound.likelyTempos) = findTempo(onsets, busy: sound[.busy]) }
        sound[.level] = Float(10 * log10(mean))
        sound[.seconds] = Float(Double(count) / Self.rate)
        return sound.values.allSatisfy(\.isFinite) ? sound : nil
    }

    /// How much the bands have risen in 20 ms.
    private func rises(_ bands: Range<Int>) -> [Float] {
        var result = [Float](repeating: 0, count: level.count)
        spectra.withUnsafeBufferPointer { spectra in
            for moment in 2..<result.count {
                let (now, before) = (moment * Self.bands, (moment - 2) * Self.bands)
                var sum = Float(0)
                for band in bands { sum += max(0, spectra[now + band] - spectra[before + band]) }
                result[moment] = sum
            }
        }
        return result
    }

    /// The strength of each hit, and how much every moment rises above its surroundings.
    private func findHits(_ flux: [Float]) -> (hits: [Float], onsets: [Float]) {
        let reach = 40
        var sums = [0.0]
        sums.reserveCapacity(flux.count + 1)
        for value in flux { sums.append(sums.last! + Double(value)) }
        var hits: [Float] = []
        var last = -10
        var onsets = [Float](repeating: 0, count: flux.count)
        for i in 3..<flux.count - 3 {
            let (from, to) = (max(0, i - reach), min(flux.count, i + reach + 1))
            let mean = Float((sums[to] - sums[from]) / Double(to - from))
            onsets[i] = max(0, flux[i] - mean)
            guard flux[i] > mean * 1.4 + 0.03, level[i] > Self.floor, i - last >= 5,
                flux[i] >= flux[i - 1], flux[i] >= flux[i - 2], flux[i] >= flux[i - 3],
                flux[i] > flux[i + 1], flux[i] >= flux[i + 2], flux[i] >= flux[i + 3]
            else { continue }
            hits.append(flux[i])
            last = i
        }
        return (hits, onsets)
    }

    /// From how well eight seconds at a time repeat themselves after a beat.
    private func findTempo(_ onsets: [Float], busy: Float) -> (tempo: Float, beat: Float, likely: [Float]) {
        let (delays, window) = (440, 800)
        var repetition = [Double](repeating: 0, count: delays)
        var windows = 0
        for from in stride(from: 0, to: onsets.count - window - delays, by: window / 2) {
            let part = onsets[from..<from + window + delays]
            let centred = vDSP.add(-vDSP.mean(part), part)
            var result = [Float](repeating: 0, count: delays)
            vDSP_conv(
                centred, 1, centred, 1, &result, 1, vDSP_Length(delays), vDSP_Length(window))
            guard result[0] > 1e-6 else { continue }
            for i in 0..<delays { repetition[i] += Double(result[i] / result[0]) }
            windows += 1
        }
        guard windows > 0 else { return (0, 0, []) }
        // Smoothed, so that a sharp peak between two moments is not missed.
        let weights = [1.0, 6, 15, 20, 15, 6, 1]
        var smooth = repetition
        for i in 3..<delays - 3 {
            smooth[i] = weights.indices.reduce(0) { $0 + weights[$1] * repetition[i + $1 - 3] } / 64
        }
        func value(_ values: [Double], _ delay: Double) -> Double {
            let i = Int(delay)
            guard i + 1 < delays else { return 0 }
            return (values[i] + (delay - Double(i)) * (values[i + 1] - values[i])) / Double(windows)
        }
        func strength(_ delay: Double) -> Double { value(smooth, delay) }
        /// How well the music repeats after one, two and four beats, and within a beat. Three parts of a
        /// beat also count, or triplets would seem to have another tempo.
        func shortFit(_ tempo: Double) -> Double {
            let delay = 60 * Self.perSecond / tempo
            let parts = max(strength(delay / 2), 0.4 * (strength(delay / 3) + strength(2 * delay / 3)))
            return strength(delay) + 0.5 * strength(2 * delay) + 0.3 * parts
        }
        func fit(_ tempo: Double) -> Double { shortFit(tempo) + strength(4 * 60 * Self.perSecond / tempo) }
        func beat(_ tempo: Double) -> Double { strength(60 * Self.perSecond / tempo) }
        /// The best within 2 % of a tempo.
        func peak(near tempo: Double, _ fit: (Double) -> Double) -> (tempo: Double, score: Double) {
            var best = (tempo: tempo, score: fit(tempo))
            for step in -10...10 {
                let near = tempo * (1 + 0.002 * Double(step))
                let score = fit(near)
                if score > best.score { best = (near, score) }
            }
            return best
        }
        var best = (tempo: 0.0, score: -Double.infinity)
        var tempo = 45.0
        while tempo <= 200 {
            // Common tempos are likelier. This chooses between half and double.
            let score = fit(tempo) * exp(-0.5 * pow(log2(tempo / 110), 2) / 0.8)
            if score > best.score { best = (tempo, score) }
            tempo *= 1.004
        }
        // Tempos that are easily confused with it are compared only by how well they fit. Below 55,
        // four beats are longer than what is compared.
        let first = best.tempo
        best.score = fit(first)
        for ratio in [2.0 / 3, 3.0 / 4, 4.0 / 3, 3.0 / 2] {
            tempo = first * ratio * 0.98
            while tempo <= first * ratio * 1.02 {
                if (55...200).contains(tempo), fit(tempo) > best.score { best = (tempo, fit(tempo)) }
                tempo *= 1.004
            }
        }
        // A longer pattern can fit better than the beat in it. It is not the tempo if the music hardly
        // repeats after one of its beats, compared with the faster one.
        let faster = peak(near: best.tempo * 1.5, fit)
        if faster.tempo <= 200, beat(best.tempo) < 0.7 * beat(faster.tempo), faster.score >= 0.8 * fit(best.tempo) {
            best = faster
        }
        var clear = value(repetition, 60 * Self.perSecond / best.tempo)
        // Many count the quick notes when the beat is slow and the music is not calm, two or three to a beat.
        // Rather too fast than too slow: the user can choose another. The beat is as clear as before.
        if best.tempo < 88, busy >= 4 {
            let (double, triple) = (peak(near: best.tempo * 2, shortFit), peak(near: best.tempo * 3, shortFit))
            let faster = triple.score > double.score ? triple : double
            if faster.tempo <= 200 {
                best = faster
                clear = max(clear, value(repetition, 60 * Self.perSecond / best.tempo))
            }
        }

        // What other listeners might say. Without the four beats, which are too long for slow tempos.
        let enough = 0.7 * shortFit(best.tempo)
        var others: [(tempo: Double, score: Double)] = []
        for ratio in [1.0 / 3, 2.0 / 3, 3.0 / 4, 4.0 / 3, 3.0 / 2, 3.0] {
            let other = peak(near: best.tempo * ratio, shortFit)
            if (30...300).contains(other.tempo), other.score > 0, other.score >= enough { others.append(other) }
        }
        others.sort { $0.score > $1.score }
        let likely = [best.tempo / 2, best.tempo * 2] + others.prefix(3).map(\.tempo)
        return (Float(best.tempo), Float(max(clear, 0)), likely.sorted().map { Float($0) })
    }

    /// The share of the movement in some bands that is slow, faster and so on.
    private func pulses(_ bands: Range<Int>) -> [Float] {
        let rises = rises(bands)
        let spectrum = Spectrum(512)
        var sum = [Float](repeating: 0, count: 256)
        for from in stride(from: 0, through: rises.count - 512, by: 256) {
            let part = rises[from..<from + 512]
            vDSP.add(sum, spectrum.power(vDSP.add(-vDSP.mean(part), part)), result: &sum)
        }
        let width = Self.perSecond / 512
        let edges = [0.6, 1.5, 3, 5, 8, 16].map { Int(($0 / width).rounded()) }
        let parts = (0..<5).map { vDSP.sum(sum[edges[$0]..<edges[$0 + 1]]) }
        let all = vDSP.sum(parts) + 1e-15
        return parts.map { ($0 / all).squareRoot() }
    }

    private func describeHarmony(_ sound: inout Sound) {
        /// High when many notes share the time.
        func variety(_ notes: [Double]) -> Float {
            let sum = notes.reduce(0, +)
            return Float(-notes.reduce(0) { $0 + ($1 > 0 ? $1 / sum * log2($1 / sum) : 0) })
        }
        func distance(_ a: [Double], _ b: [Double]) -> Float {
            Float(1 - zip(a, b).reduce(0) { $0 + $1.0 * $1.1 })
        }
        let sum = chords.reduce(into: [Double](repeating: 0, count: 12)) { sum, chord in
            for i in 0..<12 { sum[i] += chord[i] }
        }
        guard let typical = Self.normalized(sum) else { return }
        sound[.notes] = chords.map(variety).quantile(0.5)
        sound[.chordMoves] = zip(chords.dropFirst(), chords).map(distance).quantile(0.5)
        sound[.wanders] = chords.map { distance($0, typical) }.quantile(0.5)
        sound[.scale] = variety(typical)
    }

    private static func normalized(_ values: [Double]) -> [Double]? {
        let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? values.map { $0 / length } : nil
    }
}

extension Sound {
    fileprivate mutating func set(_ index: Int, _ value: Float) { values[index] = value }
}

extension [Float] {
    /// In place, because the spectra of long tracks take much memory.
    fileprivate mutating func toLogarithms(scale: Float, offset: Float) {
        var (scale, offset, length) = (scale, offset, Int32(count))
        withUnsafeMutableBufferPointer { values in
            let start = values.baseAddress!
            vDSP_vsmsa(start, 1, &scale, &offset, start, 1, vDSP_Length(values.count))
            vvlog10f(start, start, &length)
        }
    }

    /// The value that this share of the others are below.
    fileprivate func quantile(_ share: Double) -> Float {
        guard !isEmpty else { return 0 }
        let sorted = vDSP.sorted(self)
        let place = share * Double(count - 1)
        let i = Int(place)
        guard i + 1 < count else { return sorted[i] }
        return sorted[i] + Float(place - Double(i)) * (sorted[i + 1] - sorted[i])
    }
}

extension vDSP {
    fileprivate static func sorted(_ values: [Float]) -> [Float] {
        var values = values
        vDSP.sort(&values, sortOrder: .ascending)
        return values
    }
}

/// The power of each frequency in a short piece of audio.
private final class Spectrum {
    private let size: Int
    private let transform: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var result: [Float]

    /// The size must be a power of two.
    init(_ size: Int) {
        self.size = size
        transform = vDSP.FFT(
            log2n: vDSP_Length(size.trailingZeroBitCount), radix: .radix2,
            ofType: DSPSplitComplex.self)!
        window = vDSP.window(
            ofType: Float.self, usingSequence: .hanningDenormalized, count: size,
            isHalfWindow: false)
        windowed = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        (imaginary, result) = (real, real)
    }

    func power(_ samples: UnsafePointer<Float>) -> [Float] {
        let half = vDSP_Length(size / 2)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(size))
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(
                    realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz(
                        $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, half)
                }
                transform.forward(input: split, output: &split)
                split.imagp[0] = 0  // Holds the highest frequency, which is not used.
                vDSP_zvmags(&split, 1, &result, 1, half)
            }
        }
        var scale = 1 / Float(size * size)
        vDSP_vsmul(result, 1, &scale, &result, 1, half)
        return result
    }
}
