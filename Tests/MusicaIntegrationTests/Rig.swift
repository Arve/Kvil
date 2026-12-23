import AVFoundation
import Foundation
import MusicaLibrary
import Testing

@testable import MusicaPlayback
@testable import MusicaUI

/// The whole app without windows or audio devices: a folder of synthetic files, a real library and
/// a real player.
@MainActor
final class Rig {
    let folder: URL
    let model: LibraryModel
    let output: MemoryOutput
    let devices = PretendDevices()
    let player: Player
    private let suite = "musica-test-\(UUID())"

    init(rates: Set<Double> = []) throws {
        let raw = FileManager.default.temporaryDirectory.appending(path: "musica-\(UUID())")
        try FileManager.default.createDirectory(
            at: raw.appending(path: "music"), withIntermediateDirectories: true)
        folder = URL(fileURLWithPath: String(cString: realpath(raw.path, nil)))
        model = LibraryModel(
            databaseURL: folder.appending(path: "db/Library.sqlite"),
            defaults: UserDefaults(suiteName: suite)!)
        output = MemoryOutput(rates: rates)
        player = Player(
            sink: output.sink(), devices: devices, defaults: UserDefaults(suiteName: suite)!,
            settleTime: .milliseconds(100))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Scans `music` and waits until `count` tracks are in the library.
    func scan(_ count: Int) async {
        await model.start()
        model.addFolders([folder.appending(path: "music")])
        #expect(
            await eventually { self.model.snapshot.trackCount == count && self.model.snapshot.scan == nil })
    }

    func albums(_ title: String) -> [LibraryAlbum] { model.albums.filter { $0.title == title } }

    func playable(_ title: String, picked: String? = nil) async throws -> PlayableAlbum {
        let album = try #require(albums(title).first)
        let tracks = await model.tracks(album)
        let id = tracks.first { picked != nil && $0.path.hasSuffix(picked!) }?.id
        return PlaybackText.playable(album, tracks, picked: id)
    }

    func waitForEnd() async { #expect(await eventually { self.player.state == .stopped }) }

    // MARK: - Files

    func file(_ relative: String) throws -> URL {
        let url = folder.appending(path: "music/" + relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    /// A tagged AIFF of a constant level, so that what plays can be told from the level alone.
    func level(
        _ relative: String, _ level: Float, frames: Int = 22_050, _ tags: [String: String]
    ) throws {
        try aiff([Float](repeating: level, count: frames), tags).write(to: file(relative))
    }

    /// Frames of an endless tone in any format macOS can write. Consecutive ranges join exactly.
    func tone(
        _ relative: String, _ settings: [String: Any], _ range: Range<Int>, rate: Double = 44_100
    ) throws {
        try samples(relative, settings, rate: rate, [
            range.map { toneSample($0, rate) }, range.map { toneSample($0, rate) },
        ])
    }

    func samples(
        _ relative: String, _ settings: [String: Any], rate: Double = 44_100, _ data: [[Float]]
    ) throws {
        let tag = data.count == 6 ? kAudioChannelLayoutTag_MPEG_5_1_A : kAudioChannelLayoutTag_Stereo
        let layout = AVAudioChannelLayout(layoutTag: tag)!
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(data[0].count))!
        buffer.frameLength = UInt32(data[0].count)
        for (channel, values) in data.enumerated() {
            buffer.floatChannelData![channel].update(from: values, count: values.count)
        }
        var settings = settings
        settings[AVSampleRateKey] = rate
        settings[AVNumberOfChannelsKey] = data.count
        settings[AVChannelLayoutKey] = Data(
            bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size)
        try AVAudioFile(forWriting: file(relative), settings: settings).write(from: buffer)
    }
}

func toneSample(_ frame: Int, _ rate: Double) -> Float {
    Float(sin(2 * .pi * 440 * Double(frame) / rate) * 0.25)
}

/// Waits up to 20 seconds for a condition.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<2_000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

func tags(
    _ album: String?, _ number: Int, artist: String = "Jan", albumArtist: String? = "Jan",
    title: String? = nil
) -> [String: String] {
    var tags = ["TRCK": "\(number)", "TIT2": title ?? "Track \(number)", "TPE1": artist]
    tags["TALB"] = album
    tags["TPE2"] = albumArtist
    return tags
}

/// 16-bit mono AIFF at 44.1 kHz with ID3 tags.
private func aiff(_ samples: [Float], _ tags: [String: String]) -> Data {
    func be32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    func be16(_ value: Int) -> Data {
        withUnsafeBytes(of: Int16(truncatingIfNeeded: value).bigEndian) { Data($0) }
    }
    func synchsafe(_ value: Int) -> Data { Data([21, 14, 7, 0].map { UInt8(value >> $0 & 0x7F) }) }
    func chunk(_ id: String, _ body: Data) -> Data {
        Data(id.utf8) + be32(body.count) + body + (body.count % 2 == 1 ? Data([0]) : Data())
    }
    let rate = Data([0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0])
    let sound = samples.map { Int16($0 * 32_768).bigEndian }.withUnsafeBytes { Data($0) }
    var id3 = Data()
    for (key, value) in tags.sorted(by: { $0.key < $1.key }) {
        let text = Data([3]) + Data(value.utf8)
        id3 += Data(key.utf8) + synchsafe(text.count) + be16(0) + text
    }
    let body =
        chunk("COMM", be16(1) + be32(samples.count) + be16(16) + rate)
        + chunk("SSND", be32(0) + be32(0) + sound)
        + chunk("ID3 ", Data("ID3".utf8) + Data([4, 0, 0]) + synchsafe(id3.count) + id3)
    return Data("FORM".utf8) + be32(body.count + 4) + Data("AIFF".utf8) + body
}
