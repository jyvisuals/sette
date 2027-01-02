import SwiftUI

/// Every show keeps the same cassette and the same handwriting. Both come from its title,
/// so nothing has to be stored and a reinstall gives the same shelf of tapes.
/// (Not from its ID, which is made up when the show is added.)
enum TapeStyle {
    enum Shell: Equatable {
        case black
        case solid(Color)
        case clear(Color)
    }

    struct Hand: Equatable {
        let font: String
        let ink: Color
        /// The pen they take for dark card.
        let gel: Color
        /// Size in the 505 × 800 space of an upright tape.
        let size: CGFloat
        /// Line height, as a multiple of the size.
        let leading: CGFloat
    }

    static let hands = [
        Hand(
            font: "CaveatBrush-Regular", ink: Color(hex: "#132C5B"), gel: Color(hex: "#A8C3F4"), size: 40, leading: 1.02),
        Hand(
            font: "PermanentMarker-Regular", ink: Color(hex: "#1C191F"), gel: .cream, size: 32, leading: 1.12),
        Hand(
            font: "PatrickHand-Regular", ink: Color(hex: "#1E4034"), gel: Color(hex: "#A9DCC0"), size: 40, leading: 1.02),
        Hand(font: "Kalam-Bold", ink: Color(hex: "#1D3A86"), gel: .ballpoint, size: 32, leading: 1.16),
        Hand(
            font: "GochiHand-Regular", ink: Color(hex: "#8A1E2C"), gel: Color(hex: "#FFA99D"), size: 41, leading: 0.98),
    ]
    /// Mustard, brick, sand, rust and plum once they are matte.
    private static let box = ["#FFBE34", "#EF4559", "#F1E2C4", "#FF7642", "#A32A60"]

    /// Swift’s own hash changes at every launch. This one doesn’t.
    static func number(_ name: String) -> UInt32 {
        var value: UInt32 = 2_166_136_261
        for byte in name.utf8 { value = (value ^ UInt32(byte)) &* 16_777_619 }
        // Stir the bits, or similar names all land on the same tape.
        value = (value ^ (value >> 16)) &* 0x85EB_CA6B
        value = (value ^ (value >> 13)) &* 0xC2B2_AE35
        return value ^ (value >> 16)
    }

    static func shell(_ show: Podcast) -> Shell {
        let n = number(show.title)
        switch n % 4 {
        case 0: return .black
        case 1: return .solid(matte(show.tint))
        case 2: return .clear(matte(show.tint))
        default: return .solid(matte(Color(hex: box[Int((n >> 4) % 5)])))
        }
    }

    static func hand(_ show: Podcast) -> Hand { hands[Int((number(show.title) >> 9) % 5)] }

    /// Pull a color toward grey and keep it between neon and nearly black.
    static func matte(_ color: Color) -> Color {
        let c = color.channels
        func luma(_ v: [CGFloat]) -> CGFloat { v[0] * 0.3 + v[1] * 0.59 + v[2] * 0.11 }
        var parts = [c.r, c.g, c.b]
        let grey = luma(parts)
        parts = parts.map { grey + ($0 - grey) * 0.56 }
        let now = max(0.004, luma(parts))
        let level = min(0.675, max(0.376, now * 0.92))
        parts = parts.map { $0 * level / now }
        let spread = (parts.max() ?? 0) - (parts.min() ?? 0)
        let calm = min(1, 0.36 / max(0.004, spread))
        parts = parts.map { level + ($0 - level) * calm }
        let dust: [CGFloat] = [0.44, 0.41, 0.385]
        let out = zip(parts, dust).map { min(0.8, max(0, $0 * 0.94 + $1 * 0.06)) }
        return Color(red: out[0], green: out[1], blue: out[2])
    }
}

/// The black moulding carries all the relief. Color it by stretching its greys and multiplying.
struct TapeBody: View {
    let shell: TapeStyle.Shell

