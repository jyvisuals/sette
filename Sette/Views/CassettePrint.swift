import SwiftUI

/// The J-card and the sticker use the same square source. Keep that source intact for Now Playing and the lock screen.
struct CassettePrint: View {
    let image: UIImage
    var jacket = false
    /// Nil leaves the choice to the cover. 0…1 fills the label and slides the art. Below zero never fills.
    var fill: Double?
    @State private var printImage: (source: UIImage, fill: Double?, result: UIImage)?

    private var cache: PrintShop { jacket ? .jackets : .labels }

    var body: some View {
        Group {
            if let now = printImage, now.source === image, now.fill == fill {
                Image(uiImage: now.result).resizable()
            } else if let result = cache.cached(image, fill: fill) {
                Image(uiImage: result).resizable()
            } else if let last = printImage, last.source === image {
                Image(uiImage: last.result).resizable()
            } else {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .task(id: PrintKey(image, fill: fill)) {
            if let result = await cache.render(image, fill: fill), !Task.isCancelled {
                printImage = (image, fill, result)
            }
        }
    }

    /// Where this cover sits when it fills the label and nobody has chosen. Nil when it doesn’t fill it.
    static func slide(_ image: UIImage) async -> Double? { await PrintShop.labels.slide(image) }
    /// Print a label ahead of time, for a tape that gets drawn in one go.
    static func prepare(_ image: UIImage, fill: Double?) async { _ = await PrintShop.labels.render(image, fill: fill) }
    nonisolated static let usualFill = 0.24
}

private final class PrintKey: NSObject, Sendable {
    private let image: UIImage
    private let fill: Double?

    init(_ image: UIImage, fill: Double?) {
        self.image = image
        self.fill = fill
    }

    override var hash: Int { ObjectIdentifier(image).hashValue ^ (fill?.hashValue ?? 1) }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? PrintKey else { return false }
        return other.image === image && other.fill == fill
    }
}

/// Serial, bounded background work. Scrolling past a card cancels its job before the next scan.
private actor PrintShop {
    static let labels = PrintShop(jacket: false)
    static let jackets = PrintShop(jacket: true)
    private let jacket: Bool
    private var last: (image: UIImage, artwork: CGImage, fit: CoverFit)?
    nonisolated(unsafe) private let images: NSCache<PrintKey, UIImage> = {
        let cache = NSCache<PrintKey, UIImage>()
        // Each entry also keeps its cover, so this is about two screens of cases.
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    init(jacket: Bool) { self.jacket = jacket }

    nonisolated func cached(_ image: UIImage, fill: Double?) -> UIImage? {
        images.object(forKey: PrintKey(image, fill: fill))
    }

    func slide(_ image: UIImage) -> Double? { study(image)?.fit.slide }

    private func study(_ image: UIImage) -> (artwork: CGImage, fit: CoverFit)? {
        if let last, last.image === image { return (last.artwork, last.fit) }
        guard let source = image.cgImage else { return nil }
        // Older RSS art occasionally arrives as a rectangle. Use the same centered square in
        // the analysis and the print so the lettering stays in proportion.
        let side = min(source.width, source.height)
        let square = CGRect(x: (source.width - side) / 2, y: (source.height - side) / 2, width: side, height: side)
        let artwork = source.width == source.height ? source : (source.cropping(to: square) ?? source)
        let fit = CoverFit.scan(artwork)
        guard !Task.isCancelled else { return nil }
        last = (image, artwork, fit)
        return (artwork, fit)
    }

    func render(_ image: UIImage, fill: Double?) -> UIImage? {
        if let hit = cached(image, fill: fill) { return hit }
        guard !Task.isCancelled, let source = image.cgImage, let (artwork, fit) = study(image) else { return nil }
        var slide = fit.slide
        if let fill { slide = fill < 0 ? nil : min(1, fill) }
        let original = UIImage(cgImage: artwork)
        guard !Task.isCancelled else { return nil }
        let size = jacket ? CGSize(width: 574, height: 320) : CGSize(width: 736, height: 364)
        let format = UIGraphicsImageRendererFormat()
        format.scale = jacket ? 0.75 : 2
        format.opaque = true
        let output = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(fit.paper.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            if jacket {
                fit.jacket(original)
            } else {
                context.translateBy(x: -32, y: -29)
                fit.label(original, in: context, fill: slide)
            }
        }
        let cost = source.bytesPerRow * source.height + Int(size.width * size.height * format.scale * format.scale * 4)
        images.setObject(output, forKey: PrintKey(image, fill: fill), cost: cost)
        return output
    }
}

extension CoverFit {
    fileprivate var paper: UIColor {
        UIColor(red: CGFloat(base.x) / 255, green: CGFloat(base.y) / 255, blue: CGFloat(base.z) / 255, alpha: 1)
    }

    fileprivate func jacket(_ image: UIImage) {
        guard let title, second == nil, title.height < 0.64 else {
            image.draw(in: CGRect(x: 0, y: -127, width: 574, height: 574), blendMode: .normal, alpha: 0.33)
            image.draw(in: CGRect(x: 127, y: 0, width: 320, height: 320))
            return
        }
        let side: CGFloat = title.minX < 0.02 || title.maxX > 0.98 ? 546 : 574
        let fraction = 320 / side
        let anchor: CGFloat = title.height > 0.3 ? 0.66 : (title.width > 0.85 && title.height < 0.14 ? 0.38 : 0.49)
        let lower = max(0, title.maxY - fraction * 0.923)
        let upper = min(1 - fraction, title.minY - 0.04)
        let top = min(1 - fraction, max(lower, min(upper, title.midY - anchor * fraction)))
        image.draw(in: CGRect(x: (574 - side) / 2, y: -top * side, width: side, height: side))
    }

    /// Coordinates are in the 800 × 505 shell. The title must clear the reel opening at y = 166.
    /// The far end stays under the masking tape, so lettering also stops short of it.
    fileprivate func label(_ image: UIImage, in context: CGContext, fill: Double?) {
        let strip: CGFloat = 68
        func place(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, clip: CGRect? = nil) {
            context.saveGState()
            if let clip { context.clip(to: clip) }
            image.draw(in: CGRect(x: x, y: y, width: side, height: side))
            context.restoreGState()
        }
        if let fill {
            place(32, 29 - 372 * CGFloat(fill), 736)
            return
        }
        let light = base.x * 27 + base.y * 64 + base.z * 9 > 16200
        context.setFillColor(UIColor(white: light ? 0.17 : 0.96, alpha: 0.34).cgColor)
        func rules(_ start: CGFloat) {
            for k in 0..<3 { context.fill(CGRect(x: start, y: 68 + CGFloat(k) * 31, width: 721 - start, height: 1.8)) }
        }
        guard let title else {
            place(47, 39, 149)
            rules(224)
            return
        }
        if let second {
            let side = min(317 / max(title.width, second.width), 97 / max(title.height, second.height))
            for (line, x) in [(title, CGFloat(221)), (second, CGFloat(579))] {
                place(
                    x - side * line.midX, 100 - side * line.midY, side,
                    clip: CGRect(x: x - 179, y: 29, width: 358, height: 139))
            }
        } else if title.height < 0.107 && title.minY > 0.84 && title.width < 0.8 {
            let side = min(644, 449 / (title.width + 0.18), 82 / title.height)
            place(39, 9, 204, clip: CGRect(x: 32, y: 29, width: 212, height: 164))
            place(
                498 - side * 0.5, 102 - side * title.midY, side,
                clip: CGRect(
                    x: 249, y: 102 - (title.height / 2 + 0.014) * side, width: 501,
                    height: side * (title.height + 0.052)))
        } else if title.maxY < 0.355 && (title.midX < 0.31 || title.midX > 0.69) {
            let left = title.midX < 0.5
            let span = min(0.6, max(0.31, (left ? 1 - title.maxX : title.minX) - 0.032))
            let side = 372 / span
            if smoothGradient, let source = image.cgImage,
                let band = source.cropping(
                    to: CGRect(
                        x: CGFloat(source.width) * (left ? 0.947 : 0.027), y: 0,
                        width: CGFloat(source.width) * 0.025, height: CGFloat(source.height)))
            {
                // Carry the full gradient across the label instead of cutting it off at the seam.
                UIImage(cgImage: band).draw(in: CGRect(x: 32, y: 29, width: 736, height: 364))
            } else {
                place(
                    left ? 768 - side : 32, 29, side,
                    clip: CGRect(x: left ? 396 : 32, y: 29, width: 372, height: 364))
            }
            place(left ? 32 : 404, 29, 364)
        } else if let side = enlarged {
            let x = 43 - side * min(title.minX * 0.6, max(0, title.minX - 0.04))
            place(x, 98 - side * title.midY, side)
            if x + side < 586 { rules(x + side + 14) }
        } else if title.height > 0.316 || title.width < 0.29 {
            let side = min(264, 104 / title.height, 133 / max(0.13, title.maxY - 0.16))
            place(43, max(29 - side * 0.16, min(105 - title.midY * side, 41, 164 - side * title.maxY)), side)
            rules(64 + side)
        } else {
            let side = min(736, (683 - strip) / title.width, 110 / title.height)
            var x = side > 712 ? 400 - side / 2 : max(32, min(400 - title.midX * side, 768 - side))
            x -= max(0, x + side * title.maxX - (758 - strip))
            let y = 100 - title.midY * side
            if title.minY > 0.68 {
                // Wrap the middle of a bottom-titled cover back under the tape window.
                let seam = min(174, (113 + side * title.height / 2).rounded())
                place(
                    x, seam - side * title.minY * 0.28, side,
                    clip: CGRect(x: 32, y: seam, width: 736, height: 393 - seam))
                place(x, y, side, clip: CGRect(x: 32, y: 29, width: 736, height: seam - 29))
            } else {
                place(x, y, side)
            }
            for (left, right) in [(CGFloat(32), x), (x + side, CGFloat(768))] where right - left > 48 {
                let start = (left + right) / 2 - 9
                for k in 0..<4 { context.fill(CGRect(x: start + CGFloat(k) * 6, y: 49, width: 2.6, height: 233)) }
            }
        }
    }
}

/// Infer a title band from rows of similarly sized, similarly colored shapes. This runs locally on a
/// tiny raster, never uses a show-specific crop and keeps the full square when the evidence is weak.
private struct CoverFit {
    private static let side = 160
    private static let count = side * side
    private struct Ink {
        var x = 0, y = 0, z = 0
        func distance(_ other: Ink) -> Int {
            let r = x - other.x
            let g = y - other.y
            let b = z - other.z
            return r * r + g * g + b * b
        }
    }
    private struct Bin {
        var amount = 0, edge = 0
        var total = Ink()
        var color: Ink { Ink(x: total.x / amount, y: total.y / amount, z: total.z / amount) }
    }
    private struct Row {
        let box: CGRect
        let ink: Ink
        let score: CGFloat

        func adjacent(_ other: Row) -> Bool {
            let b = other.box
            return min(box.width, b.width) > 0.44 * max(box.width, b.width)
                && min(box.height, b.height) > 0.57 * max(box.height, b.height)
                && abs(box.minX - b.minX) < min(box.width, b.width) * 0.5
                && max(box.minY - b.maxY, b.minY - box.maxY) < max(box.height, b.height) * 0.82
                && ink.distance(other.ink) < 65 * 65
        }
    }
    private struct Shape {
        let box: CGRect
        let density: CGFloat
    }

    private var base = Ink(x: 240, y: 227, z: 199)
    private var title: CGRect?
    /// The title’s lines, from the top down.
    private var lines: [CGRect] = []
    private var second: CGRect?
    private var smoothGradient = false
    /// How much of the edge is one flat color.
    private var flat: CGFloat = 1

    /// The name sits in a corner at the top and leaves one side clear.
    private func cornered(_ title: CGRect) -> Bool {
        title.maxY < 0.355 && (title.midX < 0.31 || title.midX > 0.69)
    }

    /// A detailed picture has no plain paper to shrink into. Let it cover the whole label.
    private var busy: Bool {
        guard !smoothGradient else { return false }
        guard let title else { return flat < 0.6 }
        guard flat < 0.4 else { return false }
        if title.height > 0.316 || title.width < 0.29 { return true }
        return second == nil && !cornered(title) && min(736, 683 / title.width, 110 / title.height) < 640
    }

    /// Two or more lines of large lettering.
    private var stacked: Bool {
        guard let title, second == nil else { return false }
        return title.height > 0.316 && !cornered(title)
    }

    /// On plain paper a stacked name can be as large as the space above the reels. Nil when that is too small to read.
    fileprivate var enlarged: CGFloat? {
        guard stacked, flat >= 0.95, let title else { return nil }
        let side = min(736, 640 / title.width, 130 / title.height)
        return side >= 330 ? side : nil
    }

    /// How far down a cover slides when it fills the label. Pictures do, and so do names in lettering
    /// so large that it would only fit above the reels at the size of a stamp.
    fileprivate var slide: Double? {
        // Nothing this tall is a line of words. It’s a face, or a row of houses.
        if busy { return Self.slide(showing: lines.filter { $0.height <= 0.24 }) }
        return stacked && enlarged == nil ? Self.slide(showing: lines) : nil
    }

    /// Slide the cover until its words miss the reels. The first line counts for most.
    private static func slide(showing lines: [CGRect]) -> Double {
        let label = CGRect(x: 32, y: 29, width: 660, height: 364)  // Up to the masking tape.
        let reels = CGRect(x: 150, y: 166, width: 500, height: 163)
        func area(_ box: CGRect) -> Double { box.isNull ? 0 : Double(box.width * box.height) }
        func score(_ slide: Double) -> Double {
            var total = -0.004 * abs(slide - CassettePrint.usualFill)
            for (n, line) in lines.enumerated() {
                let box = CGRect(
                    x: 32 + 736 * line.minX, y: 29 - 372 * slide + 736 * line.minY,
                    width: 736 * line.width, height: 736 * line.height)
                let seen = box.intersection(label)
                let share = seen.isNull ? 0 : (area(seen) - area(seen.intersection(reels))) / max(1, area(box))
                total += area(line) * pow(share, 3) * (n == 0 ? 1.7 : 1)
            }
            return total
        }
        return stride(from: 0.0, through: 1, by: 0.025).max { score($0) < score($1) } ?? CassettePrint.usualFill
    }

    static func scan(_ image: CGImage) -> Self {
        let size = min(800, max(side, image.width))
        guard
            let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: 4 * size, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data
        else { return Self() }
        let frame = CGRect(x: 0, y: 0, width: size, height: size)
        context.setFillColor(red: 0.94, green: 0.89, blue: 0.78, alpha: 1)
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(image, in: frame)
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var bins = [Bin](repeating: Bin(), count: 512)
        var pixels = [Ink]()
        pixels.reserveCapacity(count)
        withExtendedLifetime(context) {
            for i in 0..<count {
                let x = i % side
                let y = i / side
                let columns = x * size / side..<(x + 1) * size / side
                let rows = y * size / side..<(y + 1) * size / side
                let area = rows.count * columns.count
                var r = area / 2
                var g = area / 2
                var b = area / 2
                for row in rows {
                    for column in columns {
                        let p = 4 * (row * size + column)
                        r += Int(bytes[p])
                        g += Int(bytes[p + 1])
                        b += Int(bytes[p + 2])
                    }
                }
                r /= area
                g /= area
                b /= area
                let index = (r >> 5) * 64 + (g >> 5) * 8 + (b >> 5)
                bins[index].amount += 1
                bins[index].total.x += r
                bins[index].total.y += g
                bins[index].total.z += b
                if x < 10 || x >= side - 10 || y < 8 || y >= side - 8 {
                    bins[index].edge += 1
                }
                pixels.append(Ink(x: r, y: g, z: b))
            }
        }
        // Background colors near the perimeter make the best paper when the crop needs a margin.
        let paper = bins.max { $0.edge * 5 + $0.amount < $1.edge * 5 + $1.amount }!.color
        var palette = [Ink(x: 248, y: 248, z: 247), Ink(x: 12, y: 12, z: 15)]
        for bin in bins.filter({ $0.amount > 70 }).sorted(by: { $0.amount > $1.amount }).prefix(13) {
            if palette.allSatisfy({ $0.distance(bin.color) > 54 * 54 }) { palette.append(bin.color) }
        }

        var rows = [Row]()
        var queue = [Int](repeating: 0, count: count)
        for ink in palette {
            if Task.isCancelled { return Self(base: paper) }
            let shapes = components(pixels, ink: ink, queue: &queue)
            guard shapes.count >= 3, shapes.count <= 170 else { continue }
            let contrast = min(1, sqrt(CGFloat(ink.distance(paper))) / 125)
            for i in shapes.indices {
                if let row = line(shapes[i...], ink: ink, contrast: contrast), row.score >= 90 { rows.append(row) }
            }
        }
        var fit = select(rows, paper: paper)
        var edge = 0
        var plain = 0
        for i in 0..<count {
            let x = i % side
            let y = i / side
            guard x < 10 || x >= side - 10 || y < 8 || y >= side - 8 else { continue }
            edge += 1
            if pixels[i].distance(paper) < 53 * 53 { plain += 1 }
        }
        fit.flat = CGFloat(plain) / CGFloat(max(1, edge))
        if let title = fit.title, title.maxY < 0.355, title.midX < 0.31 || title.midX > 0.69 {
            // A corner masthead leaves one side clear. Distinguish a smooth vertical wash from texture.
            let edge = title.midX < 0.5 ? side - 7 : 6
            let inner = title.midX < 0.5 ? side - 44 : 43
            let uniform = (0..<side).filter { y in
                pixels[y * side + edge].distance(pixels[y * side + inner]) < 32 * 32
            }.count
            fit.smoothGradient = uniform > side * 3 / 5 && pixels[edge].distance(pixels[count - side + edge]) > 52 * 52
        }
        return fit
    }

    private static func components(_ pixels: [Ink], ink: Ink, queue: inout [Int]) -> [Shape] {
        var mask = pixels.map { $0.distance(ink) < 53 * 53 }
        var shapes = [Shape]()
        for i in mask.indices where mask[i] {
            var left = side
            var right = 0
            var top = side
            var bottom = 0
            var head = 0
            var tail = 1
            queue[0] = i
            mask[i] = false
            func add(_ index: Int) {
                if mask[index] {
                    mask[index] = false
                    queue[tail] = index
                    tail += 1
                }
            }
            while head < tail {
                let p = queue[head]
                let x = p % side
                let y = p / side
                head += 1
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                if x > 0 { add(p - 1) }
                if x < side - 1 { add(p + 1) }
                if y > 0 { add(p - side) }
                if y < side - 1 { add(p + side) }
            }
            let w = right - left + 1
            let h = bottom - top + 1
            guard h >= 4, h <= 78, w <= 157, tail >= 7, w + h <= 210 else { continue }
            let ratio = CGFloat(w) / CGFloat(h)
            let density = CGFloat(tail) / CGFloat(w * h)
            guard ratio >= 0.064, ratio <= 12, density >= 0.115 else { continue }
            if ratio > 0.45 && density > 0.945 && h > 7 { continue }
            shapes.append(Shape(box: CGRect(x: left, y: top, width: w, height: h), density: density))
        }
        return shapes.sorted { $0.box.minX < $1.box.minX }
    }

    private static func line(_ shapes: ArraySlice<Shape>, ink: Ink, contrast: CGFloat) -> Row? {
        let first = shapes[shapes.startIndex].box
        var box = first
        var members = [Shape]()
        for shape in shapes {
            let next = shape.box
            let height = max(first.height, next.height)
            guard next.height > first.height * 0.52, next.height <= first.height * 1.78,
                abs(next.maxY - first.maxY) <= height * 0.32 || abs(next.minY - first.minY) <= height * 0.28,
                abs(next.midY - first.midY) <= height * 0.38
            else { continue }
            if next.minX - box.maxX > height * 1.36 { break }
            if !members.isEmpty && next.minX < box.maxX - min(first.width, next.width) * 0.45 { continue }
            members.append(shape)
            box = box.union(next)
        }
        guard members.count >= 3, box.width >= 13, box.height >= 5, box.height <= 63,
            box.width / box.height >= 1.09
        else { return nil }
        let strokes = members.reduce(CGFloat(0)) { $0 + max(1, $1.box.width / $1.box.height * 1.25) }
        var quality = min(1, strokes / 5)
        if members.count == 3 { quality *= 0.84 }
        if members.contains(where: { $0.box.width > 4 * $0.box.height }) { quality *= 0.29 }
        if members.contains(where: { $0.box.height > 42 }) { quality *= 0.52 }
        if members.allSatisfy({ $0.density > 0.84 }) { quality *= 0.3 }
        if members.contains(where: { $0.box.width > 6.5 * $0.box.height && $0.density < 0.23 }) { quality *= 0.2 }
        return Row(box: box, ink: ink, score: box.width * box.height * quality * (0.09 + contrast * 0.91))
    }

    private static func select(_ rows: [Row], paper: Ink) -> Self {
        var lines = [Row]()
        for row in rows.sorted(by: { $0.score > $1.score }) {
            if lines.contains(where: {
                let overlap = $0.box.intersection(row.box)
                return overlap.width > min($0.box.width, row.box.width) * 0.45
                    && overlap.height > min($0.box.height, row.box.height) * 0.4
            }) {
                continue
            }
            lines.append(row)
            if lines.count == 10 { break }
        }
        func rank(_ line: Row) -> CGFloat {
            lines.reduce(line.score) { $0 + ($1.box != line.box && line.adjacent($1) ? $1.score * 0.75 : 0) }
        }
        let ordered = lines.sorted { rank($0) > rank($1) }
        guard let primary = ordered.first, rank(primary) >= 310 else { return Self(base: paper) }
        let height = primary.box.height
        var group = primary.box
        func belongs(_ line: Row) -> Bool {
            let next = line.box
            guard next.height / height >= 0.52, next.height / height <= 1.82, line.score >= primary.score * 0.076,
                max(next.minY - group.maxY, group.minY - next.maxY) <= max(next.height, height) * 0.83,
                max(next.minX - group.maxX, group.minX - next.maxX) <= height * 0.7,
                group.union(next).height < 106
            else { return false }
            let aligned = min(abs(next.minX - group.minX), abs(next.maxX - group.maxX)) < 10
            return line.ink.distance(primary.ink) <= 60 * 60 || (aligned && abs(next.height - height) <= 3)
        }
        // The last line of a name only touches the rest once the line between them is in.
        var others = Array(ordered.dropFirst())
        while true {
            let count = others.count
            others.removeAll { line in
                guard belongs(line) else { return false }
                group = group.union(line.box)
                return true
            }
            if others.count == count { break }
        }
        guard group.height < 106, group.width >= 27 else { return Self(base: paper) }
        let scale: CGFloat = 1 / CGFloat(side)
        let normalize = CGAffineTransform(scaleX: scale, y: scale)
        var result = Self(base: paper, title: group.applying(normalize))
        result.lines = lines.map(\.box)
            .filter {
                let inside = $0.intersection(group)
                return !inside.isNull && inside.width * inside.height > 0.6 * $0.width * $0.height
            }
            .sorted { $0.minY < $1.minY }.map { $0.applying(normalize) }
        if group.width > 96, group.minY < 51.2 {
            let other = ordered.first {
                $0.box.minY > 89.6 && $0.box.width > group.width * 0.78
                    && $0.box.height > group.height * 0.69 && $0.box.height < group.height * 1.42
                    && $0.ink.distance(primary.ink) < 65 * 65
            }
            result.second = other?.box.applying(normalize)
        }
        return result
    }
}

/// A single transparent lid shared by every thumbnail. Only the paper under it changes from row to row.
struct CassetteJacket: View {
    let image: UIImage?
    let show: Podcast
    let width: CGFloat

    var body: some View {
        ZStack {
            Color(white: 0.08)
            ZStack {
                show.tile
                if let image {
                    CassettePrint(image: image, jacket: true)
                } else {
                    Text(show.shortName)
                        .font(.system(size: width * 0.27, weight: .heavy))
                        .foregroundStyle(show.monogram)
                }
            }
            .frame(width: width * 574 / 600, height: width * 320 / 600)
            .overlay { TapeWear(show).jacket }
            .clipped()
            .offset(y: -width * 18 / 600)
            Image(uiImage: Self.lid).resizable()
        }
        .frame(width: width, height: width * 384 / 600)
        .clipShape(RoundedRectangle(cornerRadius: width * 0.024))
    }

    static let lid: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 384), format: format).image { renderer in
            let context = renderer.cgContext
            func shading(_ area: CGRect, _ stops: [(CGFloat, CGFloat, CGFloat)], horizontal: Bool = false) {
                let colors = stops.map { UIColor(white: $0.1, alpha: $0.2).cgColor }
                guard
                    let gradient = CGGradient(
                        colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                        locations: stops.map { $0.0 })
                else { return }
                context.saveGState()
                context.clip(to: area)
                let end = horizontal ? CGPoint(x: area.maxX, y: area.minY) : CGPoint(x: area.minX, y: area.maxY)
                context.drawLinearGradient(gradient, start: area.origin, end: end, options: [])
                context.restoreGState()
            }
            let glass = CGRect(x: 13, y: 14, width: 574, height: 320)
            // Reflections on the paper and internal shadows of the lip.
            shading(glass, [(0, 0, 0.55), (0.03, 0, 0.1), (0.07, 0, 0), (0.94, 0, 0), (1, 0, 0.52)], horizontal: true)
            shading(glass, [(0, 0, 0.59), (0.09, 0, 0), (0.91, 0, 0), (1, 0, 0.53)])
            context.saveGState()
            context.clip(to: glass)
            context.rotate(by: 0.55)
            shading(
                CGRect(x: 0, y: -400, width: 700, height: 810),
                [
                    (0, 1, 0.02), (0.14, 1, 0.05), (0.144, 1, 0.25), (0.37, 1, 0.08), (0.38, 1, 0),
                    (0.42, 1, 0), (0.425, 1, 0.12), (0.45, 1, 0.015), (1, 1, 0.12),
                ], horizontal: true)
            context.restoreGState()

            context.setStrokeColor(UIColor(white: 1, alpha: 0.60).cgColor)
            context.stroke(glass, width: 3)
            context.stroke(CGRect(x: 6, y: 6, width: 588, height: 371), width: 3)
            shading(CGRect(x: 7, y: 6, width: 586, height: 11), [(0, 0.85, 1), (0.28, 1, 1), (1, 0.06, 0.65)])
            context.setFillColor(UIColor(white: 0.1, alpha: 0.7).cgColor)
            context.addPath(
                UIBezierPath(
                    roundedRect: CGRect(x: 249, y: 8, width: 102, height: 20),
                    byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: 18, height: 18)
                ).cgPath)
            context.setLineWidth(2)
            context.drawPath(using: .fillStroke)

