import SwiftUI

/// Lifetime listening belongs to the show, so each of its episodes inherits
/// the same shell. Only crossing a threshold invalidates the cached miniature.
struct TapeWear: View, Equatable {
    private static let hours: [Double] = [2, 5, 10, 20, 35, 50, 75, 100]
    let stage: Int
    private let pattern: UInt32

    init(_ show: Podcast) {
        let hours = show.stats.lifetime / 3600
        stage = Self.hours.prefix { hours >= $0 }.count
        pattern = TapeStyle.number(show.title)
    }

    var strength: Double { Double(stage) / Double(Self.hours.count) }

    var body: some View {
        if stage > 0 {
            let marks = self.marks
            Canvas { context, size in
                context.scaleBy(x: size.width / 800, y: size.height / 505)
                let paper = Path(roundedRect: CGRect(x: 32, y: 29, width: 736, height: 364), cornerRadius: 18)
                var print = context
                print.clip(to: paper)
                print.opacity = strength
                print.fill(
                    paper,
                    with: .linearGradient(
                        Gradient(colors: [.cream.opacity(0.16), .cream.opacity(0.05), .cream.opacity(0.11)]),
                        startPoint: CGPoint(x: 46, y: 20), endPoint: CGPoint(x: 630, y: 390)))
                for corner in marks.corners {
                    print.fill(
                        paper, with: .radialGradient(
                            Gradient(colors: [.cream.opacity(0.48), .clear]), center: corner, startRadius: 0,
                            endRadius: 102))
                }
                // Ink rubs away to reveal paper. Only the deepest nicks expose the backing.
                print.fill(marks.paper, with: .color(.cream.opacity(0.84)))
                print.fill(marks.nicks, with: .color(.keyInk.opacity(0.63 * strength)))

                context.clip(to: Path(roundedRect: CGRect(x: 2, y: 2, width: 796, height: 501), cornerRadius: 24))
                context.opacity = strength
                context.fill(marks.scuffs, with: .color(.cream.opacity(0.49)))
                context.fill(marks.rim, with: .color(.cream.opacity(0.68 * strength)))
                // A pair of offset edges catches the light like a shallow groove.
                context.stroke(marks.scratches, with: .color(.black.opacity(0.31)), lineWidth: 1.45)
                context.translateBy(x: 0.6, y: 1.2)
                context.stroke(marks.scratches, with: .color(.white.opacity(0.54)), lineWidth: 1.1)
            }
            .allowsHitTesting(false)
        }
    }

    /// The printed case moves with every scroll. Cache just its transparent
    /// patina at full strength and vary the opacity as listening adds up.
    @ViewBuilder var jacket: some View {
        if stage > 0 {
            Image(uiImage: marks.jacket).resizable().opacity(strength * 0.72).allowsHitTesting(false)
        }
    }

    private static let patterns: NSCache<NSNumber, Marks> = {
        let cache = NSCache<NSNumber, Marks>()
        cache.countLimit = 32
        return cache
    }()

    // Reuse a show's paths across sizes and frames. Avoid any work for unworn tapes.
    private var marks: Marks {
        let key = NSNumber(value: pattern)
        if let ready = Self.patterns.object(forKey: key) { return ready }
        let marks = Marks(seed: pattern)
        Self.patterns.setObject(marks, forKey: key)
        return marks
    }

    private final class Marks {
        @MainActor lazy var jacket: UIImage = {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 368, height: 182)
            return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
                let c = renderer.cgContext
                c.scaleBy(x: 0.5, y: 0.5)
                c.translateBy(x: -32, y: -29)
                let cream = UIColor(Color.cream)
                c.setFillColor(cream.withAlphaComponent(0.1).cgColor)
                c.fill(CGRect(x: 32, y: 29, width: 736, height: 364))
                c.setFillColor(cream.withAlphaComponent(0.85).cgColor)
                c.addPath(paper.cgPath)
                c.fillPath()
                c.setStrokeColor(UIColor.white.withAlphaComponent(0.52).cgColor)
                c.setLineWidth(1.6)
                c.addPath(scratches.cgPath)
                c.strokePath()
            }
        }()

        var corners: [CGPoint] = []
        var paper = Path()
        var nicks = Path()
        var scratches = Path()
        var scuffs = Path()
        var rim = Path()

        init(seed: UInt32) {
            var state = seed &* 0x9E37_79B9
            func random() -> CGFloat {
                state = 1_664_525 &* state &+ 1_013_904_223
                return CGFloat(state) / CGFloat(UInt32.max)
            }

            // Rubs cluster around two corners and trail off along their edges.
            for side in 0...1 {
                let left = side == 0
                let top = random() > 0.5
                let x: CGFloat = left ? 32 : 768
                let y: CGFloat = top ? 29 : 393
                let dx: CGFloat = left ? 1 : -1
                let dy: CGFloat = top ? 1 : -1
                corners.append(CGPoint(x: x, y: y))
                for _ in 0..<195 {
                    let horizontal = random() < 0.62
                    let t = random()
                    let along = t * t * 155
                    let inset = random() * random() * (8 + 17 * (1 - t))
                    let length = 1 + random() * random() * 14
                    let width = 0.6 + random() * 2.9
                    let chip = CGRect(
                        x: x + dx * (horizontal ? along : inset), y: y + dy * (horizontal ? inset : along),
                        width: dx * (horizontal ? length : width), height: dy * (horizontal ? width : length))
                        .standardized
                    paper.addEllipse(in: chip)
                    if inset < 4, random() < 0.38 { nicks.addEllipse(in: chip.insetBy(dx: 0.25, dy: 0.25)) }
                }
                for _ in 0..<75 {
                    let cx = x + dx * (random() * 164 - 16)
                    let cy = top ? 6 + random() * 13 : 484 + random() * 13
                    scuffs.addEllipse(in: CGRect(x: cx, y: cy, width: 1 + random() * 10, height: 0.6 + random() * 1.8))
                }
            }

            // Ridges polish first at the high points along the edge of the shell.
            for _ in 0..<46 {
                let x: CGFloat = random() < 0.5 ? 14 : 780
                let y = 41 + 5.8 * floor(random() * 60)
                rim.addRect(CGRect(x: x, y: y - 1.2, width: random() * 5 + 1, height: 1.5))
            }
            // Short parallel scratches from sliding in and out of a case.
            for i in 0..<11 {
                let x = random() * 640 + 26
                let y = i < 5 ? 406 + random() * 76 : 52 + random() * 317
                let dx = 28 + random() * 95
                let dy = (random() - 0.5) * 86
                for _ in 0..<3 {
                    let offset = random() * 9
                    let start = random() * 0.48
                    let end = start + random() * 0.62
                    scratches.move(to: CGPoint(x: x + dx * start, y: y + dy * start + offset))
                    scratches.addLine(to: CGPoint(x: x + dx * end, y: y + dy * end + offset + random() * 2))
                }
            }
        }
    }
}
