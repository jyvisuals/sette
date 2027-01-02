import SwiftUI

/// Front of the removable tape. All the mouldings use the same 800 × 505 coordinate space.
struct CassetteFace: View {
    let image: UIImage?
    let title: String
    let tint: Color
    let progress: Double
    let playing: Bool
    let speed: Double
    var duration: Double = 0
    var showName: String = ""
    var shell: TapeStyle.Shell = .black
    var hand = TapeStyle.hands[0]
    var fill: Double?
    let wear: TapeWear
    /// The masking tape with the title. It only reads when the cassette stands up.
    var stripOpacity = 1.0
    var showsReels = true
    var miniature: UIImage?
    @Environment(\.tapeLoose) private var loose

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / 800
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    TapeBody(shell: shell)
                    ZStack {
                        if let image {
                            CassettePrint(image: image, fill: fill)
                        } else {
                            Color.cream
                            tint.opacity(0.12)
                            TapeStripes().frame(height: 192 * scale).offset(y: 49 * scale)
                            Text(verbatim: showName)
                                .font(.system(size: 74 * scale, weight: .black, design: .serif).italic())
                                .foregroundStyle(Color.keyInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.4)
                                .frame(width: 622 * scale, height: 102 * scale, alignment: .leading)
                                .overlay(alignment: .bottom) { Color.keyInk.frame(height: 2 * scale) }
                                .offset(y: -123 * scale)
                        }
                        PrintTexture()
                    }
                    .frame(width: 736 * scale, height: 364 * scale)
                    .clipShape(RoundedRectangle(cornerRadius: 18 * scale))
                    .offset(x: 32 * scale, y: 29 * scale)
                    wear.frame(width: 800 * scale, height: 505 * scale)
                    Aperture()
                    if let miniature, stripOpacity < 1 {
                        Image(uiImage: miniature).resizable()
                            .frame(width: 800 * scale, height: 505 * scale)
                            .opacity(1 - stripOpacity)
                    }
                }
                .clipShape(TapeFront(open: loose && showsReels), style: FillStyle(eoFill: true))
                if showsReels {
                    ReelsWindow(
                        scale: scale, progress: min(1, max(0, progress)), playing: playing, speed: speed,
                        duration: duration > 0 ? duration : 1800
                    )
                    .offset(x: 161 * scale, y: 180 * scale)
                }
                // The tape stands on its end in the player. The strip reads across it.
                if stripOpacity > 0 {
                    MaskingStrip(title: title, hand: hand, scale: scale, wear: wear.strength)
                        .rotationEffect(.degrees(-91.3))
                        .frame(width: 92 * scale, height: 440 * scale)
                        .offset(x: 694 * scale, y: 19 * scale)
                        .opacity(stripOpacity)
                }
            }
        }
        .aspectRatio(800 / 505, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// The speckle path is generated once, so the ink stays still when the tape moves.
private struct PrintTexture: View {
    static let flecks: Path = {
        var seed: UInt32 = 125
        func next() -> CGFloat {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return CGFloat(seed) / CGFloat(UInt32.max)
        }
        return Path { path in
            for _ in 0..<1600 {
                path.addRect(CGRect(x: 736 * next(), y: 364 * next(), width: 0.7 + next() * 2.8, height: next()))
            }
        }
    }()

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 736, y: size.height / 364)
            g.fill(
                Path(CGRect(x: 0, y: 0, width: 736, height: 364)),
                with: .linearGradient(
                    Gradient(colors: [.cream.opacity(0.08), .clear, .keyInk.opacity(0.12)]),
                    startPoint: .zero, endPoint: CGPoint(x: 736, y: 364)))
            g.fill(Self.flecks, with: .color(.cream.opacity(0.18)))
        }
    }
}

extension GraphicsContext {
    fileprivate typealias Paint = GraphicsContext.Shading

    fileprivate func wash(_ y: CGFloat, _ bottom: CGFloat, _ hex: String...) -> Paint {
        .linearGradient(
            Gradient(colors: hex.map(Color.init(hex:))), startPoint: CGPoint(x: 0, y: y),
            endPoint: CGPoint(x: 0, y: bottom))
    }

    fileprivate func box(
        _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat,
        _ fill: Paint?, _ edge: Paint? = nil, _ thickness: CGFloat = 1.5
    ) {
        let p = Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
        if let fill { self.fill(p, with: fill) }
        if let edge { stroke(p, with: edge, lineWidth: thickness) }
    }

