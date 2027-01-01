import CryptoKit
import ImageIO
import SwiftUI

enum Motion {
    static let open = Animation.smooth(duration: 0.22)
    static let change = Animation.easeOut(duration: 0.2)
    static let release = Animation.spring(duration: 0.3, bounce: 0.1)
    static let travel = Animation.smooth(duration: 0.375)
}

extension Color {
    static let paper = Color(hex: "#FBF7F2")
    static let cream = Color(hex: "#FFE8BC")
    static let backgroundInk = Color(hex: "#1E1923")
    static let shell = Color(hex: "#302A35")
    static let surface = Color(hex: "#29232F")
    static let quieter = Color(hex: "#C3BACA")
    static let separator = Color.white.opacity(0.12)
    static let buttonFill = Color.white.opacity(0.115)
    static let keyInk = Color(hex: "#2D2132")
    static let insert = Color(hex: "#FFF3DA")
    static let tapeYellow = Color(hex: "#FFBE34")
    static let neutralCover = Color(hex: CoverColor.neutral)
    /// The icon’s stripes, always in this order from top to bottom.
    static let tape = [tapeYellow, Color(hex: "#FF7642"), Color(hex: "#EF4559"), Color(hex: "#A32A60")]

    init(hex: String) {
        let code = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xCB946F
        self.init(
            red: Double((code >> 16) & 255) / 255, green: Double((code >> 8) & 255) / 255,
            blue: Double(code & 255) / 255)
    }

    var channels: (r: CGFloat, g: CGFloat, b: CGFloat) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue)
    }

    var brightness: Double {
        let c = channels
        return c.r * 0.28 + c.g * 0.6 + c.b * 0.12
    }

    func blended(with color: Color, amount: Double) -> Color {
        let a = channels
        let b = color.channels
        return Color(
            red: a.r + (b.r - a.r) * amount, green: a.g + (b.g - a.g) * amount, blue: a.b + (b.b - a.b) * amount)
    }
}

extension Podcast {
    var stripe: Color { Color(hex: color) }
    var tile: Color { Color(hex: background) }
    /// The show’s color in lists. The cover wins. Pocket Casts fills in the same red for every
    /// show it has no color for, so that one says nothing about the show.
    var tint: Color {
        let base: Color
        if !coverColor.isEmpty {
            base = Color(hex: coverColor)
        } else {
            base = color.uppercased() == "#F44336" ? tile : stripe
        }
        let c = base.channels
        if max(c.r, c.g, c.b) - min(c.r, c.g, c.b) < 0.09 { return .neutralCover }
        let value = base.brightness
        return value < 0.34 ? base.blended(with: .paper, amount: (0.42 - value) * 1.1) : base
    }
    var capsule: Color { tint }
    var monogram: Color {
        if abs(tile.brightness - stripe.brightness) > 0.42 { return stripe }
        return tile.brightness > 0.56 ? .keyInk : .paper
    }

    var wash: Color {
        let base = stripe.brightness < 0.19 ? tile : stripe
        let hue = base.channels
        if max(hue.r, hue.g, hue.b) - min(hue.r, hue.g, hue.b) < 0.12 || base.brightness < 0.13 {
            return Color(hex: "#83474E")
        }
        return base.blended(with: Color(hex: "#512E41"), amount: base.brightness > 0.63 ? 0.63 : 0.40)
    }

    func lettering(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: deep ? .serif : .default, weight: weight)
    }
}

/// The most vivid color that covers a fair share of a picture.
enum CoverColor {
    static let neutral = "#B9BDC9"

