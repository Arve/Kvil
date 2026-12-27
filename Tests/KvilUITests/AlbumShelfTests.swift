import Foundation
import Testing

@testable import KvilUI

struct AlbumShelfTests {
    /// Ten tiles, of which four and a half fit.
    private func scroll(_ offset: CGFloat) -> ShelfScroll {
        ShelfScroll(offset: offset, visible: 850, content: 10 * 190 - 20)
    }

    @Test("UI-046: a button is offered only towards tiles outside the view")
    func sides() {
        #expect(scroll(0).sides == .init(before: false, after: true))
        #expect(scroll(400).sides == .init(before: true, after: true))
        #expect(scroll(1030).sides == .init(before: true, after: false))
        // Everything fits.
        #expect(ShelfScroll(offset: 0, visible: 850, content: 740).sides == .init())
        // Pulled past the ends.
        #expect(scroll(-30).sides.before == false && scroll(1060).sides.after == false)
    }

    @Test("UI-046: a click moves by the tiles that are fully visible, and stops at the ends")
    func steps() {
        #expect(scroll(0).target(isForward: true) == 760)
        #expect(scroll(760).target(isForward: true) == 1030)
        #expect(scroll(1030).target(isForward: false) == 380)
        #expect(scroll(380).target(isForward: false) == 0)
        // From the middle of a tile, the one that is cut off is never skipped.
        #expect(scroll(100).target(isForward: true) == 760)
        #expect(scroll(860).target(isForward: false) == 190)
        // A window narrower than one tile still moves.
        #expect(ShelfScroll(offset: 0, visible: 120, content: 1880).target(isForward: true) == 190)
    }

    @Test("UI-046: clicking on reaches every tile, at any width", arguments: [120, 300, 555, 850, 1400])
    func reachesAll(visible: CGFloat) {
        var shelf = ShelfScroll(offset: 0, visible: visible, content: 1880)
        var clicks = 0
        while shelf.sides.after, clicks < 50 {
            let target = shelf.target(isForward: true)
            #expect(target > shelf.offset)
            // No gap between what was seen and what is seen next.
            if visible >= ShelfScroll.tile { #expect(target <= shelf.offset + visible + ShelfScroll.spacing) }
            shelf.offset = target
            clicks += 1
        }
        #expect(!shelf.sides.after && shelf.sides.before)
        while shelf.sides.before, clicks < 100 {
            #expect(shelf.target(isForward: false) < shelf.offset)
            shelf.offset = shelf.target(isForward: false)
            clicks += 1
        }
        #expect(shelf.offset == 0)
    }
}
