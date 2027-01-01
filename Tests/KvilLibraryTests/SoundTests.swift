import AVFAudio
import Foundation
import Testing

@testable import KvilLibrary

private let rate = 44_100

/// Writes one channel of synthetic audio, or two.
private func write(_ folder: TestFolder, _ name: String, _ channels: [[Float]]) throws -> String {
    let url = folder.file(name)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let format = AVAudioFormat(
        standardFormatWithSampleRate: Double(rate), channels: UInt32(channels.count))!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(channels[0].count))!
    buffer.frameLength = buffer.frameCapacity
    for (i, samples) in channels.enumerated() {
        buffer.floatChannelData![i].update(from: samples, count: samples.count)
    }
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 24,
        AVSampleRateKey: rate, AVNumberOfChannelsKey: channels.count,
    ]
    try AVAudioFile(forWriting: url, settings: settings).write(from: buffer)
    return url.path
}

private func tone(_ frequencies: [Double], seconds: Int, level: Float = 0.1) -> [Float] {
    (0..<seconds * rate).map { i in
        frequencies.reduce(0) { $0 + level * Float(sin(2 * .pi * $1 * Double(i) / Double(rate))) }
    }
}

/// Short bursts of noise over a faint tone.
private func beat(_ tempo: Double, seconds: Int, level: Float = 0.5) -> [Float] {
    var state = UInt32(1)
    let gap = Double(rate) * 60 / tempo
    return (0..<seconds * rate).map { i in
        state = state &* 1_664_525 &+ 1_013_904_223
        let since = Double(i).truncatingRemainder(dividingBy: gap)
        let noise = Float(state >> 16) / 32_768 - 1
        return level * (noise * Float(exp(-since / 800)) + 0.02 * sin(Float(i) * 0.06))
    }
}

/// Short bursts of noise at these places in a bar, counted in beats, with these strengths.
private func rhythm(_ tempo: Double, _ bar: [(place: Double, strength: Float)], beats: Double, seconds: Int) -> [Float] {
    var state = UInt32(1)
    var samples = (0..<seconds * rate).map { 0.01 * sin(Float($0) * 0.06) }
    let beat = Double(rate) * 60 / tempo
    for number in 0..<Int(Double(samples.count) / (beat * beats)) + 1 {
        for hit in bar {
            let first = Int((Double(number) * beats + hit.place) * beat)
            for i in first..<max(first, min(first + 6_000, samples.count)) {
                state = state &* 1_664_525 &+ 1_013_904_223
                let noise = Float(state >> 16) / 32_768 - 1
                samples[i] += 0.4 * hit.strength * noise * Float(exp(-Double(i - first) / 800))
            }
        }
    }
    return samples
}

struct SoundTests {
    private func sound(_ channels: [[Float]]) throws -> Sound {
        let folder = try TestFolder()
        return try #require(try AudioMeasurer.sound(write(folder, "a.wav", channels)))
    }

    @Test("REC-002: volume does not change how a track sounds")
    func volume() throws {
        let (loud, quiet) = (
            try sound([beat(120, seconds: 12)]), try sound([beat(120, seconds: 12, level: 0.05)]))
        #expect(abs(loud[.level] - quiet[.level] - 20) < 0.1)
        for feature in Sound.Feature.allCases where feature != .level {
            #expect(abs(loud[feature] - quiet[feature]) < 0.02 * max(1, abs(loud[feature])))
        }
    }

    @Test("REC-002: a steady beat is found, where half and double count as the same", arguments: [80.0, 120, 150])
    func tempo(expected: Double) throws {
        let sound = try sound([beat(expected, seconds: 20)])
        let octaves = log2(Double(sound[.tempo]) / expected)
        #expect(abs(octaves - octaves.rounded()) < 0.03)
        #expect(sound[.beat] > 0.5)
        #expect(abs(Double(sound[.busy]) - expected / 60) < 0.3)
    }

