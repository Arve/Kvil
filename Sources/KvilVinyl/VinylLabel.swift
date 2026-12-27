import AppKit
import CoreText

/// The paper in the middle: the album cover (VIN-014). Without one: two colours, with the title above
/// and the artist below, as in `Mockups/p4a-now-playing.png`.
public struct VinylLabel: Equatable, Sendable {
    public struct Ink: Equatable, Sendable {
        public var red, green, blue: Double
        public init(_ red: Double, _ green: Double, _ blue: Double) {
            (self.red, self.green, self.blue) = (red, green, blue)
        }
        var brightness: Double { 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) }
        private func linear(_ value: Double) -> Double { pow(value, 2.2) }
        var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    }
    var cover: CGImage?
    public var title: String
    public var artist: String
    public var upper: Ink
    public var lower: Ink

    /// - Parameter cover: Fills the label. The rest is used only without it.
    public init(cover: CGImage? = nil, title: String, artist: String, upper: Ink, lower: Ink) {
        self.cover = cover
        (self.title, self.artist, self.upper, self.lower) = (title, artist, upper, lower)
    }

    /// Square, with the label touching the sides.
    func image(size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let full = CGFloat(size)
        if let cover, cover.width > 0, cover.height > 0 {
            // Fills the square. What sticks out on the longer side is cut off.
            let scale = full / CGFloat(min(cover.width, cover.height))
            let (width, height) = (CGFloat(cover.width) * scale, CGFloat(cover.height) * scale)
            context.interpolationQuality = .high
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: full, height: full))
            context.draw(
                cover,
                in: CGRect(x: (full - width) / 2, y: (full - height) / 2, width: width, height: height))
            return context.makeImage()
        }
        let stripe = full * 0.07
        context.setFillColor(lower.cg)
        context.fill(CGRect(x: 0, y: 0, width: full, height: full / 2))
        context.setFillColor(upper.cg)
        context.fill(CGRect(x: 0, y: full / 2, width: full, height: full / 2))
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 1))
        context.fill(CGRect(x: 0, y: (full - stripe) / 2, width: full, height: stripe))
        draw(title, on: upper, centre: 0.695, size: full, in: context)
        draw(artist, on: lower, centre: 0.305, size: full, in: context)
        return context.makeImage()
    }

    private func draw(_ text: String, on paper: Ink, centre: CGFloat, size: CGFloat, in context: CGContext) {
        guard !text.isEmpty else { return }
        let colour = paper.brightness > 0.3 ? CGColor(gray: 0.08, alpha: 1) : CGColor(gray: 0.97, alpha: 1)
        func lines(_ points: CGFloat, _ width: CGFloat) -> [CTLine] {
            let font = NSFont.systemFont(ofSize: points, weight: .semibold)
            let string = NSAttributedString(
                string: text,
                attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour])
            let setter = CTTypesetterCreateWithAttributedString(string)
            var (lines, start) = ([CTLine](), 0)
            while start < string.length {
                let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width))
                lines.append(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)))
                start += count
            }
            return lines
        }
        // As large as fits on two lines.
        let width = size * 0.72
        var points = size * 0.095
        var set = lines(points, width)
        while points > size * 0.045, set.count > 2 || set.contains(where: { Self.width($0) > width }) {
            points *= 0.93
            set = lines(points, width)
        }
        if set.count > 2 {
            // Too long all the same.
            let end = CTLineCreateWithAttributedString(NSAttributedString(
                string: "…", attributes: [.font: NSFont.systemFont(ofSize: points, weight: .semibold),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour]))
            set = [set[0], CTLineCreateTruncatedLine(set[1], Double(Self.width(set[1]) * 0.93), .end, end) ?? set[1]]
        }
        let spacing = points * 1.15
        var y = size * centre + spacing * CGFloat(set.count - 1) / 2 - points * 0.35
        for line in set {
            context.textPosition = CGPoint(x: (size - Self.width(line)) / 2, y: y)
            CTLineDraw(line, context)
            y -= spacing
        }
    }
    private static func width(_ line: CTLine) -> CGFloat {
        CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
    }
}
