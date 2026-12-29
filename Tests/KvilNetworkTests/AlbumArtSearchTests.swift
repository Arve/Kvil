import Foundation
import Testing
import os

@testable import KvilNetwork

/// Stands in for both services. Nothing here reaches the internet (TEST-001).
private final class FakeService: Sendable {
    private let state: OSAllocatedUnfairLock<(requests: [URLRequest], answers: [String: [(Data, Int)]])>

    /// Answers by a part of the address. The last one repeats, and anything else is not found.
    init(_ answers: [String: [(Data, Int)]]) { state = .init(initialState: ([], answers)) }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var paths: [String] { requests.map { $0.url!.host()! + $0.url!.path() } }

    func search() -> AlbumArtSearch {
        AlbumArtSearch(version: "1.2", pause: .milliseconds(20)) { [state] request in
            state.withLock {
                $0.requests.append(request)
                guard let key = $0.answers.keys.first(where: { request.url!.absoluteString.contains($0) }),
                    let answer = $0.answers[key]!.first
                else { return (Data(), 404) }
                if $0.answers[key]!.count > 1 { $0.answers[key]!.removeFirst() }
                return answer
            }
        }
    }
}

private func release(
    _ id: String, _ title: String = "Rites", artist: String = "Jan Garbarek", group: String = "g",
    type: String = "Album", tracks: Int = 3, status: String = "Official"
) -> [String: Any] {
    [
        "id": id, "title": title, "status": status, "track-count": tracks, "score": 100,
        "artist-credit": [["name": artist, "artist": ["id": "x", "name": artist]]],
        "release-group": ["id": group, "primary-type": type],
    ]
}

private func json(_ releases: [[String: Any]]) -> Data {
    try! JSONSerialization.data(withJSONObject: ["count": releases.count, "releases": releases])
}

private let query = AlbumArtQuery(artist: "Jan Garbarek", title: "Rites", trackCount: 3)
private let picture = Data([1, 2, 3])

private func places(_ releases: [[String: Any]], _ query: AlbumArtQuery = query) throws -> [String] {
    AlbumArtSearch.places(
        in: try JSONDecoder().decode(AlbumArtSearch.Answer.self, from: json(releases)).releases,
        for: query)
}

