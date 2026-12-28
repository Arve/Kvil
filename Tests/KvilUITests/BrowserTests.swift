import AppKit
import KvilLibrary
import Testing

@testable import KvilUI

@MainActor
struct BrowserTests {
    private let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
    private let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)

    @Test("KEY-002: arrows without Cmd do not change the volume")
    func volumeKeys() {
        #expect(KeyAction.action(for: up, in: .init()) == nil)
        #expect(KeyAction.action(for: down, in: .init()) == nil)
        #expect(KeyAction.action(for: up, in: .init(acceptsTyping: true)) == nil)
    }

    @Test("Cmd with an arrow stays with the text being edited, and is a shortcut otherwise")
    func commandArrows() {
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        for key in [up, down, left] {
            #expect(KeyAction.belongsToText(key, isCommand: true, isEditing: true))
            #expect(!KeyAction.belongsToText(key, isCommand: true, isEditing: false))
            #expect(!KeyAction.belongsToText(key, isCommand: false, isEditing: true))
        }
        #expect(!KeyAction.belongsToText("f", isCommand: true, isEditing: true))
    }

    @Test("Space plays and pauses, except while typing")
    func space() {
        #expect(KeyAction.action(for: " ", in: .init()) == .togglePlay)
        #expect(KeyAction.action(for: " ", in: .init(isEditing: true)) == nil)
        #expect(
            KeyAction.action(for: " ", in: .init(acceptsTyping: true, isTyping: true)) == .type(" "))
    }

    @Test("KEY-001: letters reach the artist list, control keys do not")
    func letters() {
        #expect(KeyAction.action(for: "b", in: .init(acceptsTyping: true)) == .type("b"))
        #expect(KeyAction.action(for: "b", in: .init()) == nil)
        #expect(KeyAction.action(for: "\r", in: .init(acceptsTyping: true)) == nil)
    }

    @Test("The chosen artist and genre stay when the list reports that none is chosen")
    func keepsChoice() {
        let browser = Browser()
        browser.choose("artist:1", in: .artists)
        browser.choose("Pop", in: .genres)
        browser.choose(nil, in: .artists)
        browser.choose(nil, in: .genres)
        #expect(browser.selectedGroup == [.artists: "artist:1", .genres: "Pop"])
        browser.choose("artist:2", in: .artists)
        #expect(browser.selectedGroup[.artists] == "artist:2")
    }

    @Test("KEY-001: letters typed together narrow the match, and a pause starts again")
    func typing() {
        let browser = Browser()
        browser.section = .artists
        browser.groupNames = ["Abba", "Bach", "Beatles", "Eno"]
        let start = Date()
        browser.type("b", at: start)
        #expect(browser.selectedGroup[.artists] == "Bach")
        browser.type("e", at: start + 0.5)
        #expect(browser.selectedGroup[.artists] == "Beatles")
        browser.type("e", at: start + 3)
        #expect(browser.selectedGroup[.artists] == "Eno")
        browser.section = .albums
        #expect(!browser.acceptsTyping)
    }

    @Test("Opening an album leaves Now Playing, and changing section starts from its top")
    func navigation() {
        let browser = Browser()
        browser.isNowPlaying = true
        browser.showAlbum(3)
        browser.showAlbum(3)
        #expect(browser.path == [.album(3)])
        #expect(!browser.isNowPlaying)
        browser.section = .genres
        #expect(browser.path.isEmpty)
    }

    @Test("UI-047: clicking the open section leaves the album, and keeps the chosen artist")
    func sectionPage() {
        let browser = Browser()
        browser.section = .artists
        browser.choose("artist:1", in: .artists)
        browser.open(.artistID(1))
        browser.showAlbum(3)
        browser.showSectionPage()
        #expect(browser.path.isEmpty)
        #expect(browser.section == .artists && browser.selectedGroup[.artists] == "artist:1")
    }

    @Test("UI-038: the page of what plays opens once, and is not restored at the next launch")
    func playingPage() {
        let browser = Browser()
        browser.showPlaying()
        browser.showAlbum(3)
        #expect(browser.path == [.playing, .album(3)])
        #expect(browser.place.path == [.album(3)])
        browser.isNowPlaying = true
        browser.showPlaying()
        #expect(browser.path == [.playing] && !browser.isNowPlaying)
        browser.closeMissing([])
        #expect(browser.path == [.playing])
    }

    @Test("UI-048: recently added albums open from Home, stay after a restart, and Back leads to Home")
    func recentlyAdded() throws {
        let browser = Browser()
        browser.open(.recentlyAdded)
        browser.open(.album(3))
        browser.closeMissing([])
        #expect(browser.section == .home && browser.path == [.recentlyAdded])
        let place = try JSONDecoder().decode(Browser.Place.self, from: JSONEncoder().encode(browser.place))
        let next = Browser()
        next.place = place
        #expect(next.section == .home && next.path == [.recentlyAdded])
        next.path.removeLast()
        #expect(next.section == .home && next.path.isEmpty)
    }

    @Test("AUD-012: the display is kept awake only while asked")
    func sleep() {
        let guardian = SleepGuard()
        guardian.set(true)
        guardian.set(true)
        #expect(guardian.isActive)
        guardian.set(false)
        #expect(!guardian.isActive)
    }
}