    /// Half and double are allowed, but not three quarters or other parts of the tempo.
    private func expectTempo(_ expected: Double, _ samples: [Float]) throws {
        let found = Double(try sound([samples])[.tempo])
        #expect(found > 0)
        let octaves = log2(found / expected)
        #expect(abs(octaves - octaves.rounded()) < 0.03, "\(found) instead of \(expected)")
    }

    // Not at 100: even triplets there are heard as 150, as before (`Specs/RECOMMENDATIONS.md`).
    @Test("REC-002: triplets do not make the tempo three quarters of what it is", arguments: [126.0, 150])
    func triplets(tempo: Double) throws {
        let bar: [(Double, Float)] = [(0, 1), (1.0 / 3, 0.5), (2.0 / 3, 0.5)]
        try expectTempo(tempo, rhythm(tempo, bar, beats: 1, seconds: 30))
    }

    @Test("REC-002: dotted rhythms do not change the tempo", arguments: [100.0, 126, 150])
    func dotted(tempo: Double) throws {
        let bar: [(Double, Float)] = [(0, 1), (0.75, 0.8), (1.5, 0.8)]
        try expectTempo(tempo, rhythm(tempo, bar, beats: 2, seconds: 30))
    }

    @Test("REC-002: a pattern of three beats is not taken for the tempo", arguments: [[0, 2, 4, 6], [0, 2, 4, 6, 7, 8]])
    func longPattern(notes: [Int]) throws {
        let bar = notes.map { (Double($0), Float(1)) }
        try expectTempo(165, rhythm(165, bar, beats: 12, seconds: 24))
    }

    /// Four notes a beat, so 60 beats a minute are 4 hits a second.
    @Test(
        "REC-002: a slow tempo in busy music becomes double, or triple in triplets, but not above 200",
        arguments: [
            (75, false, 150), (86, false, 172), (90, false, 90), (58, true, 58), (62, true, 186), (75, true, 75),
        ] as [(Double, Bool, Double)])
    func busyMusic(tempo: Double, triplets: Bool, expected: Double) throws {
        let bar: [(Double, Float)] =
            triplets
            ? [(0, 1), (1.0 / 3, 0.4), (2.0 / 3, 0.4), (5.0 / 6, 0.3)] : [(0, 1), (0.25, 0.3), (0.5, 0.3), (0.75, 0.3)]
        let sound = try sound([rhythm(tempo, bar, beats: 1, seconds: 30)])
        #expect(abs(Double(sound[.busy]) / (tempo * 4 / 60) - 1) < 0.02)
        #expect(abs(Double(sound[.tempo]) / expected - 1) < 0.02, "\(sound[.tempo]) instead of \(expected)")
        #expect(sound[.beat] >= TrackMeasurements.clearBeat)
        // The slow tempo can still be chosen.
        #expect((sound.likelyTempos + [sound[.tempo]]).contains { abs(Double($0) / tempo - 1) < 0.02 })
    }

