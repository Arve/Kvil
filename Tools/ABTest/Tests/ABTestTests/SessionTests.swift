import Foundation
import Testing

@testable import ABTest

@MainActor
struct SessionTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "abtest-\(UUID()).json")
    private let trials = (0..<10).flatMap { track in
        ["Record", "Flight"].map {
            Trial(id: "\(track)-\($0)", group: "\(track)", kind: $0, question: "?", title: "Track \(track)", facts: ["level": Double(track)])
        }
    }
    private func session() -> Session { Session(test: "Test", versions: ("20", "40"), trials: trials, file: file) }
    private func saved() throws -> Record {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Record.self, from: Data(contentsOf: file))
    }
    private func clean() {
        let name = file.deletingPathExtension().lastPathComponent
        let folder = file.deletingLastPathComponent()
        for old in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where old.hasPrefix(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: old))
        }
    }

    @Test("Each version is on the left in half of the trials of a kind, and groups stay together")
    func arrangement() {
        var generator = SystemRandomNumberGenerator()
        var orders = Set<[String]>(), lefts = Set<[String]>()
        for _ in 0..<50 {
            let entries = Session.arrange(trials, ("20", "40"), using: &generator)
            #expect(Set(entries.map(\.trial.id)) == Set(trials.map(\.id)) && entries.count == 20)
            for kind in ["Record", "Flight"] {
                #expect(entries.count { $0.trial.kind == kind && $0.left == "20" } == 5)
            }
            #expect(entries.allSatisfy { Set([$0.left, $0.right]) == ["20", "40"] })
            for pair in stride(from: 0, to: 20, by: 2) { #expect(entries[pair].trial.group == entries[pair + 1].trial.group) }
            orders.insert(entries.map(\.trial.id))
            lefts.insert(entries.sorted { $0.trial.id < $1.trial.id }.map(\.left))
        }
        #expect(orders.count > 40 && lefts.count > 40)
    }

    @Test("The preferred version is the one on the chosen side, and is saved at once")
    func answers() throws {
        defer { clean() }
        let session = session()
        for (index, answer) in [Answer.left, .right, .noDifference].enumerated() {
            session.go(to: index)
            session.answer(answer)
        }
        let entries = try saved().entries
        #expect(entries[0].preferred == entries[0].left)
        #expect(entries[1].preferred == entries[1].right)
        #expect(entries[2].preferred == "noDifference")
        #expect(entries[3].preferred == nil && entries[3].answer == nil)
        #expect(entries.count == 20 && session.answered == 3)
    }

    @Test("Going back changes nothing until another answer is given")
    func goingBack() throws {
        defer { clean() }
        let session = session()
        session.answer(.left)
        session.go(to: 5)
        session.go(to: 0)
        session.go(to: 99)
        #expect(session.index == 0 && session.current?.answer == .left && session.answered == 1)
        session.answer(.left)
        #expect(session.current?.changes == 0)
        session.answer(.right)
        #expect(session.current?.changes == 1)
        #expect(try saved().entries[0].preferred == session.current?.right)
    }

    @Test("A test that was not ended goes on with the same sides")
    func resuming() {
        defer { clean() }
        let first = session()
        first.answer(.right)
        let second = session()
        #expect(second.record.entries.map(\.left) == first.record.entries.map(\.left))
        #expect(second.record.entries[0].answer == .right && second.index == 1)
    }

    @Test("After the end nothing changes, and a new test keeps the old result")
    func ending() throws {
        defer { clean() }
        let first = session()
        first.answer(.left)
        first.end()
        first.answer(.right)
        first.go(to: 3)
        let record = try saved()
        #expect(record.ended != nil)
        #expect(record.entries[0].answer == .left && first.index == 0)
        var counted = 0
        for kind in first.counts { counted += kind.counts.values.reduce(0, +) }
        #expect(counted == 20)
        #expect(session().answered == 0)
        let old = file.deletingPathExtension().path + "-old-1.json"
        #expect(FileManager.default.fileExists(atPath: old))
    }

    @Test("A result that cannot be saved is told")
    func unsaved() {
        let session = Session(
            test: "Test", versions: ("20", "40"), trials: trials, file: URL(filePath: "/nowhere/at/all.json"))
        #expect(session.problem != nil)
    }
}

