import SwiftUI

/// A row of tiles that scrolls sideways. While the pointer is over it, buttons at the edges move it
/// towards whatever does not fit (UI-046).
struct AlbumShelf<Tiles: View>: View {
    /// The space before the first tile and after the last.
    let margin: CGFloat
    /// Of the pictures, which the buttons are level with.
    var height = ShelfScroll.tile
    @ViewBuilder let tiles: Tiles
    @ViewState private var position = ScrollPosition()
    @ViewState private var sides = ShelfScroll.Sides()
    @ViewState private var isHovered = false
    /// The side last clicked. Its button stays until the pointer leaves, so that one click too many
    /// does not open the album under it.
    @ViewState private var isKeptForward: Bool?
    @ViewState private var latest = Latest()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// Changes at every step of a scroll, so views must not depend on it.
    private final class Latest { var scroll = ShelfScroll() }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: ShelfScroll.spacing) { tiles }
        }
        .contentMargins(.horizontal, margin, for: .scrollContent)
        .scrollIndicators(.never)
        .scrollPosition($position)
        .onScrollGeometryChange(for: ShelfScroll.self) {
            ShelfScroll(
                offset: $0.contentOffset.x + $0.contentInsets.leading,
                visible: $0.containerSize.width,  // Without the margins.
                content: $0.contentSize.width)
        } action: { _, new in
            latest.scroll = new
            if new.sides != sides { sides = new.sides }
        }
        .overlay(alignment: .top) {
            HStack {
                if isHovered, sides.before || isKeptForward == false {
                    button("Previous", "chevron.compact.left", isForward: false, leadsOn: sides.before)
                }
                Spacer()
                if isHovered, sides.after || isKeptForward == true {
                    button("Next", "chevron.compact.right", isForward: true, leadsOn: sides.after)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: height)  // Level with the middle of the album art.
        }
        .onHover {
            isHovered = $0
            if !$0 { isKeptForward = nil }
        }
    }

    private func button(
        _ title: LocalizedStringKey, _ image: String, isForward: Bool, leadsOn: Bool
    ) -> some View {
        Button {
            isKeptForward = isForward
            let target = latest.scroll.target(isForward: isForward)
            withAnimation(reducesMotion ? nil : .smooth) { position.scrollTo(x: target) }
        } label: {
            Label(title, systemImage: image)
                .labelStyle(.iconOnly).font(.system(size: 30, weight: .medium))
                // A button that is see-through as a whole would let clicks through to the album.
                .foregroundStyle(leadsOn ? .primary : .tertiary)
                .frame(width: 28, height: 52)
                .background(.regularMaterial, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain).help(title)
    }
}

/// Where a shelf is, and where its buttons take it.
struct ShelfScroll: Equatable {
    static let tile: CGFloat = 170
    static let spacing: CGFloat = 20

    struct Sides: Equatable {
        var before = false
        var after = false
    }

    var offset: CGFloat = 0
    /// The width between the margins, and that of all tiles.
    var visible: CGFloat = 0
    var content: CGFloat = 0

    private var end: CGFloat { max(0, content - visible) }
    /// A point or so may be left by rounding.
    var sides: Sides { Sides(before: offset > 2, after: offset < end - 2) }

    /// As many tiles on as are shown in full, beginning with a whole tile. Never past the ends.
    func target(isForward: Bool) -> CGFloat {
        let step = Self.tile + Self.spacing
        let count = max(1, ((visible + Self.spacing) / step).rounded(.down))
        let first = isForward ? (offset / step + 0.01).rounded(.down) : (offset / step - 0.01).rounded(.up)
        return min(end, max(0, (first + (isForward ? count : -count)) * step))
    }
}