    static func vivid(_ image: CGImage) -> String {
        let side = 40
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = data.withUnsafeMutableBytes { raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return neutral }
        struct Bin {
            var red = 0.0
            var green = 0.0
            var blue = 0.0
            var weight = 0.0
            var count = 0
        }
        var bins = [Bin](repeating: Bin(), count: 18)
        for start in stride(from: 0, to: data.count, by: 4) {
            let red = Double(data[start]) / 255
            let green = Double(data[start + 1]) / 255
            let blue = Double(data[start + 2]) / 255
            let high = max(red, green, blue)
            let range = high - min(red, green, blue)
            guard high > 0.25, range / high > 0.35 else { continue }
            var hue: Double
            if high == red {
                hue = (green - blue) / range
            } else if high == green {
                hue = (blue - red) / range + 2
            } else {
                hue = (red - green) / range + 4
            }
            if hue < 0 { hue += 6 }
            let index = min(17, Int(hue * 3))
            let weight = range
            bins[index].red += red * weight
            bins[index].green += green * weight
            bins[index].blue += blue * weight
            bins[index].weight += weight
            bins[index].count += 1
        }
        // At least 3% of the picture, so a small logo doesn’t decide.
        let fair = bins.filter { $0.count >= side * side * 3 / 100 }
        guard let best = fair.max(by: { $0.weight < $1.weight }), best.weight > 0 else { return neutral }
        let parts = [best.red, best.green, best.blue].map { Int((255 * $0 / best.weight).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

struct Cover: View {
    @Environment(Session.self) private var model: Session?
    var show: Podcast
    var size: CGFloat
    var art = false
    var onImage: ((UIImage) -> Void)?
    @State private var bitmap: UIImage?

    /// Rows are small. The lock screen needs the large one.
    private var pixels: Int { size > 50 || onImage != nil ? 512 : 160 }
    private var ready: UIImage? {
        if let bitmap { return bitmap }
        guard art, let url = URL.podcast(show.artwork) else { return nil }
        return Artwork.cached(url, pixels: pixels)
    }

    var body: some View {
        ZStack {
            show.tile
            Text(show.shortName)
                .font(.system(size: size * 0.36, weight: .heavy))
                .foregroundStyle(show.monogram)
            if let ready { Image(uiImage: ready).resizable().scaledToFill() }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                .strokeBorder(Color.white.opacity(art ? 0.15 : 0.035), lineWidth: 0.8)
        }
        .accessibilityHidden(true)
        .task(id: show.artwork) {
            bitmap = nil
            guard art, let url = URL.podcast(show.artwork),
                let image = await Artwork.shared.thumbnail(url, pixels: pixels), !Task.isCancelled
            else { return }
            bitmap = image
            onImage?(image)
            if show.coverColor.isEmpty { model?.learnColor(show.id, from: image) }
        }
    }
}

/// Covers are kept small in memory and on disk, so lists scroll smoothly and work offline.
actor Artwork {
    static let shared = Artwork()
    nonisolated(unsafe) private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    private var loading: [String: Task<UIImage?, Never>] = [:]
    private let folder = URL.cachesDirectory.appendingPathComponent("Covers", isDirectory: true)

    private static func key(_ url: URL, _ pixels: Int) -> String { "\(pixels) \(url.absoluteString)" }

    static func cached(_ url: URL, pixels: Int) -> UIImage? {
        memory.object(forKey: key(url, pixels) as NSString)
    }

    func thumbnail(_ url: URL, pixels: Int) async -> UIImage? {
        if let image = Self.cached(url, pixels: pixels) { return image }
        let key = Self.key(url, pixels)
        if let task = loading[key] { return await task.value }
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appendingPathComponent(name).appendingPathExtension("jpg")
        let folder = folder
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                return image.preparingForDisplay() ?? image
            }
            guard let (data, _) = try? await PodcastNetwork.session.data(from: url), data.count < 16_777_216,
                let source = CGImageSourceCreateWithData(data as CFData, nil)
            else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = UIImage(cgImage: cg)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? image.jpegData(compressionQuality: 0.86)?.write(to: file, options: .atomic)
            return image
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image { Self.memory.setObject(image, forKey: key as NSString, cost: pixels * pixels * 4) }
        return image
    }
}

struct TapeStripes: View {
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Color.tape.indices, id: \.self) { Color.tape[$0] }
        }
        .accessibilityHidden(true)
    }
}

/// The stripes across the top of each tab, with the icon’s two slanted cuts.
struct TapeRibbon: View {
    private struct Cuts: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let w = rect.width
            let slant = rect.height * 0.6
            for (from, to) in [(-0.1, 0.58), (0.60, 0.63), (0.65, 1.1)] {
                path.move(to: CGPoint(x: w * from, y: 0))
                path.addLine(to: CGPoint(x: w * to, y: 0))
                path.addLine(to: CGPoint(x: w * to - slant, y: rect.height))
                path.addLine(to: CGPoint(x: w * from - slant, y: rect.height))
                path.closeSubpath()
            }
            return path
        }
    }

    var body: some View {
        TapeStripes().frame(height: 12).clipShape(Cuts()).clipped()
    }
}

/// One reel. `fill` is how much tape it holds, from empty to full.
struct TapeReel: View {
    var fill: Double
    var playing: Bool
    var size: CGFloat = 36
    @Environment(\.accessibilityReduceMotion) private var reduced