struct PlatterTests {
    /// Each sample tells where it is.
    private let sound = [(0..<44_100).map { Float($0) }, (0..<44_100).map { -Float($0) }]
    private func render(_ platter: inout Platter, _ frames: Int, _ sound: [[Float]]? = nil) -> [[Float]] {
        var one = [Float](repeating: 9, count: frames), two = one
        one.withUnsafeMutableBufferPointer { left in
            two.withUnsafeMutableBufferPointer { right in
                platter.render(sound ?? self.sound, rate: 44_100, volume: 1, to: [left, right])
            }
        }
        return [one, two]
    }

    @Test("Plays at the normal speed, both sides alike, and stops at the end")
    func plays() {
        var platter = Platter(isPlaying: true)
        _ = render(&platter, 10_000)
        let before = platter.position
        let sides = render(&platter, 1_000)
        #expect(abs(platter.position - before - 1_000) < 1)
        #expect(abs(sides[0][999] - Float(platter.position)) < 1)
        #expect(sides[1][999] == -sides[0][999])
        _ = render(&platter, 60_000)
        #expect(platter.position == 44_099 && !platter.isPlaying && platter.speed == 0)
    }

    @Test("Follows a hand in both directions, also while it plays, and goes on when it lets go")
    func scratches() {
        for plays in [true, false] {
            var platter = Platter(position: 20_000, isPlaying: plays)
            platter.hand = 10_000
            _ = render(&platter, 500)
            #expect(platter.speed < -1)
            _ = render(&platter, 40_000)
            #expect(abs(platter.position - 10_000) < 10)
            platter.hand = 15_000
            _ = render(&platter, 500)
            #expect(platter.speed > 1)
            _ = render(&platter, 40_000)
            platter.hand = nil
            _ = render(&platter, 2_000)
            #expect(plays ? platter.position > 16_500 : abs(platter.position - 15_000) < 10)
        }
    }

    @Test("Is silent when it stands still, and when there is nothing to play")
    func silence() {
        var platter = Platter(position: 5_000)
        #expect(render(&platter, 100)[0].allSatisfy { $0 == 0 })
        platter.isPlaying = true
        #expect(render(&platter, 100, [[], []])[0].allSatisfy { $0 == 0 })
        platter.hand = -.infinity
        _ = render(&platter, 100)
        #expect(platter.position >= 0)
    }
}

@MainActor
struct ArrangementTests {
    @Test("Pictures are inside the area, equally large and apart from each other, in reading order")
    func frames() {
        for area in [CGSize(width: 1_660, height: 780), CGSize(width: 500, height: 900), CGSize(width: 900, height: 300)] {
            for count in 1...7 {
                let frames = Arrangement.frames(count, in: area)
                #expect(frames.count == count && Set(frames.map(\.width)).count == 1)
                for (index, frame) in frames.enumerated() {
                    #expect(CGRect(origin: .zero, size: area).insetBy(dx: -1, dy: -1).contains(frame))
                    for other in frames[(index + 1)...] {
                        #expect(!frame.intersects(other))
                        #expect(other.minY < frame.minY || other.minX > frame.minX)
                    }
                }
            }
        }
        #expect(Arrangement.frames(5, in: CGSize(width: 1_660, height: 780))[0].width == 382)
        #expect(Arrangement.frames(0, in: .zero).isEmpty)
    }

    @Test("Versions can be hidden, but never all of them")
    func hiding() {
        let model = CompareModel(title: "", names: ["a", "b", "c"]) { (nil, []) }
        for index in 0..<3 { model.show(index, false) }
        #expect(model.hidden == [0, 1])
        model.show(0, true)
        #expect(model.hidden == [1])
    }
}
