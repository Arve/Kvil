import Foundation

/// The artist and title, or the IDs, are sent (SEC-001). The rest stays here, to compare with.
public struct AlbumArtQuery: Codable, Equatable, Sendable {
    /// The parts of a search, the surest first.
    public enum Step: Int, CaseIterable, Codable, Sendable {
        /// The release in the tags, and CDs that MusicBrainz has told about before. Only asks the
        /// Cover Art Archive.
        case known
        case discs
        case names
    }

    public var artist: String
    public var title: String
    public var trackCount: Int
    public var isSingle: Bool
    /// From the tags. With it, MusicBrainz is not needed.
    public var release: String?
    /// The MusicBrainz disc ID of each CD.
    public var discs: [String] = []
    /// What MusicBrainz said about them earlier.
    public var known: [String: [AlbumArtRelease]] = [:]
    /// Only this step. Nil for all of them.
    public var step: Step?
    /// Where earlier steps have looked.
    public var tried: Set<String> = []

    public init(artist: String, title: String, trackCount: Int, isSingle: Bool = false) {
        self.artist = artist
        self.title = title
        self.trackCount = trackCount
        self.isSingle = isSingle
    }

    /// The steps that there is something to ask about in.
    public var steps: [Step] {
        var steps: [Step] = [.names]
        if !discs.isEmpty, !knowsDiscs { steps.insert(.discs, at: 0) }
        if release != nil || (!discs.isEmpty && knowsDiscs) { steps.insert(.known, at: 0) }
        return steps
    }

    /// The CDs of an album are compared, so all of them are needed.
    var knowsDiscs: Bool { discs.allSatisfy { known[$0]?.isEmpty == false } }
}

public struct AlbumArtRelease: Codable, Equatable, Sendable {
    public var id: String
    public var group: String?
    /// Nil if not known.
    public var hasFront: Bool?

    public init(id: String, group: String?, hasFront: Bool? = nil) {
        (self.id, self.group, self.hasFront) = (id, group, hasFront)
    }
}

public enum AlbumArtResult: Equatable, Sendable {
    /// The image as it was received, so not checked.
    case found(Data)
    /// A clear match without an image.
    case nothing
    /// Nothing at MusicBrainz, or more than one possibility.
    case noMatch
    /// Nothing in the step that was asked for, and there are more. With where it has looked.
    case unfinished(Set<String>)
}

public struct AlbumArtError: Error, Equatable {
    public enum Service: String, Codable, Sendable {
        case musicBrainz = "MusicBrainz"
        case coverArtArchive = "Cover Art Archive"
    }
    /// The HTTP status, or 0 if there was no answer.
    public var status: Int
    public var service: Service? = nil
    /// Why there was no answer.
    public var network: URLError? = nil
    /// The limit that was reached, in the words of MusicBrainz: "global", "search" and "search-shed"
    /// are for all of its users together, others are for one address or application.
    public var limit: String? = nil

    public init(status: Int, service: Service? = nil, network: URLError? = nil, limit: String? = nil) {
        (self.status, self.service, self.network, self.limit) = (status, service, network, limit)
    }

    /// The service refuses requests on purpose, so it must be left alone.
    public var isRefusal: Bool { status == 503 || status == 429 }
    public var isForEveryone: Bool { limit == "global" || isForSearches }
    public var isForSearches: Bool { limit == "search" || limit == "search-shed" }
    /// Kvil or this address is refused, so it must not try again by itself. MusicBrainz blocks an
    /// address by breaking off before the connection is secure.
    public var isPersonal: Bool {
        (isRefusal && limit != nil && !isForEveryone)
            || (service == .musicBrainz && network?.code == .secureConnectionFailed)
    }
    /// Worth another try after a while.
    public var isPassing: Bool { !isPersonal && (isRefusal || network != nil) }

    /// The blog of MusicBrainz names the first header (2026-12-29).
    init?(refusal response: HTTPURLResponse) {
        self.init(
            status: response.statusCode,
            limit: response.value(forHTTPHeaderField: "X-RateLimit-Who")
                ?? response.value(forHTTPHeaderField: "X-RateLimit-Zone"))
        if !isRefusal { return nil }
    }

    /// The same failure, whichever service it came from.
    public static func == (a: Self, b: Self) -> Bool {
        a.status == b.status && a.network?.code == b.network?.code
    }
}