    fileprivate func disc(_ r: CGFloat, _ fill: String?, _ edge: String? = nil, _ thickness: CGFloat = 1.5) {
        let p = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        if let fill { self.fill(p, with: .color(Color(hex: fill))) }
        if let edge { stroke(p, with: .color(Color(hex: edge)), lineWidth: thickness) }
    }

    fileprivate func screws() {
        screw(20, 19, 0.32)
        screw(780, 19, 0.72)
        screw(20, 482, 0.56)
        screw(780, 482, -0.23)
        screw(400, 427, 0.48)
    }

    fileprivate func screw(_ x: CGFloat, _ y: CGFloat, _ turn: Double) {
        var c = self
        c.translateBy(x: x, y: y)
        c.disc(10, "#09090D", "#5D5252")
        c.box(-7, -7, 14, 14, 7, wash(-7, 7, "#E3D5BC", "#696268", "#242128", "#9A8A79"))
        c.rotate(by: .radians(turn))
        c.box(-5, -1.2, 10, 2.4, 0.6, .color(.black))
        c.box(-1.2, -5, 2.4, 10, 0.6, .color(.black))
    }
}

struct Moulding: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 800, y: size.height / 505)
            g.box(
                0, 0, 800, 505, 26, g.wash(0, 505, "#85756E", "#373039", "#191621", "#221F25", "#4A3C3C", "#18171A"),
                .color(.cream.opacity(0.3)), 2)
            g.box(
                4, 4, 792, 497, 23, g.wash(0, 500, "#332F31", "#231F26", "#292429", "#30292B", "#15141A"),
                .color(.black), 3)
            g.box(10, 10, 780, 480, 19, nil, .color(.cream.opacity(0.2)))
            for j in 0..<38 {
                g.box(
                    11, 398 + CGFloat(j) * 2.48, 778, 1, 0,
                    .color(j.isMultiple(of: 2) ? .cream.opacity(0.25) : .black.opacity(0.5)))
            }
            for j in 0..<60 {
                let x = 12.3 + CGFloat(j) * 0.13
                for left in [x, 793 - x] {
                    g.box(left, 41 + CGFloat(j) * 5.8, 7, 1.8, 0.5, .color(.black.opacity(0.6)))
                }
            }
            g.box(25, 23, 750, 377, 24, .color(Color(hex: "#100F13")), .color(.cream.opacity(0.25)), 2)
            g.box(29, 26, 742, 369, 21, .color(.black), .color(.black), 3)

            var shield = Path()
            shield.move(to: CGPoint(x: 134, y: 504))
            shield.addLine(to: CGPoint(x: 163, y: 427))
            shield.addQuadCurve(to: CGPoint(x: 180, y: 413), control: CGPoint(x: 168, y: 413))
            shield.addLine(to: CGPoint(x: 620, y: 413))
            shield.addQuadCurve(to: CGPoint(x: 640, y: 427), control: CGPoint(x: 635, y: 413))
            shield.addLine(to: CGPoint(x: 668, y: 504))
            shield.closeSubpath()
            g.fill(shield, with: g.wash(412, 505, "#776660", "#403637", "#211B20", "#151216"))
            g.stroke(shield, with: .color(.black), lineWidth: 4)
            for j in 0..<19 {
                g.box(179, 427 + CGFloat(j) * 3, 443, 1, 0.5, .color(.black.opacity(0.34)))
            }
            for x: CGFloat in [224, 296, 504, 576] {
                var hole = g
                let outer = x == 224 || x == 576
                hole.translateBy(x: x, y: outer ? 465 : 474)
                hole.disc(outer ? 15 : 10, "#100F15", "#827769", 2)
                hole.disc(outer ? 11 : 7, "#09070A")
            }
            for x: CGFloat in [86, 714] {
                var hole = g
                hole.translateBy(x: x, y: 454)
                hole.disc(19, "#141216", "#675650", 2)
                hole.disc(14, "#292228", "#080609", 3)
                hole.disc(9, "#0A070A")
            }
            g.screws()
        }
    }
}

/// Metal stays metal when the plastic around it is colored.
struct Screws: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 800, y: size.height / 505)
            g.screws()
        }
    }
}