@Suite("Album art search")
struct AlbumArtSearchTests {
    @Test("META-024, SEC-001: only the artist and title are sent, and Kvil says who it is")
    func request() async throws {
        let service = FakeService(["musicbrainz": [(json([release("a")]), 200)], "release/a/": [(picture, 200)]])
        #expect(try await service.search().find(query) == .found(picture))
        #expect(service.paths == ["musicbrainz.org/ws/2/release", "coverartarchive.org/release/a/front-1200"])
        let items = URLComponents(url: service.requests[0].url!, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.map(\.name) == ["query", "fmt", "limit"])
        #expect(items?.first?.value == #"release:"Rites" AND artist:"Jan Garbarek""#)
        for request in service.requests {
            #expect(request.url?.scheme == "https")
            #expect(request.allHTTPHeaderFields == [
                "User-Agent": "Kvil/1.2 ( https://github.com/Arve/Kvil )", "Accept-Language": "en",
            ])
            #expect(!request.httpShouldHandleCookies)
            #expect(request.httpBody == nil)
        }
    }

    @Test("META-024: signs in names do not change the question")
    func escaping() throws {
        let url = try #require(AlbumArtSearch.searchURL(
            AlbumArtQuery(artist: "A&B + C", title: #"The "One" \ 50%"#, trackCount: 1)))
        #expect(!url.absoluteString.contains("+"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.count == 3)
        #expect(items?.first?.value == #"release:"The \"One\" \\ 50%" AND artist:"A&B + C""#)
    }

    @Test("META-025: case, punctuation and spaces do not matter, but words do")
    func names() throws {
        #expect(try places([release("a", "RITES!", artist: "Jan  garbarek")]) == ["release/a", "release-group/g"])
        #expect(try places([release("a", "Rites II")]).isEmpty)
        #expect(try places([release("a", artist: "Jan Garbarek Group")]).isEmpty)
        #expect(AlbumArtSearch.plain("Don’t Stop") == AlbumArtSearch.plain("Don't  stop."))
        #expect(AlbumArtSearch.plain("( )") != AlbumArtSearch.plain("?"))
        #expect(AlbumArtSearch.plain("Blå") != AlbumArtSearch.plain("Bla"))
    }

    @Test("META-025: two albums of the same name are not a clear match, but a single does not count")
    func ambiguity() throws {
        #expect(try places([release("a"), release("b", group: "other")]).isEmpty)
        #expect(try places([release("a"), release("b", group: "other", type: "Single")])
            == ["release/a", "release-group/g"])
        #expect(try places([release("a", type: "Single")]).isEmpty)
    }

    @Test("META-025: a single matches only a single, of any length, and not when an album has its name")
    func singles() throws {
        let query = AlbumArtQuery(artist: "Jan Garbarek", title: "Rites", trackCount: 1, isSingle: true)
        let single = release("a", type: "Single", tracks: 1)
        #expect(try places([single], query) == ["release/a", "release-group/g"])
        #expect(try places([release("a", tracks: 1)], query).isEmpty)
        #expect(try places([release("a", type: "Single", tracks: 2)], query) == ["release/a", "release-group/g"])
        #expect(try places([single, release("b", group: "other", tracks: 9)], query).isEmpty)
        #expect(try places([single, release("b", group: "other", type: "Single", tracks: 1)], query).isEmpty)
    }

    @Test("META-025: an edition has to have as many tracks, and official ones go first")
    func editions() throws {
        #expect(try places([release("a", tracks: 4)]).isEmpty)
        #expect(
            try places([
                release("a", tracks: 4), release("b", status: "Bootleg"), release("c"),
            ]) == ["release/c", "release/b", "release-group/g"])
    }

    @Test("META-025: artists together are compared as written")
    func artistsTogether() throws {
        var both = release("a")
        both["artist-credit"] = [["name": "Jan", "joinphrase": " & "], ["name": "Bobo"]]
        #expect(try places([both], AlbumArtQuery(artist: "Jan & Bobo", title: "Rites", trackCount: 3)).count == 2)
        #expect(try places([both], AlbumArtQuery(artist: "Jan", title: "Rites", trackCount: 3)).isEmpty)
    }

    @Test("META-024: an edition without an image gives way to the next")
    func withoutImage() async throws {
        let service = FakeService([
            "musicbrainz": [(json([release("a"), release("b")]), 200)], "release-group/g": [(picture, 200)],
        ])
        #expect(try await service.search().find(query) == .found(picture))
        #expect(service.paths.count == 4)
        let none = FakeService(["musicbrainz": [(json([release("a")]), 200)]])
        #expect(try await none.search().find(query) == .nothing)
        let unclear = FakeService(["musicbrainz": [(json([]), 200)]])
        #expect(try await unclear.search().find(query) == .noMatch)
        #expect(unclear.requests.count == 1)
    }

    @Test("META-024: it waits between questions to each service")
    func pace() async throws {
        let search = FakeService(["musicbrainz": [(json([]), 200)]]).search()
        let start = ContinuousClock.now
        for _ in 0..<3 { _ = try await search.find(query) }
        #expect(ContinuousClock.now - start >= .milliseconds(40))
        // Four places without an image, after one question to MusicBrainz.
        let images = FakeService(["musicbrainz": [(json([release("a"), release("b"), release("c")]), 200)]])
        let second = ContinuousClock.now
        #expect(try await images.search().find(query) == .nothing)
        #expect(images.requests.count == 5)
        #expect(ContinuousClock.now - second >= .milliseconds(60))
    }

    /// An answer to a disc ID, by release: the album at MusicBrainz, and whether there is a front.
    private func disc(_ releases: [(String, String, Bool)]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["id": "d", "releases": releases.map {
            ["id": $0.0, "title": "x", "release-group": ["id": $0.1], "cover-art-archive": ["front": $0.2]] as [String: Any]
        }])
    }

    @Test("META-029: with a release from the tags, only the Cover Art Archive is asked")
    func releaseID() async throws {
        var known = query
        known.release = "tagged"
        let service = FakeService(["release/tagged/": [(picture, 200)], "musicbrainz": [(Data(), 503)]])
        #expect(try await service.search().find(known) == .found(picture))
        #expect(service.paths == ["coverartarchive.org/release/tagged/front-1200"])
        // Without an image there, the names are used, and nothing is asked twice.
        let bare = FakeService(["musicbrainz": [(json([release("tagged")]), 200)]])
        #expect(try await bare.search().find(known) == .nothing)
        #expect(bare.paths == [
            "coverartarchive.org/release/tagged/front-1200", "musicbrainz.org/ws/2/release",
            "coverartarchive.org/release-group/g/front-1200",
        ])
        let unmatched = FakeService(["musicbrainz": [(json([]), 200)]])
        #expect(try await unmatched.search().find(known) == .nothing)
    }

    @Test("META-029: a CD is looked up as documented, once, before the names")
    func discs() async throws {
        var ripped = query
        ripped.discs = ["one-"]
        let service = FakeService([
            "discid/one-": [(disc([("a", "g", false), ("b", "g", true)]), 200)], "release/b/": [(picture, 200)],
        ])
        let told = OSAllocatedUnfairLock<[String: [AlbumArtRelease]]>(initialState: [:])
        let result = try await service.search().find(ripped) { disc, releases in told.withLock { $0[disc] = releases } }
        #expect(result == .found(picture))
        #expect(service.paths == ["musicbrainz.org/ws/2/discid/one-", "coverartarchive.org/release/b/front-1200"])
        let items = URLComponents(url: service.requests[0].url!, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.map { "\($0.name)=\($0.value ?? "")" } == ["inc=release-groups", "cdstubs=no", "fmt=json"])
        ripped.known = told.withLock { $0 }
        let again = FakeService(["release/b/": [(picture, 200)]])
        #expect(try await again.search().find(ripped) == .found(picture))
        #expect(again.requests.allSatisfy { $0.url?.host() == "coverartarchive.org" })
    }

    @Test("META-029: an unknown CD falls back to the names, and a refusal ends the search")
    func unknownDisc() async throws {
        var ripped = query
        ripped.discs = ["one-"]
        for answer in [(Data(), 404), (Data("{}".utf8), 200), (disc([("x", "1", true), ("y", "2", true)]), 200)] {
            let service = FakeService([
                "discid": [answer], "ws/2/release": [(json([release("a")]), 200)], "release/a/": [(picture, 200)],
            ])
            #expect(try await service.search().find(ripped) == .found(picture))
            #expect(service.paths.count == 3)
        }
        let refused = FakeService(["discid": [(Data(), 503)]])
        await #expect(throws: AlbumArtError(status: 503)) { try await refused.search().find(ripped) }
        #expect(refused.requests.count == 1)
    }

    @Test("META-030: a step asks only its own service, and the next one does not look in the same places")
    func steps() async throws {
        #expect(query.steps == [.names])
        var album = query
        (album.release, album.discs) = ("tagged", ["one-", "two-"])
        album.known = ["one-": [AlbumArtRelease(id: "b", group: "g")]]
        #expect(album.steps == [.known, .discs, .names])  // Both CDs have to be known.
        let service = FakeService([
            "discid": [(disc([("b", "g", true)]), 200)], "ws/2/release": [(json([release("b"), release("tagged")]), 200)],
        ])
        let search = service.search()
        var seen = 0
        func step(_ step: AlbumArtQuery.Step) async throws -> (AlbumArtResult, [String]) {
            album.step = step
            let result = try await search.find(album)
            if case .unfinished(let tried) = result { album.tried = tried }
            defer { seen = service.paths.count }
            return (result, Array(service.paths[seen...]))
        }
        let known = try await step(.known)
        #expect(known.0 == .unfinished(["release/tagged"]) && known.1 == ["coverartarchive.org/release/tagged/front-1200"])
        #expect(try await step(.discs).1 == [
            "musicbrainz.org/ws/2/discid/two-", "coverartarchive.org/release/b/front-1200",
            "coverartarchive.org/release-group/g/front-1200",
        ])
        let names = try await step(.names)
        #expect(names.0 == .nothing && names.1 == ["musicbrainz.org/ws/2/release"])

        album.known["two-"] = album.known["one-"]
        #expect(album.steps == [.known, .names])
        album.release = nil
        #expect(album.steps == [.known, .names])
        album.tried = []
        #expect(try await step(.known).1.allSatisfy { $0.hasPrefix("coverartarchive.org") })
    }

    @Test("META-029: the CDs of an album have to agree, and releases with all of them go first")
    func severalDiscs() {
        func one(_ id: String, _ group: String?) -> AlbumArtRelease { AlbumArtRelease(id: id, group: group) }
        #expect(AlbumArtSearch.places(discs: [[one("a", "g"), one("b", "g")], [one("b", "g"), one("c", "g")]])
            == ["release/b", "release-group/g"])
        #expect(AlbumArtSearch.places(discs: [[one("a", "g")], [one("b", "h")]]).isEmpty)
        #expect(AlbumArtSearch.places(discs: [[one("a", nil)]]).isEmpty)
        #expect(AlbumArtSearch.places(discs: []).isEmpty)
    }

    @Test("META-029: a CD that is in several albums gets the one with the right artist and title")
    func discInSeveralAlbums() async throws {
        var ripped = query
        ripped.discs = ["one-"]
        let answer = disc([("boxed", "box", true), ("a", "g", false), ("b", "g", true)])
        // By name alone it is unclear, and the number of tracks differs. The CD settles both.
        let names = [
            release("a", tracks: 9), release("live", group: "concert", tracks: 3), release("boxed", "The Box", group: "box"),
        ]
        let service = FakeService([
            "discid": [(answer, 200)], "ws/2/release": [(json(names), 200)], "release/b/": [(picture, 200)],
        ])
        #expect(try await service.search().find(ripped) == .found(picture))
        #expect(service.paths == [
            "musicbrainz.org/ws/2/discid/one-", "musicbrainz.org/ws/2/release", "coverartarchive.org/release/b/front-1200",
        ])
        // Still unclear: both albums have the name, or neither does.
        for names in [[release("a"), release("boxed", group: "box")], [release("a", "Other"), release("boxed", "The Box", group: "box")]] {
            let service = FakeService(["discid": [(answer, 200)], "ws/2/release": [(json(names), 200)]])
            #expect(try await service.search().find(ripped) == .noMatch)
            #expect(service.requests.count == 2)
        }
    }

    @Test("META-029: the album has to have all of the CDs")
    func severalDiscsInSeveralAlbums() throws {
        func one(_ id: String, _ group: String) -> AlbumArtRelease { AlbumArtRelease(id: id, group: group) }
        func places(_ discs: [[AlbumArtRelease]], _ names: [[String: Any]]) throws -> [String] {
            AlbumArtSearch.places(
                discs: discs, named: try JSONDecoder().decode(AlbumArtSearch.Answer.self, from: json(names)).releases,
                for: query)
        }
        let both = [[one("a", "g"), one("b", "g"), one("x", "box")], [one("x", "box"), one("b", "g")]]
        #expect(try places(both, [release("a")]) == ["release/b", "release-group/g"])
        #expect(try places([[one("a", "g"), one("x", "box")], [one("x", "box")]], [release("a")]).isEmpty)
        #expect(try places([], [release("a")]).isEmpty)
    }

    private func failure(_ search: AlbumArtSearch) async -> AlbumArtError? {
        do { _ = try await search.find(query) } catch { return error as? AlbumArtError }
        return nil
    }

    @Test("META-024: a refusal is never asked again", arguments: [503, 429])
    func refusal(status: Int) async throws {
        let service = FakeService(["musicbrainz": [(Data(), status), (json([]), 200)]])
        let error = try #require(await failure(service.search()))
        #expect(error.isRefusal && error.status == status && error.service == .musicBrainz)
        #expect(service.requests.count == 1)
        let images = FakeService([
            "musicbrainz": [(json([release("a"), release("b")]), 200)], "release/a/": [(Data(), status)],
        ])
        let image = try #require(await failure(images.search()))
        #expect(image.isRefusal && image.service == .coverArtArchive)
        #expect(images.requests.count == 2)
    }

    @Test("META-024: a refusal says whether everyone or only Kvil is refused")
    func limits() async throws {
        func response(_ status: Int, _ zone: String?) -> HTTPURLResponse {
            HTTPURLResponse(
                url: URL(string: "https://musicbrainz.org")!, statusCode: status, httpVersion: nil,
                headerFields: zone.map { ["x-ratelimit-zone": $0] })!
        }
        #expect(AlbumArtError(refusal: response(200, "global")) == nil)
        #expect(AlbumArtError(refusal: response(503, "global"))?.isForEveryone == true)
        #expect(AlbumArtError(refusal: response(503, "search"))?.isForEveryone == true)
        #expect(AlbumArtError(refusal: response(503, "ip"))?.isForEveryone == false)
        #expect(AlbumArtError(refusal: response(429, nil))?.isForEveryone == false)
        let error = try #require(AlbumArtError(refusal: response(503, "ip")))
        let passedOn = await failure(AlbumArtSearch(version: "1", pause: .zero) { _ in throw error })
        #expect(passedOn?.limit == "ip" && passedOn?.service == .musicBrainz)
    }

    @Test("META-030: the limit is read as MusicBrainz names it, and tells who is refused")
    func limitHeader() {
        func refusal(_ who: String) -> AlbumArtError? {
            var error = AlbumArtError(refusal: HTTPURLResponse(
                url: URL(string: "https://musicbrainz.org")!, statusCode: 503, httpVersion: nil,
                headerFields: ["X-RateLimit-Who": who, "X-RateLimit-Zone": "other"])!)
            error?.service = .musicBrainz
            return error
        }
        #expect(refusal("global")?.isForEveryone == true && refusal("global")?.isForSearches == false)
        #expect(refusal("search-shed")?.isForSearches == true && refusal("search-shed")?.isPassing == true)
        #expect(refusal("someone")?.isPersonal == true && refusal("someone")?.isPassing == false)
        #expect(AlbumArtError(status: 503, service: .coverArtArchive).isPassing)
        #expect(!AlbumArtError(status: 500, service: .musicBrainz).isPassing)
        let cut = URLError(.secureConnectionFailed)
        #expect(AlbumArtError(status: 0, service: .musicBrainz, network: cut).isPersonal)
        #expect(!AlbumArtError(status: 0, service: .coverArtArchive, network: cut).isPersonal)
    }

    @Test("META-024: other errors say which service failed")
    func services() async {
        let unreadable = await failure(FakeService(["musicbrainz": [(Data("<html>".utf8), 200)]]).search())
        #expect(unreadable?.status == 200 && unreadable?.service == .musicBrainz)
        let images = FakeService([
            "musicbrainz": [(json([release("a")]), 200)], "release/a/": [(Data(), 500)],
        ])
        let image = await failure(images.search())
        #expect(image?.status == 500 && image?.service == .coverArtArchive)
        let offline = await failure(
            AlbumArtSearch(version: "1", pause: .zero) { _ in throw URLError(.notConnectedToInternet) })
        #expect(offline?.network?.code == .notConnectedToInternet && offline?.service == .musicBrainz)
    }

    @Test("META-024: a service that fails is not the same as no match")
    func failure() async throws {
        await #expect(throws: AlbumArtError(status: 500)) {
            try await FakeService(["musicbrainz": [(Data(), 500)]]).search().find(query)
        }
        await #expect(throws: AlbumArtError(status: 502)) {
            try await FakeService([
                "musicbrainz": [(json([release("a")]), 200)], "release/a/": [(Data(), 502)],
            ]).search().find(query)
        }
    }
}