/// Finds an album at MusicBrainz and its front image at the Cover Art Archive (D-078). Only used
/// when the user asks for it (META-008).
public actor AlbumArtSearch {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (data: Data, status: Int)

    private let fetch: Fetch
    private let agent: String
    /// MusicBrainz allows one request a second. The Cover Art Archive has no limit, but gets the
    /// same care.
    private let pause: Duration
    private var next: [AlbumArtError.Service: ContinuousClock.Instant] = [:]
    private static let largest = 20_000_000
    /// So that a CD is not looked up again if its image could not be fetched.
    private var lookedUp: [String: [AlbumArtRelease]] = [:]

    public init(
        version: String, pause: Duration = .milliseconds(1100),
        fetch: @escaping Fetch = AlbumArtSearch.overInternet()
    ) {
        agent = "Kvil/\(version) ( https://github.com/Arve/Kvil )"
        self.pause = pause
        self.fetch = fetch
    }

    /// The surest way first: the release in the tags, then the CD, then the names. `remember` is told
    /// which releases a CD has.
    public func find(
        _ query: AlbumArtQuery, remember: @Sendable (String, [AlbumArtRelease]) async -> Void = { _, _ in }
    ) async throws -> AlbumArtResult {
        var tried = query.tried
        if query.step == nil || query.step == .known, let release = query.release, let image = try await image(at: ["release/\(release)"], &tried) {
            return .found(image)
        }
        if query.step == nil || query.step == (query.knowsDiscs ? .known : .discs) {
            var discs: [[AlbumArtRelease]] = []
            for disc in query.discs {
                let releases: [AlbumArtRelease]
                if let known = query.known[disc] ?? lookedUp[disc] {
                    releases = known
                } else {
                    releases = try await self.releases(ofDisc: disc)
                    lookedUp[disc] = releases
                    if !releases.isEmpty { await remember(disc, releases) }
                }
                if !releases.isEmpty { discs.append(releases) }
            }
            if let image = try await image(at: Self.places(discs: discs), &tried) { return .found(image) }
        }
        if let step = query.step, step != .names { return .unfinished(tried) }

        guard let url = Self.searchURL(query) else { return tried.isEmpty ? .noMatch : .nothing }
        let (data, status) = try await ask(.musicBrainz, url)
        guard status == 200 else { throw AlbumArtError(status: status, service: .musicBrainz) }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data)
        else { throw AlbumArtError(status: 200, service: .musicBrainz) }
        let discs = query.discs.compactMap { query.known[$0] ?? lookedUp[$0] }.filter { !$0.isEmpty }
        let places = Self.places(discs: discs, named: answer.releases, for: query)
            + Self.places(in: answer.releases, for: query)
        if let image = try await image(at: places, &tried) {
            return .found(image)
        }
        return tried.isEmpty ? .noMatch : .nothing
    }

    /// The first image there is. No place is asked twice.
    private func image(at places: [String], _ tried: inout Set<String>) async throws -> Data? {
        for place in places where tried.insert(place).inserted {
            try Task.checkCancellation()
            let url = URL(string: "https://coverartarchive.org/\(place)/front-1200")!
            let (data, status) = try await ask(.coverArtArchive, url)
            if status == 404 { continue }
            guard status == 200 else { throw AlbumArtError(status: status, service: .coverArtArchive) }
            if !data.isEmpty, data.count <= Self.largest { return data }
        }
        return nil
    }

    /// Empty if MusicBrainz does not know the CD. Lists that users have typed in ("CD stubs") are no
    /// releases, and have no images.
    private func releases(ofDisc disc: String) async throws -> [AlbumArtRelease] {
        var parts = URLComponents(string: "https://musicbrainz.org/ws/2/discid/")!
        parts.path += disc
        parts.queryItems = [
            URLQueryItem(name: "inc", value: "release-groups"), URLQueryItem(name: "cdstubs", value: "no"),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        guard let url = parts.url else { return [] }
        let (data, status) = try await ask(.musicBrainz, url)
        if status == 404 { return [] }
        guard status == 200 else { throw AlbumArtError(status: status, service: .musicBrainz) }
        guard let answer = try? JSONDecoder().decode(DiscAnswer.self, from: data)
        else { throw AlbumArtError(status: 200, service: .musicBrainz) }
        return (answer.releases ?? []).map {
            AlbumArtRelease(id: $0.id, group: $0.group?.id, hasFront: $0.art?.front)
        }
    }

    // MARK: - Requests

    /// Leaves out what macOS would add by itself: the user's languages and cookies.
    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.httpShouldHandleCookies = false
        return request
    }

    /// Never asks again by itself. A refusal is a decision by the service, whether or not Kvil
    /// caused it.
    private func ask(_ service: AlbumArtError.Service, _ url: URL) async throws -> (data: Data, status: Int) {
        let start = max(next[service] ?? .now, .now)
        next[service] = start + pause
        try await Task.sleep(until: start)
        do {
            return try await fetch(request(url))
        } catch let error as URLError {
            throw AlbumArtError(status: 0, service: service, network: error)
        } catch var error as AlbumArtError {
            error.service = service
            throw error
        }
    }

    /// Nothing is kept on disk, and certificates are checked as usual, unlike for a WiiM.
    public static func overInternet() -> Fetch {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { return (data, 0) }
            if let refusal = AlbumArtError(refusal: response) { throw refusal }
            return (data, response.statusCode)
        }
    }

    static func searchURL(_ query: AlbumArtQuery) -> URL? {
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var parts = URLComponents(string: "https://musicbrainz.org/ws/2/release")
        parts?.queryItems = [
            URLQueryItem(
                name: "query", value: "release:\(quoted(query.title)) AND artist:\(quoted(query.artist))"),
            URLQueryItem(name: "fmt", value: "json"), URLQueryItem(name: "limit", value: "100"),
        ]
        // A plus sign would be read as a space.
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        return parts?.url
    }

    // MARK: - Matching

    struct Answer: Decodable {
        var releases: [Release]
    }

    struct DiscAnswer: Decodable {
        struct Release: Decodable {
            struct Group: Decodable { var id: String }
            struct Art: Decodable { var front: Bool? }
            var id: String
            var group: Group?
            var art: Art?
            enum CodingKeys: String, CodingKey { case id, group = "release-group", art = "cover-art-archive" }
        }
        var releases: [Release]?
    }

    /// Where to look for the image of the CDs of an album. Empty unless all of them are of one album
    /// at MusicBrainz (META-029). Releases that have all of the CDs go first.
    static func places(discs: [[AlbumArtRelease]]) -> [String] {
        let groups = Set(discs.joined().map(\.group))
        guard groups.count == 1, let group = groups.first ?? nil else { return [] }
        let common = discs[0].filter { release in
            discs.allSatisfy { $0.contains { $0.id == release.id } }
        }
        let releases = (common.isEmpty ? discs[0] : common).filter { $0.hasFront != false }
        return releases.prefix(3).map { "release/\($0.id)" } + ["release-group/\(group)"]
    }

    /// A CD can be of several albums at MusicBrainz, such as the album itself and a box. The artist and
    /// title then choose between those that all of the CDs belong to. Empty unless exactly one fits.
    static func places(discs: [[AlbumArtRelease]], named releases: [Release], for query: AlbumArtQuery) -> [String] {
        let groups = Set(Self.named(releases, for: query).compactMap(\.group?.id))
            .filter { group in discs.allSatisfy { $0.contains { $0.group == group } } }
        guard groups.count == 1, let group = groups.first else { return [] }
        return places(discs: discs.map { $0.filter { $0.group == group } })
    }

    struct Release: Decodable {
        struct Credit: Decodable {
            struct Artist: Decodable { var name: String }
            var name: String
            var joinphrase: String?
            var artist: Artist?
        }
        struct Group: Decodable {
            var id: String
            var type: String?
            enum CodingKeys: String, CodingKey { case id, type = "primary-type" }
        }
        var id: String
        var title: String
        var status: String?
        var trackCount: Int?
        var credits: [Credit]?
        var group: Group?
        enum CodingKeys: String, CodingKey {
            case id, title, status, trackCount = "track-count", credits = "artist-credit"
            case group = "release-group"
        }

        /// As written on this release, and the usual name if there is only one artist.
        var artists: [String] {
            guard let credits, let first = credits.first else { return [] }
            let whole = credits.map { $0.name + ($0.joinphrase ?? "") }.joined()
            return credits.count == 1 ? [whole, first.artist?.name].compactMap { $0 } : [whole]
        }
    }

    /// Where to look for the image, the best place first. Empty unless the match is clear
    /// (META-025): the artist and title are the same, everything that matches is one album, and an
    /// edition of it has as many tracks. A single has to be one at MusicBrainz too, but the user may
    /// have only one of its tracks.
    static func places(in releases: [Release], for query: AlbumArtQuery) -> [String] {
        let same = named(releases, for: query)
        guard let group = same.first?.group?.id, same.allSatisfy({ $0.group?.id == group }),
            !query.isSingle || same.allSatisfy({ $0.group?.type == "Single" })
        else { return [] }
        let editions = query.isSingle ? same : same.filter { $0.trackCount == query.trackCount }
        guard !editions.isEmpty else { return [] }
        let official = editions.filter { $0.status == "Official" }
        let others = editions.filter { $0.status != "Official" }
        return (official + others).prefix(3).map { "release/\($0.id)" } + ["release-group/\(group)"]
    }

    /// With the same artist and title.
    private static func named(_ releases: [Release], for query: AlbumArtQuery) -> [Release] {
        let (artist, title) = (plain(query.artist), plain(query.title))
        return releases.filter { release in
            // A single often has the name of its album. That does not make the album unclear, but
            // one track with that name can be from either.
            release.group != nil && (query.isSingle || release.group?.type != "Single")
                && plain(release.title) == title
                && release.artists.contains { plain($0) == artist }
        }
    }

    /// Without case, punctuation and extra spaces. A name of nothing else, such as "?", is kept.
    static func plain(_ text: String) -> String {
        let text = text.precomposedStringWithCompatibilityMapping.lowercased()
        let words = text.filter { !"'’‘ʼ`´".contains($0) }
            .split { $0.isWhitespace || $0.isPunctuation }.joined(separator: " ")
        return words.isEmpty ? text.trimmingCharacters(in: .whitespaces) : words
    }
}