    @Test("META-032: half, double and a third are offered, the slowest first, and stored with the track")
    func likelyTempos() async throws {
        // Six quick notes, accented as two beats of three.
        let bar: [(Double, Float)] = [(0, 1), (1, 0.4), (2, 0.4), (3, 0.8), (4, 0.4), (5, 0.4)]
        let folder = try TestFolder()
        _ = try write(folder, "music/A/1.wav", [rhythm(150, bar, beats: 6, seconds: 24)])
        let library = try Library(databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let id = try #require(try await library.tracks().first?.id)
        let tempo = try await library.tempo(id)
        let measured = try #require(tempo.measured)
        #expect(tempo.likely == tempo.likely.sorted() && (2...5).contains(tempo.likely.count))
        for part in [0.5, 2] { #expect(tempo.likely.contains { abs($0 / (measured * part) - 1) < 0.001 }) }
        // The quick notes and the beat are both there.
        for wanted in [150.0, 50] {
            #expect((tempo.likely + [measured]).contains { abs($0 / wanted - 1) < 0.03 }, "\(wanted) is not in \(tempo)")
        }
        // The choice is kept when the track is analysed again, and the file is as it was.
        let file = try Data(contentsOf: folder.file("music/A/1.wav"))
        await library.setTempo(id, 50)
        try await library.store.forgetSounds()
        #expect(try await library.tempo(id) == TrackTempo(chosen: 50))
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.tempo(id) == TrackTempo(measured: measured, likely: tempo.likely, chosen: 50))
        #expect(try Data(contentsOf: folder.file("music/A/1.wav")) == file)
        await library.setTempo(id, nil)
        #expect(try await library.tempo(id) == tempo)
    }

    @Test("META-032: a chosen tempo is found in searches and followed by the pictures, also without a clear beat")
    func chosenTempo() async throws {
        let folder = try TestFolder()
        for name in ["1", "2"] { _ = try write(folder, "music/A/\(name).wav", [beat(120, seconds: 20)]) }
        let library = try Library(databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let id = try #require(try await library.tracks().first?.id)
        #expect(try await library.search("kind:track bpm:77").tracks.isEmpty)
        let (sounds, search) = (try await library.store.soundState(), try await library.store.measurementState())
        let before = try #require(await library.characters([id])[id])
        await library.setTempo(id, 77)
        #expect(try await library.search("kind:track bpm:77").tracks.map(\.key) == ["track:\(id)"])
        #expect(try await library.store.soundState() != sounds)
        #expect(try await library.store.measurementState() != search)
        #expect(try #require(await library.characters([id])[id]).pace < before.pace)
        let album = try #require(try await library.store.albumSounds().first { $0.sounds.count == 2 })
        #expect(album.sounds.map { $0[.tempo] }.contains(77))
        // Another choice is noticed too, and impossible ones are refused.
        await library.setTempo(id, 78)
        #expect(try await library.search("kind:track bpm:78").tracks.count == 1)
        for odd in [0, -5, 19.9, 401, .nan, .infinity] { await library.setTempo(id, odd) }
        #expect(try await library.tempo(id).chosen == 78)

        var unclear = Sound()
        (unclear[.tempo], unclear[.beat]) = (95, 0.02)
        #expect(unclear.with(tempo: nil) == unclear)
        let stored = StoredMeasurement(track: 1, loudness: -20, sound: unclear.with(tempo: 142))
        #expect(await TrackMeasurements.all([stored])[1]?.bpm == 142)
    }

    @Test("SRCH-011, REC-002: tracks that are analysed again are noticed")
    func analysedAgain() async throws {
        let folder = try TestFolder()
        _ = try write(folder, "music/A/1.wav", [beat(120, seconds: 12)])
        let library = try Library(databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        try await library.store.makeSoundsOld()
        let (sounds, search) = (try await library.store.soundState(), try await library.store.measurementState())
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.store.soundState() != sounds)
        #expect(try await library.store.measurementState() != search)
    }

    @Test("REC-002: eighth notes are not taken for triplets", arguments: [84.0, 100, 126, 150])
    func eighths(tempo: Double) throws {
        let bar: [(Double, Float)] = [(0, 1), (0.5, 0.7), (1, 0.8), (1.5, 0.7)]
        try expectTempo(tempo, rhythm(tempo, bar, beats: 2, seconds: 30))
    }

    @Test("REC-002: bass, brightness, noise and harmony are told apart")
    func character() throws {
        let deep = try sound([tone([50, 65, 80, 95, 220], seconds: 10)])
        let high = try sound([tone([1_500, 5_000], seconds: 10)])
        #expect(deep[.bass] > 0.4 && high[.bass] < 0.01)
        #expect(high[.bright] > deep[.bright] + 2)
        let note = try sound([tone([440], seconds: 10)])
        let chord = try sound([tone([262, 330, 392, 494], seconds: 10)])
        #expect(chord[.notes] > note[.notes] + 1)
        // A steady tone has no hits, so it has no tempo either.
        #expect(note[.busy] < 0.3 && note[.tempo] == 0)
        #expect(try sound([beat(300, seconds: 10)])[.flat] > note[.flat])
    }

    @Test("The same music in one and two channels sounds the same, and is stored exactly")
    func channels() throws {
        let music = beat(100, seconds: 10)
        let (one, two) = (try sound([music]), try sound([music, music]))
        for (a, b) in zip(one.values, two.values) { #expect(abs(a - b) < 0.01 * max(1, abs(a))) }
        #expect(Sound(one.data) == one)
        #expect(Sound(Data([1, 2, 3])) == nil)
    }

    @Test("Very short tracks have no sound, but are measured")
    func short() throws {
        let folder = try TestFolder()
        let measurement = try AudioMeasurer.measure(write(folder, "a.wav", [tone([440], seconds: 2)]))
        #expect(measurement.sound == nil && measurement.loudness < 0)
    }
}

struct SoundPassTests {
    private func library(_ folder: TestFolder) throws -> Library {
        try Library(databaseURL: folder.databaseURL, monitorsFolders: false, measuresLoudness: true)
    }

    @Test("D-079: tracks measured before are read once more, for the sound only, and never changed")
    func upgrade() async throws {
        let folder = try TestFolder()
        _ = try write(folder, "music/A/1.wav", [beat(120, seconds: 8)])
        _ = try write(folder, "music/A/2.wav", [tone([440], seconds: 2)])  // Too short to describe.
        let before = try folder.contents("music")
        var ids: [Int64] = []
        var measured: [Double] = []
        do {
            let library = try library(folder)
            await library.addRoot(folder.file("music"))
            await library.waitUntilIdle()
            #expect(await library.filesMeasured == 2)  // Both at once, for new tracks.
            ids = try await library.tracks().map(\.id)
            #expect(try await library.store.sound(ids[0]) != nil)
            #expect(try await library.store.loudnessStatus().soundWaiting == 0)
            // As it was before Kvil could analyse the sound.
            try await library.store.forgetSounds()
            measured = try await library.store.measuredAt()
        }
        let library = try library(folder)
        await library.setMeasuringPaused(true)
        #expect(try await library.store.loudnessStatus().soundWaiting == 2)
        await library.setMeasuringPaused(false)
        await library.waitUntilIdle()
        #expect(await library.filesMeasured == 2)
        #expect(try await library.store.sound(ids[0]) != nil)
        #expect(try await library.store.sound(ids[1]) == nil)
        let status = try await library.store.loudnessStatus()
        #expect(status.soundWaiting == 0 && status.measured == 2 && status.failureCount == 0)
        #expect(try await library.store.measuredAt() == measured)
        #expect(try folder.contents("music") == before)

        // Nothing is left, so nothing is read again.
        await library.rescan()
        await library.waitUntilIdle()
        #expect(await library.filesMeasured == 2)
    }

    @Test("LIB-014: everything is read and measured again on request, also after a restart, and choices are kept")
    func everythingAgain() async throws {
        let folder = try TestFolder()
        for name in ["1", "2"] { _ = try write(folder, "music/A/\(name).wav", [beat(120, seconds: 14)]) }
        let before = try folder.contents("music")
        var id: Int64 = 0
        var right: [Double] = []
        do {
            let library = try library(folder)
            await library.addRoot(folder.file("music"))
            await library.waitUntilIdle()
            id = try #require(try await library.tracks().first?.id)
            await library.correct([id], [.title: .value("Mine")])
            await library.setTempo(id, 77)
            right = try await library.store.loudnessValues()
            try await library.store.makeEverythingWrong()
            // An ordinary scan trusts what it has.
            await library.rescan()
            await library.waitUntilIdle()
            #expect(try await library.store.loudnessValues() == [-99, -99])

            await library.setMeasuringPaused(true)
            await library.scanEverythingAgain()
            await library.waitUntilIdle()
            #expect(try await library.store.genres() == [nil, nil])
            let status = try await library.store.loudnessStatus()
            #expect(status.againWaiting == 2 && status.measured == 2 && status.failureCount == 0)
            // The old values serve until there are new ones.
            #expect(try await library.store.loudnessValues() == [-99, -99])
            #expect(try await library.store.sound(id) != nil)
        }
        let library = try library(folder)
        await library.start()
        await library.waitUntilIdle()
        #expect(await library.filesMeasured == 2)
        #expect(try await library.store.loudnessValues() == right)
        let status = try await library.store.loudnessStatus()
        #expect(status.againWaiting == 0 && status.soundWaiting == 0 && status.measured == 2)
        let track = try #require(try await library.tracks().first { $0.id == id })
        let tempo = try await library.tempo(id)
        #expect(track.title == "Mine" && tempo.chosen == 77)
        #expect(!tempo.likely.isEmpty)
        #expect(try folder.contents("music") == before)
    }

    @Test("LIB-014: files that failed are tried again, and a file that is damaged now loses its old values")
    func failuresAgain() async throws {
        let folder = try TestFolder()
        for name in ["1", "2"] { _ = try write(folder, "music/A/\(name).wav", [beat(120, seconds: 8)]) }
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        try await library.store.failFirst()
        #expect(try await library.store.loudnessStatus().failureCount == 1)
        await library.scanEverythingAgain()
        await library.waitUntilIdle()
        let status = try await library.store.loudnessStatus()
        #expect(status.measured == 2 && status.failureCount == 0)

        let id = try #require(try await library.tracks().first?.id)
        try await library.store.scanEverythingAgain()
        let pending = try #require(try await library.store.nextToMeasure(album: nil, except: [], offline: []))
        #expect(pending.id == id && pending.isAgain && !pending.needsOnlySound)
        try await library.store.save([(pending, .failure(.failed("Damaged")))])
        #expect(try await library.store.loudnessStatus().failureCount == 1)
        #expect(try await library.store.sound(id) == nil)
        #expect(try await library.store.loudnessValues().count == 1)
    }

    @Test("Section 9.2: a changed file loses its sound, and gets a new one")
    func changed() async throws {
        let folder = try TestFolder()
        _ = try write(folder, "music/A/1.wav", [beat(120, seconds: 8)])
        let library = try library(folder)
        await library.addRoot(folder.file("music"))
        await library.waitUntilIdle()
        let id = try #require(try await library.tracks().first?.id)
        let old = try #require(try await library.store.sound(id))
        await library.setMeasuringPaused(true)
        _ = try write(folder, "music/A/1.wav", [tone([440], seconds: 9)])
        await library.rescan()
        await library.waitUntilIdle()
        #expect(try await library.store.sound(id) == nil)
        await library.setMeasuringPaused(false)
        await library.waitUntilIdle()
        #expect(try await library.store.sound(id).map { $0 != old } == true)
    }
}

extension LibraryStore {
    fileprivate func forgetSounds() throws {
        try db.script("DELETE FROM sounds; UPDATE tracks SET sound_version = 0;")
    }

    /// As after an update: the old values are there until the track is analysed again.
    fileprivate func makeSoundsOld() throws {
        try db.script("UPDATE tracks SET sound_version = \(Sound.version - 1);")
    }

    /// As if an earlier version had got everything wrong, also in the results beside the music.
    fileprivate func makeEverythingWrong() throws {
        try db.script(
            """
            UPDATE measurements SET loudness = -99;
            UPDATE tracks SET genre = 'Wrong';
            DELETE FROM likely_tempos;
            INSERT INTO log_values SELECT id, 'old', -55, 1, -55, full_fingerprint FROM tracks;
            """)
    }
    fileprivate func failFirst() throws {
        try db.script(
            """
            UPDATE tracks SET measurement_state = 'failed', measurement_error = 'Damaged'
            WHERE id = (SELECT min(id) FROM tracks);
            """)
    }
    fileprivate func loudnessValues() throws -> [Double] {
        try db.query("SELECT loudness FROM measurements ORDER BY track_id") { $0.double(0) }
    }
    fileprivate func genres() throws -> [String?] {
        try db.query("SELECT genre FROM tracks ORDER BY id") { $0.optionalString(0) }
    }

    fileprivate func measuredAt() throws -> [Double] {
        try db.query("SELECT measured_at FROM measurements ORDER BY track_id") { $0.double(0) }
    }
}