            // Dark grooved hinge, polished end caps and the two pivot pins.
            shading(
                CGRect(x: 7, y: 326, width: 586, height: 51),
                [(0, 0.08, 1), (0.09, 0.65, 1), (0.15, 0.21, 1), (0.86, 0.04, 1), (1, 0.31, 1)])
            context.setFillColor(UIColor(white: 0.84, alpha: 0.20).cgColor)
            for y in stride(from: 338, through: 362, by: 6) {
                context.fill(CGRect(x: 76, y: CGFloat(y), width: 448, height: 1.8))
            }
            context.setFillColor(UIColor(white: 0.10, alpha: 1).cgColor)
            for _ in 0..<2 {
                shading(
                    CGRect(x: 6, y: 11, width: 12, height: 320),
                    [(0, 1, 0.9), (0.35, 0.36, 0.9), (0.7, 1, 0.55), (1, 0.05, 0.65)], horizontal: true)
                shading(
                    CGRect(x: 10, y: 328, width: 55, height: 45),
                    [(0, 0.32, 1), (0.45, 0.09, 1), (1, 0.38, 1)])
                context.setLineWidth(5)
                context.addEllipse(in: CGRect(x: 23, y: 338, width: 24, height: 24))
                context.drawPath(using: .fillStroke)
                context.translateBy(x: 600, y: 0)
                context.scaleBy(x: -1, y: 1)
            }
        }
    }()
}
