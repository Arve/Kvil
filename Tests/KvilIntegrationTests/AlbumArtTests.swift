import AppKit
import KvilNetwork
import SwiftUI
import Testing

@testable import KvilLibrary
@testable import KvilUI

/// From the command to the picture, with a pretend service.
@MainActor
@Suite("Finding album art")
struct AlbumArtFinderTests {
    @MainActor private final class Service {
        var queries: [AlbumArtQuery] = []
        var answer: (AlbumArtQuery) async throws -> AlbumArtResult = { _ in .found(AlbumArtFinderTests.picture) }
        func find(_ query: AlbumArtQuery) async throws -> AlbumArtResult {
            queries.append(query)
            return try await answer(query)
        }
    }
    private struct Unreachable: Error {}

    nonisolated private static let picture: Data = {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }()

    private let rig: Rig
    private let service = Service()
    private let finder: AlbumArtFinder

    init() throws {
        rig = try Rig()
        let service = service
        finder = AlbumArtFinder(model: rig.model, search: { try await service.find($0) }, defaults: nil)
        finder.isAllowed = true
    }

    /// Albums of two tracks.
    private func scan(_ titles: [String]) async throws {
        for title in titles {
            for track in 1...2 { try rig.level("\(title)/\(track).aiff", 0.1, frames: 4_000, tags(title, track)) }
        }
        await rig.scan(titles.count * 2)
    }

    private func folders(_ titles: [String]) -> Set<String> {
        Set(titles.map { rig.folder.appending(path: "music/\($0)").path })
    }

    private var waiting: String? { if case .waiting(let text) = finder.state { text } else { nil } }
    private var result: String? { if case .finished(let text) = finder.state { text } else { nil } }

    @Test("META-024, META-025: only albums without album art in the chosen folders are looked up")
    func folders() async throws {
        try Self.picture.write(to: rig.file("Has/cover.png"))
        try await scan(["Has", "One", "Two", "Elsewhere"])
        service.answer = { $0.title == "One" ? .found(Self.picture) : .nothing }
        finder.find(in: folders(["Has", "One", "Two"]))
        #expect(await eventually { result != nil })
        #expect(result == "Found album art for 1 of 2 albums.")
        #expect(Set(service.queries.map(\.title)) == ["One", "Two"])
        #expect(service.queries.allSatisfy { $0.artist == "Jan" && $0.trackCount == 2 })
        let one = try #require(rig.albums("One").first).id
        #expect(await rig.model.hasFoundArt(one))
        #expect(await rig.model.cover(one, .grid) != nil)
        #expect(rig.model.coverRevision[one] == 1)
        finder.dismiss()
        #expect(finder.state == .idle)
    }

    @Test("SEC-003: nothing is sent without consent, which is asked for once")
    func consent() async throws {
        try await scan(["One"])
        let album = try #require(rig.albums("One").first)
        finder.isAllowed = false
        var (asked, answer) = (0, false)
        finder.ask = {
            asked += 1
            return answer
        }
        finder.find(album)
        #expect(await eventually { asked == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(service.queries.isEmpty && finder.state == .idle && !finder.isAllowed)
        answer = true
        finder.find(album)
        #expect(await eventually { result != nil })
        #expect(service.queries.count == 1 && finder.isAllowed)
        finder.find(album)
        #expect(await eventually { result == "No album art is missing." })
        #expect(asked == 2)
    }

    @Test("SEC-003: the answer is kept between launches, and can be withdrawn")
    func remembered() throws {
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let make = { AlbumArtFinder(model: rig.model, search: nil, defaults: defaults) }
        #expect(!make().isAllowed)
        make().isAllowed = true
        #expect(make().isAllowed)
        make().isAllowed = false
        #expect(!make().isAllowed)
        #expect(AlbumArtFinder.question().buttons.map(\.title) == ["Allow", "Don’t Allow"])
        #expect(AlbumArtFinder.question().informativeText.contains("IP address"))
    }

