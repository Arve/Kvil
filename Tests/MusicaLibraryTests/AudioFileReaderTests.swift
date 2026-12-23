import Foundation
import Testing

@testable import MusicaLibrary

struct AudioFileReaderTests {
    @Test(
        "META-001, AUD-002: tags and format are read from every supported format",
        arguments: [
            ("tone.flac", "FLAC", true), ("tone-alac.m4a", "ALAC", true),
            ("tone-aac.m4a", "AAC", false), ("tone.mp3", "MP3", false),
            ("tone.aiff", "PCM", true),
        ])
    func formats(name: String, format: String, isLossless: Bool) async throws {
        let info = try await AudioFileReader.read(fixtures.appending(path: name).path)
        #expect(
            info.tags
                == AudioTags(
                    title: "Tone", artist: "Artist", album: "Album",
                    albumArtist: "Various Artists", genre: "Jazz", date: "1999", trackNumber: 3,
                    trackTotal: 7, discNumber: 2, discTotal: 2, isCompilation: true))
        #expect(info.properties.format == format)
        #expect(info.properties.isLossless == isLossless)
        #expect(info.properties.sampleRate == 44100)
        #expect(info.properties.channels == 2)
    }

    @Test("META-004: tags a WAV file does not provide stay unknown")
    func wav() async throws {
        let info = try await AudioFileReader.read(fixtures.appending(path: "tone.wav").path)
        #expect(info.properties.format == "PCM")
        #expect(info.tags.title == "Tone")
        #expect(info.tags.albumArtist == nil)
        #expect(info.tags.discNumber == nil)
    }

    @Test("Section 9.2: the quick fingerprint ignores tags and follows the audio")
    func fingerprint() async throws {
        let folder = try TestFolder()
        try folder.write("a.aiff", audio: 1, tags: ["TIT2": "One"])
        try folder.write("b.aiff", audio: 1, tags: ["TIT2": String(repeating: "long ", count: 900)])
        try folder.write("c.aiff", audio: 2, tags: ["TIT2": "One"])
        let prints = try await [
            AudioFileReader.read(folder.file("a.aiff").path).quickFingerprint,
            AudioFileReader.read(folder.file("b.aiff").path).quickFingerprint,
            AudioFileReader.read(folder.file("c.aiff").path).quickFingerprint,
        ]
        #expect(prints[0] == prints[1])
        #expect(prints[0] != prints[2])
    }

    @Test("Section 9.1: an unreadable file is an error, not an empty track")
    func corrupt() async throws {
        let folder = try TestFolder()
        try folder.writeData("bad.flac", Data("not audio".utf8))
        await #expect(throws: AudioFileError.self) {
            try await AudioFileReader.read(folder.file("bad.flac").path)
        }
    }
}