private struct Aperture: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 800, y: size.height / 505)
            g.box(32, 29, 736, 364, 18, nil, .color(.cream.opacity(0.38)), 2)
            g.box(35, 32, 730, 358, 16, nil, .color(.black.opacity(0.2)), 1)
            g.box(147, 166, 506, 163, 81.5, .color(.cream.opacity(0.74)), .color(.black.opacity(0.62)), 2)
            g.box(
                151, 170, 498, 155, 77.5, g.wash(168, 325, "#0E0C0F", "#322A2C", "#4B3832", "#09070B"), .color(.black),
                2)
            g.box(157, 176, 486, 143, 71.5, .color(Color(hex: "#100D14")), .color(.cream.opacity(0.35)), 1.8)
            g.box(58, 316, 46, 48, 6, .color(.backgroundInk.opacity(0.88)), .color(.cream.opacity(0.68)))
            g.translateBy(x: 81, y: 340)
            g.rotate(by: .degrees(-90))
            g.draw(Text("A").font(.system(size: 34, weight: .heavy)).foregroundStyle(Color.cream), at: .zero)
        }
    }
}

/// The pack diameter changes only with the player's position. Only the two hubs need a display clock.
/// Turns half-second progress reports into steady reels that stop exactly where they are.
struct ReelClock: Equatable {
    var fraction: Double
    var since = Date.now
    var running: Bool

    func shown(at date: Date, speed: Double, duration: Double) -> Double {
        guard running, duration > 0 else { return fraction }
        return min(1, fraction + max(0, min(1.5, date.timeIntervalSince(since))) * speed / duration)
    }

    /// Small differences are timing noise. Ease into them while running, and ignore them once stopped.
    mutating func hear(_ progress: Double, at date: Date, speed: Double, duration: Double) {
        let now = shown(at: date, speed: speed, duration: duration)
        let gap = progress - now
        if abs(gap) * duration > 0.6 {
            fraction = progress
        } else {
            fraction = running ? now + gap * 0.2 : now
        }
        since = date
    }

    mutating func run(_ on: Bool, at date: Date, speed: Double, duration: Double) {
        fraction = shown(at: date, speed: speed, duration: duration)
        since = date
        running = on
    }
}

struct ReelsWindow: View {
    let scale: CGFloat
    let progress: Double
    let playing: Bool
    let speed: Double
    let duration: Double
    var staticPack = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.tapeLean) private var lean
    @Environment(\.tapeLoose) private var loose
    @Environment(\.poleTurns) private var poles
    @Environment(\.reelRush) private var rush
    @State private var clock: ReelClock?

    /// The cogs lie under the window.
    private var sunk: CGSize {
        CGSize(width: lean.width * TapeWindow.hub, height: lean.height * TapeWindow.hub)
    }

    var body: some View {
        let spinning = playing && !reduced
        let reel = clock ?? ReelClock(fraction: progress, running: playing)
        ZStack {
            if let rush, !reduced, !staticPack, !loose {
                TimelineView(.animation) { frame in racing(rush, at: frame.date) }
            } else {
                ReelPacks(progress: progress, lean: lean, loose: loose)
                    .clipShape(TapeHoles(open: loose, lean: lean), style: FillStyle(eoFill: true))
            }
            if rush != nil && !reduced && !loose {
                EmptyView()
            } else if staticPack {
                hubs(at: progress)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !spinning)) { frame in
                    hubs(at: reel.shown(at: frame.date, speed: speed, duration: duration))
                }
                .onAppear { clock = ReelClock(fraction: progress, running: playing) }
                .onChange(of: progress) {
                    var next = clock ?? reel
                    next.hear(progress, at: .now, speed: speed, duration: duration)
                    clock = next
                }
                .onChange(of: playing) {
                    var next = clock ?? reel
                    next.run(playing, at: .now, speed: speed, duration: duration)
                    clock = next
                }
                .onChange(of: speed) { old, _ in
                    var next = clock ?? reel
                    next.run(playing, at: .now, speed: old, duration: duration)
                    clock = next
                }
            }
            if loose { WindowLip(lean: lean) }
            RegisterMarks(lean: loose ? lean : .zero)
        }
        .frame(width: 478 * scale, height: 135 * scale)
        .clipShape(Capsule())
    }

    private func hubs(at fraction: Double) -> some View {
        wheels([false, true].map { reduced ? 0 : angle(right: $0, fraction: fraction) })
    }

    /// A burst of winding, too fast to see the teeth.
    private func racing(_ rush: Deck.Rush, at date: Date) -> some View {
        let way = rush.way(at: date)
        let turns = [false, true].map { right in
            let start = angle(right: right, fraction: rush.from)
            let gap = angle(right: right, fraction: rush.to) - start
            // It stops between the same teeth as it would have, after a few whole turns instead of dozens.
            return start + (gap.truncatingRemainder(dividingBy: 2 * .pi) - 10 * .pi) * way
        }
        return ZStack {
            ReelPacks(progress: rush.from + (rush.to - rush.from) * way)
            wheels(turns, smear: rush.smear(at: date))
        }
    }

    private func wheels(_ turns: [Double], smear: Double = 0) -> some View {
        poles?.left = turns[0]
        poles?.right = turns[1]
        return ZStack {
            ForEach(0..<2) { side in
                ZStack {
                    Hub(lean: loose ? lean.turned(by: -turns[side]) : .zero, seated: !loose, capped: false)
                        .rotationEffect(.radians(turns[side]))
                    if smear > 0 { HubSmear().opacity(smear) }
                    if !loose { PoleCap() }
                }
                .frame(width: 120 * scale, height: 120 * scale)
                .offset(x: (343 * CGFloat(side) - 171.5 + sunk.width) * scale, y: sunk.height * scale)
            }
        }
    }

    // The angular speed of a reel is the tape's linear speed divided by its current radius.
    // Integrate with respect to fill so scrubbing back lands the wheels at the same angle.
    private func angle(right: Bool, fraction: Double) -> Double {
        let radius = TapeReel.radius(fill: right ? fraction : 1 - fraction, hub: 68, full: 149)
        let travel = right ? radius - 68 : 149 - radius
        return (right ? -1.31 : -0.18) - duration * 2 * 172 * travel / (149 * 149 - 68 * 68)
    }

}