    @Test("META-025: a removed image comes back only when that album is asked for")
    func removed() async throws {
        try await scan(["One"])
        let album = try #require(rig.albums("One").first)
        finder.find(album)
        #expect(await eventually { result != nil })
        await rig.model.removeFoundArt(album.id)
        #expect(await rig.model.cover(album.id, .grid) == nil)
        finder.dismiss()
        finder.find(in: folders(["One"]))
        #expect(await eventually { result == "No album art is missing." })
        #expect(service.queries.count == 1)
        finder.dismiss()
        finder.find(album)
        #expect(await eventually { result == "Found album art for 1 of 1 album." })
        #expect(await rig.model.hasFoundArt(album.id))
    }

    @Test("META-024: it can be stopped, and started again at once")
    func stopping() async throws {
        try await scan(["One", "Two"])
        service.answer = { _ in
            try await Task.sleep(for: .seconds(60))
            return .nothing
        }
        finder.find(in: folders(["One", "Two"]))
        #expect(await eventually { finder.state == .searching(done: 0, total: 2) })
        #expect(await eventually { service.queries.count == 1 })
        service.answer = { _ in .nothing }
        finder.stop()
        finder.find(try #require(rig.albums("Two").first))
        #expect(await eventually {
            result == "Found album art for 0 of 1 album. Found at MusicBrainz, but the Cover Art Archive has no image."
        })
        #expect(service.queries.count == 2)
    }

    @Test("META-024: the message for one album says why nothing was found, and for more it does not")
    func reasonInMessage() async throws {
        try await scan(["One", "Two"])
        service.answer = { _ in .noMatch }
        finder.find(try #require(rig.albums("One").first))
        #expect(await eventually { result == "Found album art for 0 of 1 album. No clear match at MusicBrainz." })
        finder.dismiss()
        finder.find(in: folders(["One", "Two"]))
        #expect(await eventually { result == "Found album art for 0 of 2 albums." })
    }

    @Test("META-029: the IDs of an album go with the question")
    func identifiers() async throws {
        let id = "03886cd4-4eb2-3c1e-bb3a-ae13da98213f", disc = "I5l9cCSFccLKFEKS.7wqSZAorPU-"
        for track in 1...2 {
            try rig.level("One/\(track).aiff", 0.1, frames: 4_000,
                tags("One", track).merging(["TXXX": "MusicBrainz Album Id\0" + id]) { $1 })
        }
        try Data("MusicBrainz ID: \(disc)\n".utf8).write(to: rig.file("One/One.log"))
        await rig.scan(2)
        let album = try #require(rig.albums("One").first)
        await rig.model.remember(disc, [DiscRelease(id: id, group: "g")])
        finder.find(album)
        #expect(await eventually { result != nil })
        #expect(service.queries.first?.release == id && service.queries.first?.discs == [disc])
        #expect(service.queries.first?.known == [disc: [AlbumArtRelease(id: id, group: "g")]])
    }

    /// What was asked for, in order, by the whole search with pretend services. In the library's order,
    /// A has no IDs, B has a disc ID, and C and D have releases in their tags. C has no image there.
    private func rounds(_ answers: [String: Int]) async throws -> [String] {
        let ids = ["C": "cccccccc-4eb2-4c1e-bb3a-ae13da98213f", "D": "dddddddd-4eb2-4c1e-bb3a-ae13da98213f"]
        for title in ["A", "B", "C", "D"] {
            for track in 1...2 {
                let id = ids[title].map { ["TXXX": "MusicBrainz Album Id\0" + $0] } ?? [:]
                try rig.level("\(title)/\(track).aiff", 0.1, frames: 4_000, tags(title, track).merging(id) { $1 })
            }
        }
        try Data("MusicBrainz ID: I5l9cCSFccLKFEKS.7wqSZAorPU-\n".utf8).write(to: rig.file("B/B.log"))
        await rig.scan(8)
        let asked = Asked()
        asked.refusals = answers  // Once each.
        let search = AlbumArtSearch(version: "1", pause: .zero) { request in
            let url = request.url!.absoluteString
            let name = url.contains("discid") ? "disc" : url.contains("ws/2/release")
                ? "names " + (url.contains("%22A%22") ? "A" : "C") : String(url.dropFirst("https://coverartarchive.org/release/".count).prefix(9))
            await asked.add(name)
            if let status = await asked.refusal(name) { return (Data(), status) }
            switch name {
            case "disc": return (Data(#"{"releases": [{"id": "from-disc", "release-group": {"id": "g"}}]}"#.utf8), 200)
            case "names A", "names C": return (Data(#"{"releases": []}"#.utf8), 200)
            case let name where name.hasPrefix("cccc"): return (Data(), 404)
            default: return (AlbumArtFinderTests.picture, 200)
            }
        }
        let finder = AlbumArtFinder(model: rig.model, search: { try await search.find($0) }, defaults: nil)
        finder.isAllowed = true
        finder.clock = .init(now: { asked.now }, sleep: { seconds in
            asked.names.append("wait")
            asked.now += seconds
        })
        finder.note = { album, answer in asked.notes.append((album.title ?? "") + (answer == nil ? "+" : "-")) }
        finder.find(in: folders(["A", "B", "C", "D"]))
        #expect(await eventually { if case .finished(let text) = finder.state { asked.result = text; return true } else { return false } })
        #expect(asked.notes.count == Set(asked.notes).count)
        return asked.names + ["|"] + asked.notes + [asked.result]
    }
    @MainActor private final class Asked {
        var names: [String] = [], notes: [String] = [], result = ""
        var refusals: [String: Int] = [:], now = Date()
        func add(_ name: String) { names.append(name) }
        func refusal(_ name: String) -> Int? { refusals.removeValue(forKey: name) }
    }

    @Test("META-030: all release IDs are tried first, then the disc IDs, and the names last")
    func order() async throws {
        #expect(try await rounds([:]) == [
            "cccccccc-", "dddddddd-", "disc", "from-disc", "names A", "names C",
            "|", "D+", "B+", "A-", "C-", "Found album art for 2 of 4 albums.",
        ])
    }

    @Test("META-030: after a refusal only what does not need that service goes on, and the rest after a wait", arguments: [
        ("dddddddd-", ["cccccccc-", "dddddddd-", "wait", "dddddddd-", "disc", "from-disc", "names A", "names C"]),
        ("disc", ["cccccccc-", "dddddddd-", "disc", "wait", "disc", "from-disc", "names A", "names C"]),
        // The CD is not looked up twice.
        ("from-disc", ["cccccccc-", "dddddddd-", "disc", "from-disc", "wait", "from-disc", "names A", "names C"]),
        ("names A", ["cccccccc-", "dddddddd-", "disc", "from-disc", "names A", "wait", "names A", "names C"]),
    ])
    func refusedRound(at name: String, requests: [String]) async throws {
        #expect(try await rounds([name: 503]) == requests + [
            "|", "D+", "B+", "A-", "C-", "Found album art for 2 of 4 albums.",
        ])
    }

    @Test("META-030: it waits about half a minute each time, and what is asked for meanwhile goes on if it can")
    func waits() async throws {
        let id = "cccccccc-4eb2-4c1e-bb3a-ae13da98213f"
        try await scan(["A", "B"])
        for track in 1...2 {
            try rig.level("Tagged/\(track).aiff", 0.1, frames: 4_000,
                tags("Tagged", track).merging(["TXXX": "MusicBrainz Album Id\0" + id]) { $1 })
        }
        rig.model.rescan()
        #expect(await eventually { rig.model.snapshot.trackCount == 6 && rig.model.snapshot.scan == nil })
        var (now, pauses) = (Date(), [Double]())
        finder.clock = .init(now: { now }, sleep: { seconds in
            pauses.append(seconds)
            // The fifth lasts until something new is asked for.
            if pauses.count == 5 { try? await Task.sleep(for: .seconds(60)) } else { now += seconds }
        })
        service.answer = { query in
            if query.release != nil {
                #expect(pauses.count == 5, "Without waiting for MusicBrainz")
                return .found(Self.picture)
            }
            throw AlbumArtError(status: 503, service: .musicBrainz, limit: "global")
        }
        finder.find(in: folders(["A", "B"]))
        #expect(await eventually { pauses.count == 5 })
        #expect(service.queries.map(\.title) == ["A", "A", "A", "A", "A"])
        #expect(pauses.allSatisfy { (25...40).contains($0) } && Set(pauses).count > 1)
        finder.find(try #require(rig.albums("Tagged").first))
        #expect(await eventually { pauses.count >= 6 })
        #expect(service.queries.count >= 6 && service.queries[5].title == "Tagged")
        #expect(await rig.model.hasFoundArt(try #require(rig.albums("Tagged").first).id))
        service.answer = { _ in .nothing }
        #expect(await eventually { result == "Found album art for 1 of 3 albums." })
    }

    @Test("META-030: the queue survives quitting, with what was tried, and Stop empties it")
    func restart() async throws {
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await scan(["A", "B"])
        let file = rig.folder.appending(path: "db/AlbumArtQueue.json")
        let service = service
        func launch(at now: Date = Date()) -> AlbumArtFinder {
            let finder = AlbumArtFinder(
                model: rig.model, search: { try await service.find($0) }, defaults: defaults, file: file)
            finder.clock.now = { now }
            return finder
        }
        func isWaiting(_ finder: AlbumArtFinder) -> Bool { if case .waiting = finder.state { true } else { false } }
        service.answer = { [service] _ in
            if service.queries.count == 1 { return .noMatch }
            throw AlbumArtError(status: 503, service: .musicBrainz)
        }
        let first = launch()
        first.isAllowed = true
        first.find(in: folders(["A", "B"]))
        #expect(await eventually { isWaiting(first) })
        let kept = try #require(AlbumArtQueue.read(file))
        #expect(kept.items.map(\.query.title) == ["B"] && kept.waits[.musicBrainz] != nil)

        // Also the wait is kept, so that a restart is no way around it.
        let second = launch()
        second.resume()
        #expect(await eventually { isWaiting(second) })
        #expect(service.queries.count == 2)
        service.answer = { _ in .found(Self.picture) }
        let third = launch(at: Date().addingTimeInterval(3_600))
        third.resume()
        #expect(await eventually { third.state == .finished("Found album art for 1 of 1 album.") })
        #expect(service.queries.map(\.title) == ["A", "B", "B"])
        #expect(!FileManager.default.fileExists(atPath: file.path))

        kept.write(file)
        let fourth = launch()
        fourth.resume()
        #expect(await eventually { isWaiting(fourth) })
        fourth.stop()
        #expect(await eventually { !FileManager.default.fileExists(atPath: file.path) && !isWaiting(fourth) })
        // A search that is started before Kvil has gone on with the old one joins it, and its wait.
        kept.write(file)
        let early = launch()
        early.find(in: folders(["A"]))
        #expect(await eventually { isWaiting(early) })
        #expect(service.queries.count == 3 && AlbumArtQueue.read(file)?.items.map(\.query.title) == ["B", "A"])
        early.stop()
        #expect(await eventually { !FileManager.default.fileExists(atPath: file.path) })
        kept.write(file)
        fourth.isAllowed = false
        let fifth = launch()
        fifth.resume()
        #expect(fifth.state == .idle && !FileManager.default.fileExists(atPath: file.path))
        #expect(service.queries.count == 3)
        first.stop()
        second.stop()
    }

    @Test("META-029, META-030: what was answered about a CD before a restart goes with the names")
    func discAfterRestart() async throws {
        let disc = "I5l9cCSFccLKFEKS.7wqSZAorPU-"
        for track in 1...2 { try rig.level("One/\(track).aiff", 0.1, frames: 4_000, tags("One", track)) }
        try Data("MusicBrainz ID: \(disc)\n".utf8).write(to: rig.file("One/One.log"))
        await rig.scan(2)
        let album = try #require(rig.albums("One").first)
        // As it is kept when only the names are left.
        var query = try #require(AlbumArtFinder.query(album))
        (query.discs, query.step) = ([disc], .discs)
        var queue = AlbumArtQueue()
        queue.items = [.init(id: album.id, query: query, steps: [.names])]
        let file = rig.folder.appending(path: "db/AlbumArtQueue.json")
        queue.write(file)
        await rig.model.remember(disc, [DiscRelease(id: "a", group: "g"), DiscRelease(id: "b", group: "box")])
        let service = service
        let finder = AlbumArtFinder(model: rig.model, search: { try await service.find($0) }, defaults: nil, file: file)
        finder.isAllowed = true
        finder.resume()
        #expect(await eventually { service.queries.count == 1 && finder.state == .finished("Found album art for 1 of 1 album.") })
        #expect(service.queries.first?.step == .names)
        #expect(service.queries.first?.known[disc] == [
            AlbumArtRelease(id: "a", group: "g"), AlbumArtRelease(id: "b", group: "box"),
        ])
    }

    @Test("META-030: a refusal of Kvil or this address ends the search for good", arguments: [
        AlbumArtError(status: 503, service: .musicBrainz, limit: "ip"),
        AlbumArtError(status: 0, service: .musicBrainz, network: URLError(.secureConnectionFailed)),
    ])
    func blocked(_ error: AlbumArtError) async throws {
        try await scan(["A", "B"])
        finder.clock.sleep = { _ in Issue.record("It must not wait to try again") }
        service.answer = { _ in throw error }
        finder.find(in: folders(["A", "B"]))
        #expect(await eventually { result != nil })
        #expect(service.queries.count == 1)
        #expect(result?.hasSuffix("Not searched: 2 albums. Try again later.") == true)
    }

    @Test("META-030: without a network it waits, but an album that only fails is given up")
    func failures() async throws {
        try await scan(["A", "B"])
        var (now, waits) = (Date(), 0)
        finder.clock = .init(now: { now }, sleep: { seconds in (now, waits) = (now + seconds, waits + 1) })
        service.answer = { [service] _ in
            switch service.queries.count {
            case 1: throw AlbumArtError(status: 0, service: .musicBrainz, network: URLError(.notConnectedToInternet))
            case 2: throw AlbumArtError(status: 500, service: .musicBrainz)
            default: return .found(Self.picture)
            }
        }
        finder.find(in: folders(["A", "B"]))
        #expect(await eventually { result != nil })
        #expect(service.queries.map(\.title) == ["A", "A", "B"] && waits == 1)
        #expect(result?.hasPrefix("Found album art for 1 of 2 albums. MusicBrainz answered with an error (HTTP 500).") == true)
    }

    @Test("SEC-003: a yes from before IDs were sent does not count")
    func askedAgain() throws {
        let suite = "kvil-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "searchesForAlbumArt")
        #expect(!AlbumArtFinder(model: rig.model, search: nil, defaults: defaults).isAllowed)
        #expect(AlbumArtFinder.explanation.contains("MusicBrainz ID"))
    }

    @Test("META-024: it gives up when the services cannot be reached, and says so")
    func unreachable() async throws {
        let titles = ["A", "B", "C", "D", "E"]
        try await scan(titles)
        service.answer = { _ in throw Unreachable() }
        finder.find(in: folders(titles))
        #expect(await eventually { result != nil })
        #expect(service.queries.count == 3)
        #expect(result?.contains("could not be reached") == true)
    }

    @Test("META-024: a refusal ends the search, and the result says which service failed and how")
    func reasons() async throws {
        try await scan(["A", "B", "C"])
        service.answer = { [service] _ in
            if service.queries.count == 1 { return .found(Self.picture) }
            throw AlbumArtError(status: 503, service: .musicBrainz, limit: "global")
        }
        finder.find(in: folders(["A", "B", "C"]))
        #expect(await eventually { waiting != nil })
        #expect(service.queries.count == 2)  // The first refusal ends the questions for now.
        #expect(waiting?.hasPrefix("MusicBrainz is too busy for everyone right now (HTTP 503). Trying again at ") == true)
        #expect(waiting?.hasSuffix(". Left to search: 2 albums.") == true)
        finder.stop()
        #expect(await eventually { result == "Found album art for 1 of 3 albums." })
        #expect(
            AlbumArtFinder.reason(AlbumArtError(status: 503, service: .musicBrainz, limit: "search-shed"))
                == "MusicBrainz is too busy for searches right now (HTTP 503).")
        #expect(
            AlbumArtFinder.reason(AlbumArtError(status: 503, service: .musicBrainz, limit: "ip"))
                == "MusicBrainz is limiting requests from Kvil or your address (HTTP 503, ip).")
        #expect(
            AlbumArtFinder.reason(AlbumArtError(status: 429, service: .coverArtArchive))
                == "Cover Art Archive refuses requests right now (HTTP 429).")
        #expect(
            AlbumArtFinder.reason(AlbumArtError(status: 500, service: .coverArtArchive))
                == "Cover Art Archive answered with an error (HTTP 500).")
        #expect(
            AlbumArtFinder.reason(AlbumArtError(status: 200, service: .musicBrainz))
                == "MusicBrainz sent an answer that Kvil cannot read.")
        let offline = URLError(
            .notConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: "You are offline."])
        #expect(
            AlbumArtFinder.reason(AlbumArtError(status: 0, service: .musicBrainz, network: offline))
                == "MusicBrainz could not be reached: You are offline (error -1009).")
    }

    @Test("META-025: albums without a name, and singles without an album tag, are not looked up")
    func unnamed() {
        var album = LibraryAlbum(
            id: 1, title: "Rites", artist: "Jan", isCompilation: false, isInferred: false, isSingle: false,
            hasNumberClash: false, trackCount: 3, genres: [], isFavorite: false)
        #expect(AlbumArtFinder.query(album) == AlbumArtQuery(artist: "Jan", title: "Rites", trackCount: 3))
        album.artist = nil
        #expect(AlbumArtFinder.query(album) == nil)
        album.isCompilation = true
        #expect(AlbumArtFinder.query(album)?.artist == "Various Artists")
        album.title = nil
        #expect(AlbumArtFinder.query(album) == nil)
        (album.title, album.isSingle) = ("Rites", true)
        #expect(AlbumArtFinder.query(album)?.isSingle == true)
        album.isInferred = true
        #expect(AlbumArtFinder.query(album) == nil)
    }

    @Test("META-024: singles with an album tag are looked up too, also in a folder")
    func singles() async throws {
        try rig.level("Songs/1.aiff", 0.1, frames: 4_000, tags("One", 1))
        try rig.level("Songs/2.aiff", 0.1, frames: 4_000, ["TIT2": "Loose", "TPE1": "Jan"])
        await rig.scan(2)
        #expect(rig.model.albums.count == 2 && rig.model.albums.allSatisfy(\.isSingle))
        finder.find(in: folders(["Songs"]))
        #expect(await eventually { result == "Found album art for 1 of 1 album." })
        #expect(service.queries == [AlbumArtQuery(artist: "Jan", title: "One", trackCount: 1, isSingle: true)])
        #expect(await rig.model.hasFoundArt(try #require(rig.albums("One").first).id))
    }
}

extension AlbumArtFinderTests {
    @Test("UI-037, META-024: progress and results never change the size of the window's content")
    func size() async throws {
        try await scan(["One"])
        // macOS sometimes asks for the height at almost no width, where text has one letter a line.
        func heights() -> [CGFloat] {
            [1, 40, 160, 300].map { width in
                NSHostingController(rootView: Color.clear.frame(minHeight: 100).albumArtStatus(finder))
                    .sizeThatFits(in: CGSize(width: width, height: 0)).height
            }
        }
        let before = heights()
        service.answer = { _ in
            try await Task.sleep(for: .milliseconds(300))
            return .nothing
        }
        finder.find(try #require(rig.albums("One").first))
        #expect(await eventually { finder.state == .searching(done: 0, total: 1) })
        #expect(heights() == before)
        #expect(await eventually { result != nil })
        #expect(heights() == before)
    }
}
