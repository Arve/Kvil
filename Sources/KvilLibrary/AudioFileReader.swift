import AVFoundation
import AudioToolbox
import CryptoKit
import Foundation

struct AudioTags: Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var albumArtist: String?
    var genre: String?
    var date: String?
    var originalDate: String?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var isCompilation = false
}

struct AudioProperties: Equatable, Sendable {
    var format: String
    var isLossless: Bool
    var bitRate: Int?
    var sampleRate: Double
    var bitDepth: Int?
    var channels: Int
    var duration: Double?
}

/// One text tag as it is in the file, with the name in capitals (META-028).
struct FileTag: Hashable, Sendable {
    var name: String
    var value: String
}

struct AudioFileInfo: Equatable, Sendable {
    var tags: AudioTags
    var properties: AudioProperties
    var quickFingerprint: String
    /// Everything that is text, also what Kvil has no use for yet.
    var allTags: Set<FileTag> = []
}

struct AudioFileError: Error, CustomStringConvertible {
    let description: String
}

/// Reads tags, audio properties and the quick fingerprint. Opens files read-only (LIB-004).
enum AudioFileReader {
    /// Raise this when more tags are read, so that the next scan reads known files again.
    static let version = 3

    /// WiiM devices play no higher rates, so Kvil does not take them in for now (AUD-017).
    static let maximumSampleRate = 384_000.0

    static let fileExtensions: Set<String> = [
        "flac", "m4a", "mp3", "aac", "wav", "wave", "aif", "aiff", "aifc", "caf",
    ]

    static func read(_ path: String) async throws -> AudioFileInfo {
        let (properties, fingerprint) = try readAudio(path)
        let (tags, all) = try await readTags(path)
        return AudioFileInfo(
            tags: tags, properties: properties, quickFingerprint: fingerprint, allTags: all)
    }

    // MARK: - Audio data

