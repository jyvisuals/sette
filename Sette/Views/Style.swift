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
    var capsule: Color {
        let value = stripe.brightness
        if value < 0.14 { return Color(hex: "#CDC6D1") }
        return value < 0.43 ? stripe.blended(with: .paper, amount: (0.48 - value) * 1.2) : stripe
    }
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

struct Cover: View {
    var show: Podcast
    var size: CGFloat
    var art = false
    var onImage: ((UIImage) -> Void)?
    @State private var bitmap: UIImage?

    var body: some View {
        ZStack {
            show.tile
            Text(show.shortName)
                .font(.system(size: size * 0.36, weight: .heavy))
                .foregroundStyle(show.monogram)
            if let bitmap { Image(uiImage: bitmap).resizable().scaledToFill() }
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
                let image = await Artwork.shared.thumbnail(url), !Task.isCancelled
            else { return }
            bitmap = image
            onImage?(image)
        }
    }
}

actor Artwork {
    static let shared = Artwork()
    private let cache = NSCache<NSURL, UIImage>()

    func thumbnail(_ url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard let (data, _) = try? await PodcastNetwork.session.data(from: url), data.count < 16_777_216,
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.countLimit = 36
        cache.setObject(image, forKey: url as NSURL)
        return image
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
        Text(text).font(.subheadline.bold()).foregroundStyle(Color.cream)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4).padding(.top, 14).padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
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