    var body: some View {
        switch shell {
        case .black:
            Moulding()
        case .solid(let color):
            ZStack {
                tinted(color)
                Grain()
                Screws()
            }
        case .clear(let color):
            ZStack {
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: proxy.size.width * 0.03)
                        .fill(color.blended(with: .white, amount: 0.26).opacity(0.6))
                        .padding(proxy.size.width * 0.004)
                }
                TapeInsides()
                tinted(color).opacity(0.58)
                Screws()
            }
        }
    }

    private func tinted(_ color: Color) -> some View {
        Moulding().grayscale(1).brightness(0.423).contrast(7).colorMultiply(color)
    }
}

/// The narrow top edge that shows while the door is open.
struct TapeEdge: View {
    let shell: TapeStyle.Shell
    /// The tab at the top is gone. That’s how people kept a recording.
    var snapped = false
    var body: some View {
        Group {
            switch shell {
            case .black: CassetteSpine()
            case .solid(let color), .clear(let color):
                CassetteSpine().grayscale(1).brightness(0.36).contrast(3.85).colorMultiply(color)
            }
        }
        .overlay {
            if snapped {
                Canvas { g, size in
                    g.scaleBy(x: size.width / 800, y: size.height / 82)
                    let tab = TapeHinge.recordTab
                    let hole = Path(roundedRect: tab, cornerRadius: 4)
                    g.fill(
                        hole,
                        with: .linearGradient(
                            Gradient(colors: [.black, Color(hex: "#17141A")]),
                            startPoint: CGPoint(x: 0, y: tab.minY), endPoint: CGPoint(x: 0, y: tab.maxY)))
                    g.stroke(hole, with: .color(.black), lineWidth: 2)
                }
            }
        }
    }
}

/// The tab on its own: a sliver of the shell with ridges for a fingernail.
struct SnappedTab: View {
    let shell: TapeStyle.Shell

    private var color: Color {
        switch shell {
        case .black: Color(hex: "#3B373D")
        case .solid(let color), .clear(let color): color
        }
    }

    var body: some View {
        let color = color
        Canvas { g, size in
            let body = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3)
            g.fill(
                body,
                with: .linearGradient(
                    Gradient(colors: [color.blended(with: .white, amount: 0.3), color, color.blended(with: .black, amount: 0.3)]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            for n in 0..<6 {
                let y = size.height * (0.2 + 0.12 * CGFloat(n))
                let ridge = CGRect(x: size.width * 0.2, y: y, width: size.width * 0.6, height: max(1, size.height * 0.045))
                g.fill(Path(roundedRect: ridge, cornerRadius: 1), with: .color(.black.opacity(0.5)))
            }
            g.stroke(body, with: .color(.black.opacity(0.55)), lineWidth: 1)
        }
    }
}

private struct Grain: View {
    private static let specks: (light: Path, dark: Path) = {
        var seed: UInt32 = 71
        func next() -> CGFloat {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return CGFloat(seed) / CGFloat(UInt32.max)
        }
        var light = Path()
        var dark = Path()
        for i in 0..<5200 {
            let speck = CGRect(x: 4 + 792 * next(), y: 4 + 497 * next(), width: 1.3, height: 1.3)
            if i.isMultiple(of: 2) { light.addRect(speck) } else { dark.addRect(speck) }
        }
        return (light, dark)
    }()

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 800, y: size.height / 505)
            g.fill(Self.specks.light, with: .color(.white.opacity(0.08)))
            g.fill(Self.specks.dark, with: .color(.black.opacity(0.11)))
        }
    }
}

/// Tape path, rollers and pressure pad, seen through a clear shell.
private struct TapeInsides: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 800, y: size.height / 505)
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ fill: String, _ edge: String) {
                let path = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                g.fill(path, with: .color(Color(hex: fill)))
                g.stroke(path, with: .color(Color(hex: edge)), lineWidth: 2.5)
            }
            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 120, y: 300))
            ribbon.addLine(to: CGPoint(x: 52, y: 446))
            ribbon.addQuadCurve(to: CGPoint(x: 90, y: 474), control: CGPoint(x: 56, y: 474))
            ribbon.addLine(to: CGPoint(x: 710, y: 474))
            ribbon.addQuadCurve(to: CGPoint(x: 748, y: 446), control: CGPoint(x: 744, y: 474))
            ribbon.addLine(to: CGPoint(x: 680, y: 300))
            g.stroke(ribbon, with: .color(Color(hex: "#42261E")), lineWidth: 5)
            for x: CGFloat in [62, 738] {
                circle(x, 452, 20, "#E9DFCB", "#8D8272")
                circle(x, 452, 7, "#3B3238", "#3B3238")
            }
            for x: CGFloat in [250, 550] { circle(x, 462, 9, "#CFC4B0", "#6F6558") }
            g.fill(
                Path(roundedRect: CGRect(x: 352, y: 478, width: 96, height: 7), cornerRadius: 3),
                with: .color(Color(hex: "#C98A3B")))
            g.fill(
                Path(roundedRect: CGRect(x: 388, y: 462, width: 24, height: 15), cornerRadius: 2),
                with: .color(Color(hex: "#D9CDB6")))
        }
    }
}