    private static func readAudio(_ path: String) throws -> (AudioProperties, String) {
        var opened: AudioFileID?
        let status = AudioFileOpenURL(
            URL(fileURLWithPath: path) as CFURL, .readPermission, 0, &opened)
        guard status == noErr, let file = opened else {
            throw AudioFileError(description: "The file cannot be opened as audio (\(code(status))).")
        }
        defer { AudioFileClose(file) }

        func property<T: BitwiseCopyable>(_ id: AudioFilePropertyID, _ initial: T) -> T? {
            var value = initial
            var size = UInt32(MemoryLayout<T>.size)
            return AudioFileGetProperty(file, id, &size, &value) == noErr ? value : nil
        }
        guard
            let format = property(kAudioFilePropertyDataFormat, AudioStreamBasicDescription()),
            let byteCount = property(kAudioFilePropertyAudioDataByteCount, UInt64(0)),
            byteCount > 0
        else { throw AudioFileError(description: "The file contains no readable audio.") }

        guard format.mSampleRate <= maximumSampleRate else {
            let rate = MeasuredValue.text(format.mSampleRate / 1000, decimals: 0...3)
            throw AudioFileError(
                description: "Its sample rate, \(rate) kHz, is not supported. The highest is 384 kHz.")
        }

        let depth = property(kAudioFilePropertySourceBitDepth, Int32(0)).map { abs(Int($0)) }
        let properties = AudioProperties(
            format: formatName(format.mFormatID),
            isLossless: [kAudioFormatLinearPCM, kAudioFormatAppleLossless, kAudioFormatFLAC]
                .contains(format.mFormatID),
            bitRate: property(kAudioFilePropertyBitRate, UInt32(0)).map(Int.init),
            sampleRate: format.mSampleRate,
            bitDepth: depth == 0 ? nil : depth,
            channels: Int(format.mChannelsPerFrame),
            duration: property(kAudioFilePropertyEstimatedDuration, Double(0))
                .flatMap { LibraryTrack.lengths.contains($0) ? $0 : nil })

        // Section 9.2: format, length and samples from the start, middle and end.
        var hash = SHA256()
        let header =
            "quick1|\(format.mFormatID)|\(format.mSampleRate)|\(format.mChannelsPerFrame)|\(byteCount)|"
        hash.update(data: Data(header.utf8))
        let sample = min(UInt64(16_384), byteCount)
        var buffer = [UInt8](repeating: 0, count: Int(sample))
        for start in [0, (byteCount - sample) / 2, byteCount - sample] {
            var count = UInt32(sample)
            let status = AudioFileReadBytes(file, false, Int64(start), &count, &buffer)
            guard status == noErr || status == kAudioFileEndOfFileError else {
                throw AudioFileError(
                    description: "The audio data cannot be read (\(code(status))).")
            }
            hash.update(data: buffer.prefix(Int(count)))
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return (properties, digest)
    }

    private static func formatName(_ id: AudioFormatID) -> String {
        switch id {
        case kAudioFormatLinearPCM: "PCM"
        case kAudioFormatAppleLossless: "ALAC"
        case kAudioFormatFLAC: "FLAC"
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: "AAC"
        default: code(OSStatus(bitPattern: id))
        }
    }

    private static func code(_ status: OSStatus) -> String {
        let bytes = withUnsafeBytes(of: status.bigEndian, Array.init)
        return bytes.allSatisfy { (32...126).contains($0) }
            ? String(decoding: bytes, as: UTF8.self) : String(status)
    }

    // MARK: - Tags

    private static func readTags(_ path: String) async throws -> (AudioTags, Set<FileTag>) {
        let items = try await AVURLAsset(url: URL(fileURLWithPath: path)).load(.metadata)
        var tags = AudioTags()
        var all: Set<FileTag> = []
        for item in items where item.commonKey != .commonKeyArtwork {
            guard let identifier = item.identifier?.rawValue,
                let slash = identifier.firstIndex(of: "/")
            else { continue }
            let space = identifier[..<slash]
            var key = String(identifier[identifier.index(after: slash)...])
            key = (key.removingPercentEncoding ?? key).uppercased()
            if space == "itsk", key.hasPrefix("%A9") { key = "©" + key.dropFirst(3) }
            if pictures.contains(key) { continue }
            if space == "id3", ["TXXX", "COMM"].contains(key) {
                let extra = try? await item.load(.extraAttributes)
                let info = (extra?[.info] as? String)?.uppercased() ?? ""
                if key == "TXXX" || !info.isEmpty { key += ":" + info }
            }
            guard let value = try? await item.load(.value) else { continue }
            if let text = tags.text(value) { all.insert(FileTag(name: key, value: text)) }
            if let field = fields[key] { tags.set(field, value) }
        }
        return (tags, all)
    }

    private static let pictures: Set = ["APIC", "PIC", "COVR", "METADATA_BLOCK_PICTURE", "COVERART"]

    fileprivate enum Field {
        case title, artist, album, albumArtist, genre, date, originalDate, originalYear
        case numberedGenre, track, trackTotal, disc, discTotal, compilation
    }

    private static let fields: [String: Field] = [
        // Vorbis comments (FLAC) and RIFF info (WAV)
        "TITLE": .title, "ARTIST": .artist, "ALBUM": .album, "GENRE": .genre, "DATE": .date,
        "ALBUMARTIST": .albumArtist, "ALBUM ARTIST": .albumArtist, "TRACKNUMBER": .track,
        "TRACKTOTAL": .trackTotal, "TOTALTRACKS": .trackTotal, "DISCNUMBER": .disc,
        "DISCTOTAL": .discTotal, "TOTALDISCS": .discTotal, "COMPILATION": .compilation,
        "INFO-TITLE": .title, "INFO-ARTIST": .artist, "INFO-ALBUM": .album,
        "INFO-GENRE": .genre, "INFO-YEAR": .date, "INFO-RECORDED DATE": .date,
        "INFO-TRACK NUMBER": .track,
        // iTunes (M4A)
        "©NAM": .title, "©ART": .artist, "©ALB": .album, "AART": .albumArtist, "©GEN": .genre,
        "GNRE": .numberedGenre,
        "©DAY": .date, "TRKN": .track, "DISK": .disc, "CPIL": .compilation,
        // ID3 (MP3, AIFF)
        "TIT2": .title, "TPE1": .artist, "TALB": .album, "TPE2": .albumArtist, "TCON": .genre,
        "TDRC": .date, "TYER": .date, "TRCK": .track, "TPOS": .disc, "TCMP": .compilation,
        // AVFoundation reports the iTunes TCMP frame as a TXXX frame.
        "TXXX:TCMP": .compilation, "TXXX:COMPILATION": .compilation, "TXXX:ALBUMARTIST": .albumArtist,
        "TXXX:ALBUM ARTIST": .albumArtist, "TT2": .title, "TP1": .artist, "TAL": .album,
        "TP2": .albumArtist, "TCO": .genre, "TYE": .date, "TRK": .track, "TPA": .disc,
        "TCP": .compilation,
        // When the music first came out (META-017)
        "ORIGINALDATE": .originalDate, "ORIGINALYEAR": .originalYear, "TDOR": .originalDate,
        "TORY": .originalYear, "TOR": .originalYear, "TXXX:ORIGINALDATE": .originalDate,
        "TXXX:ORIGINALYEAR": .originalYear, "COM.APPLE.ITUNES.ORIGINALDATE": .originalDate,
        "COM.APPLE.ITUNES.ORIGINALYEAR": .originalYear,
    ]
}

extension AudioTags {
    fileprivate mutating func set(
        _ field: AudioFileReader.Field, _ value: any NSCopying & NSObjectProtocol
    ) {
        switch field {
        case .title: title = title ?? text(value)
        case .artist: artist = artist ?? text(value)
        case .album: album = album ?? text(value)
        case .albumArtist: albumArtist = albumArtist ?? text(value)
        case .genre: genre = genre ?? text(value)
        case .numberedGenre: genre = genre ?? numberedGenre(value)
        case .date: date = date ?? text(value)
        case .originalDate: originalDate = text(value) ?? originalDate
        case .originalYear: originalDate = originalDate ?? text(value)
        case .track:
            let pair = numbers(value)
            trackNumber = trackNumber ?? pair.0
            trackTotal = trackTotal ?? pair.1
        case .disc:
            let pair = numbers(value)
            discNumber = discNumber ?? pair.0
            discTotal = discTotal ?? pair.1
        case .trackTotal: trackTotal = trackTotal ?? numbers(value).0
        case .discTotal: discTotal = discTotal ?? numbers(value).0
        case .compilation:
            isCompilation = isCompilation || ["1", "true", "yes"].contains(text(value)?.lowercased())
        }
    }