    nonisolated static func radius(fill: Double, hub: Double, full: Double) -> Double {
        let amount = min(1, max(0, fill))
        return (hub * hub + (full * full - hub * hub) * amount).squareRoot()
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !playing || reduced)) { time in
            let turn = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) * -90
            Canvas { context, area in
                let center = CGPoint(x: area.width / 2, y: area.height / 2)
                let full = Double(area.width) / 2
                let hub = full * 0.46
                func disc(_ radius: Double) -> Path {
                    Path(
                        ellipseIn: CGRect(
                            x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                }
                let tape = Self.radius(fill: fill, hub: hub, full: full)
                context.fill(disc(tape), with: .color(Color(hex: "#8A5A3E")))
                context.stroke(disc(max(hub, tape - 1)), with: .color(.white.opacity(0.14)), lineWidth: 1)
                context.fill(disc(hub), with: .color(.cream))
                context.fill(disc(hub * 0.68), with: .color(.backgroundInk))
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: .degrees(reduced ? 0 : turn))
                for _ in 0..<6 {
                    context.fill(
                        Path(CGRect(x: -hub * 0.1, y: -hub * 0.74, width: hub * 0.2, height: hub * 0.3)),
                        with: .color(.cream))
                    context.rotate(by: .degrees(60))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Capsules: View {
    var seconds: Double
    var tint: Color
    var compact = false
    var body: some View {
        let fractions = Episode.pills(for: seconds)
        HStack(spacing: compact ? 2 : 3) {
            ForEach(Array(fractions.prefix(compact ? 4 : 8).enumerated()), id: \.offset) { _, fraction in
                Capsule().fill(Color.white.opacity(0.2))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(tint).frame(width: (compact ? 14 : 17) * fraction)
                    }
                    .frame(width: compact ? 14 : 17, height: 7)
                    .clipShape(Capsule())
            }
            if fractions.count > (compact ? 4 : 8) { Image(systemName: "plus").font(.caption2.bold()) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(seconds > 0 ? "\(Int((seconds / 60).rounded(.up))) minutes long" : "Length unknown")
    }
}

struct CassetteGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            var path = Path(roundedRect: CGRect(x: 1, y: h * 0.13, width: w - 2, height: h * 0.74), cornerRadius: 3.6)
            for x in [0.31, 0.69] {
                path.addEllipse(in: CGRect(x: w * x - 2.15, y: h * 0.43 - 2.15, width: 4.3, height: 4.3))
            }
            path.move(to: CGPoint(x: w * 0.21, y: h * 0.84))
            path.addLine(to: CGPoint(x: w * 0.30, y: h * 0.66))
            path.addLine(to: CGPoint(x: w * 0.70, y: h * 0.66))
            path.addLine(to: CGPoint(x: w * 0.79, y: h * 0.84))
            ctx.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 22, height: 21)
    }
}

struct Reels: View {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !playing || reduced)) { time in
            let phase =
                playing && !reduced
                ? time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.6) * 100 : 0
            HStack(spacing: 3) {
                ForEach(0..<2) { n in
                    ZStack {
                        Circle().stroke(lineWidth: 1.5)
                        ForEach(0..<3) { index in
                            Capsule().frame(width: 1.7, height: 4.25)
                                .offset(y: -3.4)
                                .rotationEffect(.degrees(Double(index * 120)))
                        }
                        Circle().frame(width: 2, height: 2)
                    }
                    .rotationEffect(.degrees(phase + Double(n * 60)))
                }
            }
        }
        .frame(width: 27, height: 12)
        .accessibilityHidden(true)
    }
}

struct ListenRing: View {
    let listens: Int
    var body: some View {
        ZStack {
            ForEach(0..<3) { n in
                Circle().trim(from: 0.022, to: 0.312)
                    .stroke(Color.cream.opacity(listens > n ? 1 : 0.26), lineWidth: 3)
                    .rotationEffect(.degrees(Double(n * 120) - 90))
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel("\(min(3, listens)) of 3 listens")
    }
}

struct SetteButton: ButtonStyle {
    var primary = false
    var wide = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.bold())
            .foregroundStyle(primary ? Color.keyInk : .paper)
            .padding(.horizontal, 16)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
            .background(primary ? Color.cream : .buttonFill, in: RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 8) {
            TapeStripes().frame(width: 15, height: 12).clipShape(RoundedRectangle(cornerRadius: 2))
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.25, d: 1, tx: 1.5, ty: 0))
            Text(text).font(.subheadline.bold()).foregroundStyle(Color.cream)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4).padding(.top, 14).padding(.bottom, 5)
    }
}

struct Fold: View {
    var label: String
    var expanded: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(label).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.medium)).opacity(0.65)
            }
            .foregroundStyle(Color.quieter)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 44).background(Color.surface, in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }
}