extension CGSize {
    /// The same direction, measured along axes that are turned.
    fileprivate func turned(by angle: Double) -> CGSize {
        CGSize(width: width * cos(angle) - height * sin(angle), height: width * sin(angle) + height * cos(angle))
    }
}

/// The tape wound on both reels. Leaning, it has an edge as high as the tape is wide, and between the two
/// you see the inside of the shell and the window in its back.
struct ReelPacks: View {
    let progress: Double
    var lean = CGSize.zero
    var loose = false

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 478, y: size.height / 135)
            let slope = hypot(lean.width, lean.height)
            // From straight ahead it looks as it does in the recorder.
            let clear = loose ? min(1, slope / 0.5) : 0
            if clear > 0 { inside(g, clear: clear) }
            var sheen = g
            sheen.opacity = 1 - 0.72 * clear
            sheen.box(0, 0, 478, 135, 0, g.wash(0, 135, "#16141B", "#413C3D", "#71635A", "#393238", "#15151B"))
            for (side, fill) in [1 - progress, progress].enumerated() {
                var roll = g
                roll.translateBy(x: TapeWindow.hubs[side], y: 67.5)
                // You look from in front of the middle, so the edges that face the middle show as well.
                let inward = loose ? 0.46 * min(1, slope / 0.4) * (side == 0 ? 1 : -1) : 0
                Self.drawRoll(roll, fill: fill, lean: lean, seen: CGSize(width: lean.width + inward, height: lean.height))
            }
        }
    }

    private func inside(_ g: GraphicsContext, clear: Double) {
        let far = TapeWindow.pane(lean, at: TapeWindow.back)
        let down = lean.height < 0 ? -1.0 : 1
        func across(_ colors: [String]) -> GraphicsContext.Shading {
            .linearGradient(
                Gradient(colors: colors.map(Color.init(hex:))), startPoint: CGPoint(x: 0, y: 67.5 - 67.5 * down),
                endPoint: CGPoint(x: 0, y: 67.5 + 67.5 * down))
        }
        var shell = g
        shell.clip(to: far, options: .inverse)
        shell.box(0, 0, 478, 135, 0, across(["#6A5B55", "#3B3234", "#1D181C"]))
        var edge = g
        edge.clip(to: far)
        edge.clip(to: TapeWindow.pane(lean, at: TapeWindow.backEnd), options: .inverse)
        edge.box(0, 0, 478, 135, 0, .color(Color(hex: "#8F7D70")))
        var rim = g
        rim.opacity = clear
        rim.stroke(far, with: .color(Color(hex: "#D9C4AC")), lineWidth: 1.4)
    }

    private static func drawRoll(_ context: GraphicsContext, fill: Double, lean: CGSize, seen: CGSize) {
        let r = TapeReel.radius(fill: fill, hub: 68, full: 149)
        let slope = hypot(seen.width, seen.height)
        var g = context
        g.translateBy(x: lean.width * TapeWindow.roll, y: lean.height * TapeWindow.roll)
        if slope > 0.01 {
            // Its edge is the last turn of tape, and that one shines.
            let long = slope * (TapeWindow.rollEnd - TapeWindow.roll)
            let way = atan2(seen.height, seen.width)
            var edge = Path(roundedRect: CGRect(x: -r, y: -r, width: 2 * r + long, height: 2 * r), cornerRadius: r)
            edge = edge.applying(CGAffineTransform(rotationAngle: way))
            g.fill(
                edge,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color(hex: "#4A2C23"), location: 0),
                        .init(color: Color(hex: "#8D5B41"), location: 0.22),
                        .init(color: Color(hex: "#C48B63"), location: 0.4),
                        .init(color: Color(hex: "#8A583F"), location: 0.52),
                        .init(color: Color(hex: "#553428"), location: 0.8),
                        .init(color: Color(hex: "#3A221C"), location: 1),
                    ]), startPoint: CGPoint(x: 0, y: -67), endPoint: CGPoint(x: 0, y: 67)))
            // Less light reaches the far end.
            let end = CGPoint(x: cos(way) * (r + long), y: sin(way) * (r + long))
            g.fill(
                edge,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: r / (r + long)), .init(color: .black.opacity(0.4), location: 1),
                    ]), startPoint: .zero, endPoint: end))
            g.stroke(edge, with: .color(Color(hex: "#120A09")), lineWidth: 1.4)
        }
        g.box(
            -r, -r, 2 * r, 2 * r, r, g.wash(-r, r, "#201619", "#412621", "#2D191B", "#402D25", "#170E13"),
            .color(.black.opacity(0.86)), 1.6)
        var light = Path()
        var dark = Path()
        for radius in stride(from: 63.0, to: r, by: 1.7) {
            let ellipse = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
            dark.addEllipse(in: ellipse)
            light.addEllipse(in: ellipse.insetBy(dx: 0.7, dy: 0.7))
        }
        g.stroke(dark, with: .color(.black.opacity(0.42)), lineWidth: 0.5)
        g.stroke(light, with: .color(Color(hex: "#E39F62").opacity(0.18)), lineWidth: 0.6)
        guard slope > 0.01 else { return }
        var corner = Path()
        let way = Angle(radians: atan2(seen.height, seen.width))
        corner.addArc(
            center: .zero, radius: r - 0.8, startAngle: way - .radians(1.4), endAngle: way + .radians(1.4),
            clockwise: false)
        g.stroke(corner, with: .color(Color(hex: "#FFCDA0").opacity(min(0.75, slope))), lineWidth: 1.3)
    }
}

