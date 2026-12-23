import Testing

@testable import MusicaLibrary

struct DiscMarkerTests {
    @Test(
        "META-012: disc markers from the specification table",
        arguments: [
            ("Disc 1", "", 1), ("Disc01", "", 1), ("CD01", "", 1), ("CD 1", "", 1),
            ("CD 01", "", 1), ("CD:1", "", 1), ("disk_2", "", 2), ("Rites - CD1", "rites", 1),
            ("Rites (Disc 2)", "rites", 2), ("Rites [CD 03]", "rites", 3),
            ("Rites-CD:4", "rites", 4), ("Rites CD5 - Live", "rites", 5),
            ("Rites - Disc 6 (Bonus)", "rites", 6),
        ])
    func matches(folder: String, title: String, disc: Int) throws {
        let marker = try #require(DiscMarker(folder))
        #expect(comparisonKey(marker.title) == title)
        #expect(marker.disc == disc)
    }

    @Test(
        "META-012: names that are not disc markers",
        arguments: ["Rites", "Discovery 1", "ABCD1", "Disco 2000", "CD Baby Hits", "1999"])
    func nonMatches(folder: String) {
        #expect(DiscMarker(folder) == nil)
    }
}