    /// Empty tags are unknown (META-004).
    fileprivate func text(_ value: Any) -> String? {
        let string = (value as? String) ?? (value as? NSNumber)?.stringValue
        let trimmed = string?.trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    /// The older iTunes form: a number from the ID3 list, counted from 1.
    private func numberedGenre(_ value: Any) -> String? {
        let number: Int?
        if let data = value as? Data {
            number = data.reduce(0) { $0 << 8 | Int($1) }
        } else {
            number = (value as? NSNumber)?.intValue
        }
        guard let number, (1...AudioTags.id3Genres.count).contains(number) else {
            // AVFoundation may already have turned it into a name.
            return number == nil ? text(value) : nil
        }
        return AudioTags.id3Genres[number - 1]
    }

    static let id3Genres = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz",
        "Metal", "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno",
        "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack", "Euro-Techno",
        "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance", "Classical",
        "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise", "AlternRock",
        "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop", "Instrumental Rock",
        "Ethnic", "Gothic", "Darkwave", "Techno-Industrial", "Electronic", "Pop-Folk",
        "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta", "Top 40",
        "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave",
        "Psychedelic", "Rave", "Showtunes", "Trailer", "Lo-Fi", "Tribal", "Acid Punk",
        "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock",
    ]

    /// "3", "3/7", or the iTunes binary form. Zero means unknown.
    private func numbers(_ value: Any) -> (Int?, Int?) {
        let parts: [Int?]
        if let data = value as? Data {
            let bytes = [UInt8](data)
            guard bytes.count >= 6 else { return (nil, nil) }
            parts = [Int(bytes[2]) << 8 | Int(bytes[3]), Int(bytes[4]) << 8 | Int(bytes[5])]
        } else {
            parts = (text(value) ?? "").split(separator: "/", maxSplits: 1)
                .map { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        func known(_ i: Int) -> Int? {
            parts.indices.contains(i) ? parts[i].flatMap { $0 > 0 ? $0 : nil } : nil
        }
        return (known(0), known(1))
    }
}