/// The edge of the front half of the shell, on the side that you see when the tape leans.
private struct WindowLip: View {
    let lean: CGSize

    var body: some View {
        Canvas { g, size in
            guard hypot(lean.width, lean.height) > 0.01 else { return }
            g.scaleBy(x: size.width / 478, y: size.height / 135)
            let end = TapeWindow.pane(lean, at: TapeWindow.lip)
            let down = lean.height < 0 ? -1.0 : 1
            var lip = g
            lip.clip(to: end, options: .inverse)
            lip.box(
                0, 0, 478, 135, 0,
                .linearGradient(
                    Gradient(stops: [
                        .init(color: Color(hex: "#B49C84"), location: 0),
                        .init(color: Color(hex: "#6D5B50"), location: 0.18),
                        .init(color: Color(hex: "#2A2124"), location: 0.6),
                        .init(color: Color(hex: "#120E12"), location: 1),
                    ]), startPoint: CGPoint(x: 0, y: 67.5 - 67.5 * down),
                    endPoint: CGPoint(x: 0, y: 67.5 + 67.5 * down)))
            g.stroke(end, with: .color(Color(hex: "#0B080A")), lineWidth: 1.6)
        }
    }
}

/// The cog in the middle of a reel. It’s a hole right through the tape with teeth around it. In the deck a pole
/// of the recorder stands in it. When the tape comes off, the cog goes along and the pole stays.
struct Hub: View {
    /// Along the hub’s own axes, which turn with it.
    var lean = CGSize.zero
    /// Around a pole. Without one you look right through.
    var seated = true
    /// The round top of the pole catches the same light however far it has turned, so it can be drawn on its own.
    var capped = true
    nonisolated private static let hole: CGFloat = 38.2
    nonisolated private static let depth: CGFloat = 30
    private static let tooth: CGFloat = 9

