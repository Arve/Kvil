import AppKit
import Foundation
import Testing

@testable import ABTest

@MainActor
struct TuningTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "tuning-\(UUID().uuidString)/result.json")
    private let size = Parameter("size", group: "Stars", name: "Size", range: 0...2, start: 1)
    private let light = Parameter("light", group: "Stars", name: "Light", range: 0...10, start: 3)
    private let hour = Parameter("hour", group: "View", name: "Hour", range: 0...24, start: 0, isView: true)

    init() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    private func tuning(_ parameters: [Parameter]? = nil) -> Tuning {
        Tuning(test: "Sky", parameters: parameters ?? [size, light, hour], file: file)
    }
    private var saved: TuneRecord? { SavedFile.read(TuneRecord.self, file) }

    @Test("Changes are saved by themselves, with the start, and without what is only for looking")
    func saves() async throws {
        let tuning = tuning()
        #expect(saved?.values == ["size": 1, "light": 3])
        tuning.set(size, 1.5)
        tuning.set(hour, 7)
        for _ in 0..<100 where saved?.values["size"] != 1.5 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(saved?.values == ["size": 1.5, "light": 3] && saved?.start == ["size": 1, "light": 3])
        #expect(saved?.ended == nil)
    }

    @Test("Values stay in their range, and can be reset")
    func ranges() {
        let tuning = tuning()
        tuning.set(size, 99)
        tuning.set(light, .nan)
        #expect(tuning.values["size"] == 2 && tuning.values["light"] == 3)
        #expect(tuning.isChanged(size) && !tuning.isChanged(light))
        tuning.reset()
        #expect(tuning.values == ["size": 1, "light": 3, "hour": 0])
    }

    @Test("The start values can be looked at without losing anything, until something is changed")
    func start() {
        let tuning = tuning()
        tuning.set(size, 1.5)
        tuning.set(hour, 7)
        tuning.showsStart = true
        #expect(tuning.shown == ["size": 1, "light": 3, "hour": 7] && tuning.values["size"] == 1.5)
        tuning.set(light, 4)
        #expect(tuning.shown == ["size": 1.5, "light": 4, "hour": 7])
    }

    @Test("Goes on after a stop, without values that no longer fit, and never writes over an ended result")
    func continues() {
        var first: Tuning? = tuning()
        first?.set(size, 1.5)
        first?.set(light, 9)
        first?.end()
        first?.set(size, 0.5)
        #expect(saved?.values == ["size": 1.5, "light": 9] && saved?.ended != nil)
        first = nil
        #expect(tuning().values["size"] == 1)
        let old = file.deletingLastPathComponent().appending(path: "result-old-1.json")
        #expect(SavedFile.read(TuneRecord.self, old)?.values["size"] == 1.5)

        _ = SavedFile.write(TuneRecord(test: "Sky", started: .now, values: ["size": 1.5, "light": 9], start: [:]), to: file)
        #expect(tuning([size, Parameter("light", group: "", name: "", range: 0...5, start: 2)]).values == ["size": 1.5, "light": 2])
    }

    private final class Picture: NSView, TunedView {
        var values: [String: Double] = [:]
        func show(_ moment: Moment) {}
        func tune(_ values: [String: Double]) { self.values = values }
    }

    @Test("Each track gets its own picture with the chosen values")
    func tracks() async {
        let tuning = tuning()
        tuning.set(size, 1.5)
        var asked: [Int] = []
        let model = TuneModel(title: "", tuning: tuning, tracks: ["a", "b"], shape: 16.0 / 9) { index in
            asked.append(index)
            return (nil, Picture())
        }
        await model.work?.value
        #expect((model.view as? Picture)?.values["size"] == 1.5)
        let first = model.view
        model.go(to: 1)
        await model.work?.value
        #expect(model.view !== first && (model.view as? Picture)?.values["size"] == 1.5)
        model.go(to: 2)
        #expect(asked == [0, 1] && model.index == 1)
        model.end()
        #expect(model.view == nil && tuning.isEnded)
    }

    @Test("A wide picture keeps its shape and fills the area")
    func shape() {
        let wide = Arrangement.frames(1, in: CGSize(width: 1_600, height: 1_200), shape: 16.0 / 9)[0]
        #expect(wide.width == 1_600 && wide.height == 900 && wide.minY == 150)
        #expect(Arrangement.frames(1, in: CGSize(width: 1_600, height: 450), shape: 16.0 / 9)[0].width == 800)
    }
}
