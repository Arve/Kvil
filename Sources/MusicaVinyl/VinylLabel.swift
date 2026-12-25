import AppKit
import CoreText

/// The paper in the middle: two colours of the cover, with the title above and the artist below, as in
/// `Mockups/p4a-now-playing.png`.
public struct VinylLabel: Equatable, Sendable {
    public struct Ink: Equatable, Sendable {
        public var red, green, blue: Double
        public init(_ red: Double, _ green: Double, _ blue: Double) {
            (self.red, self.green, self.blue) = (red, green, blue)
        }
        var brightness: Double { 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) }
        private func linear(_ value: Double) -> Double { pow(value, 2.2) }
        func distance(_ other: Ink) -> Double {
            let (r, g, b) = (red - other.red, green - other.green, blue - other.blue)
            return (r * r + g * g + b * b).squareRoot()
        }
        var saturation: Double {
            let top = max(red, green, blue)
            return top > 0 ? (top - min(red, green, blue)) / top : 0
        }
        func scaled(_ factor: Double) -> Ink { Ink(red * factor, green * factor, blue * factor) }
        var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    }
    public var title: String
    public var artist: String
    public var upper: Ink
    public var lower: Ink

    public init(title: String, artist: String, upper: Ink, lower: Ink) {
        (self.title, self.artist, self.upper, self.lower) = (title, artist, upper, lower)
    }

    /// The two colours that say most about a cover. Nil if it cannot be read.
    public static func inks(of cover: CGImage) -> (upper: Ink, lower: Ink)? {
        let size = 48
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(cover, in: CGRect(x: 0, y: 0, width: size, height: size))

        var groups: [Int: (count: Double, red: Double, green: Double, blue: Double)] = [:]
        for pixel in 0..<(size * size) {
            let (r, g, b) = (pixels[pixel * 4], pixels[pixel * 4 + 1], pixels[pixel * 4 + 2])
            let key = Int(r >> 5) << 6 | Int(g >> 5) << 3 | Int(b >> 5)
            var group = groups[key] ?? (0, 0, 0, 0)
            group.count += 1
            group.red += Double(r) / 255
            group.green += Double(g) / 255
            group.blue += Double(b) / 255
            groups[key] = group
        }
        let inks = groups.sorted { $0.key < $1.key }.map { _, group in
            let ink = Ink(group.red / group.count, group.green / group.count, group.blue / group.count)
            // Strong colours stand out, even where they cover little.
            return (ink, group.count.squareRoot() * (0.25 + ink.saturation * max(ink.red, ink.green, ink.blue)))
        }
        guard let first = inks.max(by: { $0.1 < $1.1 })?.0 else { return nil }
        let second = inks.max { $0.1 * min(0.6, $0.0.distance(first)) < $1.1 * min(0.6, $1.0.distance(first)) }?.0
        let one = printed(first)
        var two = printed(second ?? first)
        if one.distance(two) < 0.15 { two = one.scaled(one.brightness > 0.1 ? 0.6 : 1.7) }
        return (one, two)
    }

    /// Not so dark that the label disappears in the record, or so bright that it glares.
    private static func printed(_ ink: Ink) -> Ink {
        let top = max(ink.red, ink.green, ink.blue)
        if top < 0.28 { return Ink(ink.red + 0.28 - top, ink.green + 0.28 - top, ink.blue + 0.28 - top) }
        // The white stripe has to stand out from the paper.
        let palest = 0.45
        if ink.brightness > palest, ink.saturation < 0.35 {
            return ink.scaled(pow(palest / ink.brightness, 1 / 2.2))
        }
        return top > 0.92 ? ink.scaled(0.92 / top) : ink
    }

    /// Square, with the label touching the sides.
    func image(size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let full = CGFloat(size)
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