    /// What you can see through, from this angle.
    nonisolated static func opening(_ lean: CGSize, at center: CGPoint = .zero) -> Path {
        let front = Path(ellipseIn: CGRect(x: center.x - hole, y: center.y - hole, width: 2 * hole, height: 2 * hole))
        let x = lean.width * depth
        let y = lean.height * depth
        return hypot(x, y) < 0.3 ? front : front.intersection(front.offsetBy(dx: x, dy: y))
    }

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 120, y: size.height / 120)
            g.translateBy(x: 60, y: 60)
            let slope = hypot(lean.width, lean.height)
            let tilted = !seated && slope > 0.01
            let hole = Self.opening(.zero)
            func shade(_ light: String, _ dark: String, _ depth: Double) -> GraphicsContext.Shading {
                .color(Color(hex: light).blended(with: Color(hex: dark), amount: depth))
            }

            if seated {
                g.pole()
                if capped { g.poleCap() }
            }
            if tilted {
                // Down to the tape that’s wound around it.
                for step in [6.0, 5, 4, 3, 2, 1] {
                    var side = g
                    side.translateBy(x: lean.width * step * 1.5, y: lean.height * step * 1.5)
                    side.ring(57, shade("#9A8768", "#3A3029", step / 6))
                }
            } else {
                g.ring(59, .color(Color(hex: "#120E13")), "#100D13", 2)
            }
            g.ring(56, .color(Color(hex: "#D1BD98")), "#5E5244")
            g.ring(54, .color(Color(hex: "#FFF1CF")), "#FFF9EB", 1)
            g.ring(51, .color(Color(hex: "#F9EACA")), "#AF9176", 1)

            if tilted {
                // The wall across from you catches the light.
                var wall = g
                wall.clip(to: hole)
                wall.clip(to: Self.opening(lean), options: .inverse)
                let side = CGPoint(x: lean.width / slope * 38, y: lean.height / slope * 38)
                wall.fill(
                    hole,
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color(hex: "#A08C6E"), location: 0),
                            .init(color: Color(hex: "#5A4A40"), location: 0.35),
                            .init(color: Color(hex: "#1B151B"), location: 1),
                        ]), startPoint: CGPoint(x: -side.x, y: -side.y), endPoint: side))
                for depth in [8.0, 16, 24] {
                    wall.stroke(
                        hole.offsetBy(dx: lean.width * depth, dy: lean.height * depth),
                        with: .color(Color(hex: "#140E12").opacity(0.35)))
                }
                wall.stroke(
                    hole.offsetBy(dx: lean.width * Self.depth, dy: lean.height * Self.depth),
                    with: .color(Color(hex: "#0A070A")), lineWidth: 2)
                for step in [6.0, 5, 4, 3, 2, 1] {
                    var layer = g
                    layer.clip(to: hole)
                    layer.translateBy(
                        x: lean.width * Self.tooth * step / 6, y: lean.height * Self.tooth * step / 6)
                    for _ in 0..<6 {
                        layer.box(-7, -46, 14, 19, 3, shade("#B7A27C", "#544639", step / 6))
                        layer.rotate(by: .degrees(60))
                    }
                }
            }
            g.stroke(Path(ellipseIn: CGRect(x: -39, y: -39, width: 78, height: 78)),
                with: .color(Color(hex: "#594943")), lineWidth: 2)
            for tooth in 0..<6 {
                g.box(-7, -46, 14, 19, 3, .color(Color(hex: "#FFF0CE")))
                var arc = Path()
                arc.addArc(
                    center: .zero, radius: 45, startAngle: .degrees(-81), endAngle: .degrees(-38), clockwise: false)
                g.stroke(arc, with: .color(Color(hex: tooth == 1 ? "#AD6843" : "#AA9175")), lineWidth: 2.3)
                g.box(-1.65, -47.65, 3.3, 3.3, 1.65, .color(Color(hex: "#907B6C")))
                g.rotate(by: .degrees(60))
            }
            g.box(-6, -55, 12, 15, 2, .color(Color(hex: "#CD4520")))
        }
    }
}