/// A torn strip of masking tape. Its text runs across an upright cassette.
struct MaskingStrip: View {
    let title: String
    let hand: TapeStyle.Hand
    let scale: CGFloat
    let wear: Double

    var body: some View {
        Image(uiImage: Lettering.image(title, hand: hand))
            .resizable()
            .opacity(1 - 0.1 * wear)
            .frame(width: 440 * scale, height: 92 * scale)
            .background {
                TornStrip()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: "#FBF1D3"), Color(hex: "#F4E6BF"), Color(hex: "#F4E6BF"),
                                Color(hex: "#E5D5AA"),
                            ], startPoint: .top, endPoint: .bottom)
                    )
                    .overlay { TornStrip().fill(Color(hex: "#B16B23").opacity(0.12 * wear)) }
                    .shadow(color: .black.opacity(0.5), radius: 2 * scale, x: 0, y: 3 * scale)
            }
    }
}

private struct TornStrip: Shape {
    func path(in rect: CGRect) -> Path {
        let teeth: [CGFloat] = [0, 0.8, 0.1, 0.9, 0, 0.85, 0.05, 0.9, 0.1, 0.7, 0]
        let depth = rect.width * 0.01
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        for (i, tooth) in teeth.enumerated() {
            let y = rect.minY + rect.height * CGFloat(i) / CGFloat(teeth.count - 1)
            path.addLine(to: CGPoint(x: rect.maxX - tooth * depth, y: y))
        }
        for (i, tooth) in teeth.reversed().enumerated() {
            let y = rect.maxY - rect.height * CGFloat(i) / CGFloat(teeth.count - 1)
            path.addLine(to: CGPoint(x: rect.minX + (1 - tooth) * depth, y: y))
        }
        path.closeSubpath()
        return path
    }
}

/// SwiftUI can’t set handwriting this tight, so each strip is lettered once and kept.
@MainActor enum Lettering {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        return cache
    }()

    static func size(_ title: String, hand: TapeStyle.Hand, in box: CGSize) -> CGFloat {
        var size = hand.size
        while size > 17 {
            let text = attributed(title, hand: hand, size: size)
            let bounds = text.boundingRect(
                with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let widest = title.split(separator: " ").map {
                attributed(String($0), hand: hand, size: size).size().width
            }.max() ?? 0
            if bounds.height <= box.height && widest <= box.width { break }
            size -= 1
        }
        return size
    }

    static func image(_ title: String, hand: TapeStyle.Hand) -> UIImage {
        let key = "\(hand.font) \(title)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let strip = CGSize(width: 440, height: 92)
        let box = CGSize(width: 398, height: 84)
        let text = attributed(title, hand: hand, size: size(title, hand: hand, in: box))
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
        let height = min(box.height, text.boundingRect(with: box, options: options, context: nil).height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.4
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: strip, format: format).image { _ in
            text.draw(
                with: CGRect(x: 21, y: (strip.height - height) / 2 + 2, width: box.width, height: height + 2),
                options: options, context: nil)
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func attributed(_ title: String, hand: TapeStyle.Hand, size: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = size * hand.leading
        paragraph.maximumLineHeight = size * hand.leading
        return NSAttributedString(
            string: title,
            attributes: [
                .font: UIFont(name: hand.font, size: size) ?? .systemFont(ofSize: size, weight: .semibold),
                .paragraphStyle: paragraph, .foregroundColor: UIColor(hand.ink),
            ])
    }
}