/// A cog that turns too fast. Its teeth and the fins between them run into rings.
private struct HubSmear: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 120, y: size.height / 120)
            g.translateBy(x: 60, y: 60)
            for (r, color) in [(56.0, "#E0CDA9"), (50, "#D2BE9C"), (46, "#8B7F6C"), (35, "#5B5148"), (27, "#2F2A2D")] {
                g.disc(r, color)
            }
        }
    }
}

/// The top of a pole, in a square as large as its cog’s.
struct PoleCap: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 120, y: size.height / 120)
            g.translateBy(x: 60, y: 60)
            g.poleCap()
        }
    }
}

extension GraphicsContext {
    /// A pole of the recorder, seen from the front. It has a fin between every two teeth of the cog around it.
    func pole() {
        fill(Hub.opening(.zero), with: .color(Color(hex: "#0D0B10")))
        disc(31, nil, "#000000", 1)
        fill(
            Path(ellipseIn: CGRect(x: -31, y: -31, width: 62, height: 62)),
            with: .radialGradient(
                Gradient(colors: ["#3A3338", "#1A171B", "#08070A"].map(Color.init(hex:))),
                center: CGPoint(x: -4, y: -10), startRadius: 0, endRadius: 46))
        var fins = self
        fins.rotate(by: .degrees(30))
        for _ in 0..<6 {
            fins.box(-4.5, -35, 9, 18, 3, .color(Color(hex: "#4A4347")), .color(Color(hex: "#8D847C")), 0.8)
            fins.box(-2, -33, 1.6, 12, 0.8, .color(Color(hex: "#A79D92")))
            fins.rotate(by: .degrees(60))
        }
    }

    func standingPole(turned angle: Double) {
        var turned = self
        turned.rotate(by: .radians(angle))
        turned.pole()
        poleCap()
    }

    func poleCap() {
        func steel(_ r: CGFloat, _ colors: [String], _ x: CGFloat, _ y: CGFloat, _ reach: CGFloat, _ edge: String) {
            fill(
                Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                with: .radialGradient(
                    Gradient(colors: colors.map(Color.init(hex:))), center: CGPoint(x: x, y: y), startRadius: 0,
                    endRadius: reach))
            disc(r, nil, edge, 1)
        }
        steel(22, ["#8F8781", "#4A4346", "#151317"], -7, -9, 34, "#0B090C")
        steel(16.5, ["#F1E6D6", "#8B837F", "#2A262A"], -6, -7, 25, "#100D11")
        disc(5.5, "#151216", "#5D5552", 0.8)
    }

    /// A disc with the hole of the cog in it.
    fileprivate func ring(_ r: CGFloat, _ fill: Shading, _ edge: String? = nil, _ thickness: CGFloat = 1.5) {
        var path = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        path.addPath(Hub.opening(.zero))
        self.fill(path, with: fill, style: FillStyle(eoFill: true))
        if let edge { disc(r, nil, edge, thickness) }
    }
}

/// The wound tape has the same two holes as the cogs in it, for as long as the tape is off its poles.
struct TapeHoles: Shape {
    let open: Bool
    let lean: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        guard open else { return path }
        let scale = rect.width / TapeWindow.size.width
        for x in TapeWindow.hubs {
            let center = CGPoint(x: x + lean.width * TapeWindow.hub, y: 67.5 + lean.height * TapeWindow.hub)
            path.addPath(Hub.opening(lean, at: center), transform: CGAffineTransform(scaleX: scale, y: scale))
        }
        return path
    }
}

/// The face of the tape without what lies behind its window. Off the poles you look in there, and right through.
struct TapeFront: Shape {
    let open: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        guard open else { return path }
        let scale = rect.width / 800
        // A hair smaller than the window, or light would come through along its edge.
        path.addPath(
            TapeWindow.pane().offsetBy(dx: 161, dy: 180).scaled(by: 476 / 478, around: CGPoint(x: 400, y: 247.5)),
            transform: CGAffineTransform(scaleX: scale, y: scale))
        return path
    }
}

extension Path {
    fileprivate func scaled(by k: CGFloat, around c: CGPoint) -> Path {
        applying(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: c.x * (1 - k), ty: c.y * (1 - k)))
    }
}

/// The window in the face, and how deep everything behind it lies, in the tape’s own units. What lies deeper
/// slides further when the tape leans.
enum TapeWindow {
    nonisolated static let size = CGSize(width: 478, height: 135)
    /// The middles of both cogs, from the left.
    nonisolated static let hubs: [CGFloat] = [67.5, 410.5]
    /// Where the front half of the shell ends.
    nonisolated static let lip: CGFloat = 13
    nonisolated static let hub: CGFloat = 13
    /// The wound tape is as thick as the tape is wide.
    nonisolated static let roll: CGFloat = 21
    nonisolated static let rollEnd: CGFloat = 52
    /// The window on the other side.
    nonisolated static let back: CGFloat = 60
    nonisolated static let backEnd: CGFloat = 72

    nonisolated static func pane(_ lean: CGSize = .zero, at depth: CGFloat = 0) -> Path {
        Path(
            roundedRect: CGRect(origin: CGPoint(x: lean.width * depth, y: lean.height * depth), size: size),
            cornerRadius: 67.5)
    }
}

/// How far the poles have turned. They stop between the teeth of whatever cog was around them last.
final class PoleTurns {
    var left = -0.18
    var right = -1.31
}

extension EnvironmentValues {
    /// Off the poles: on its way in or out, or turning over.
    @Entry var tapeLoose = false
    @Entry var poleTurns: PoleTurns?
    /// Ads that are being wound past right now.
    @Entry var reelRush: Deck.Rush?
}

/// The ticks and reflected light sit on the clear plastic above both rotating spools.
struct RegisterMarks: View {
    /// The light wanders over the plastic as it leans.
    var lean = CGSize.zero

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 478, y: size.height / 135)
            let glint = Gradient(colors: [.black.opacity(0.6), .clear, .cream.opacity(0.06), .black.opacity(0.46)])
            g.box(
                0, 0, 478, 135, 67.5, .linearGradient(glint, startPoint: .zero, endPoint: CGPoint(x: 0, y: 135)),
                g.wash(0, 135, "#090708", "#85695D", "#D8BC96"), 4)
            let slope = hypot(lean.width, lean.height)
            if slope > 0.01 {
                let y = 67.5 + (slope * 1.25 - 1) * 95
                let bright = min(1, slope * 3)
                var light = g
                light.concatenate(CGAffineTransform(a: 1, b: 0.16, c: 0, d: 1, tx: 0, ty: -38))
                light.box(
                    -20, -150, 520, 500, 0,
                    .linearGradient(
                        Gradient(stops: [
                            .init(color: .cream.opacity(0), location: 0),
                            .init(color: .cream.opacity(0.34 * bright), location: 0.5),
                            .init(color: .cream.opacity(0.1 * bright), location: 0.62),
                            .init(color: .cream.opacity(0), location: 1),
                        ]), startPoint: CGPoint(x: 0, y: y - 46), endPoint: CGPoint(x: 0, y: y + 46)))
            }
            for x: CGFloat in [67.5, 410.5] {
                var rim = g
                rim.translateBy(x: x, y: 67.5)
                rim.disc(64.5, nil, "#08070C", 4)
                rim.disc(62.5, nil, "#786354")
                rim.disc(60, nil, "#100D10", 2)
            }
            for j in 0..<15 {
                let h: CGFloat = j.isMultiple(of: 7) ? 14 : j.isMultiple(of: 2) ? 8 : 6
                let x = 155 + CGFloat(j) * 12
                g.box(x, 15, 1.6, h, 0.5, .color(.cream.opacity(0.65)))
                g.box(x, 120 - h * 0.62, 1.4, h * 0.62, 0.5, .color(.cream.opacity(0.4)))
            }
            var pointer = Path()
            pointer.addLines([CGPoint(x: 233, y: 100), CGPoint(x: 239, y: 92), CGPoint(x: 245, y: 100)])
            g.fill(pointer, with: .color(.cream.opacity(0.72)))
        }
    }
}
