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
    /// The masking tape with the title. It only reads when the cassette stands up.
    var stripOpacity = 1.0
    var showsReels = true
    var miniature: UIImage?

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / 800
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
                Aperture()
                if let miniature, stripOpacity < 1 {
                    Image(uiImage: miniature).resizable()
                        .frame(width: 800 * scale, height: 505 * scale)
                        .opacity(1 - stripOpacity)
                }
                if showsReels {
                    ReelsWindow(
                        scale: scale, progress: min(1, max(0, progress)), playing: playing, speed: speed,
                        duration: duration > 0 ? duration : 1800
                    )
                    .offset(x: 161 * scale, y: 180 * scale)
                }
                // The tape stands on its end in the player. The strip reads across it.
                if stripOpacity > 0 {
                    MaskingStrip(title: title, hand: hand, scale: scale)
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

    fileprivate func plate(_ r: CGFloat, _ fill: Paint) {
        self.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)), with: fill)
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
    @State private var clock: ReelClock?

    /// The reels sit a little under the window.
    private var sunk: CGSize { CGSize(width: lean.width * 5, height: lean.height * 5) }

    var body: some View {
        let spinning = playing && !reduced
        let reel = clock ?? ReelClock(fraction: progress, running: playing)
        ZStack {
            ReelPacks(progress: progress, shift: sunk)
            if staticPack {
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
            RegisterMarks()
        }
        .frame(width: 478 * scale, height: 135 * scale)
        .clipShape(Capsule())
    }

    private func hubs(at fraction: Double) -> some View {
        ZStack {
            ForEach([false, true], id: \.self) { right in
                let turn = reduced ? 0 : angle(right: right, fraction: fraction)
                Hub(lean: lean.turned(by: -turn))
                    .frame(width: 120 * scale, height: 120 * scale)
                    .rotationEffect(.radians(turn))
                    .offset(x: ((right ? 171.5 : -171.5) + sunk.width) * scale, y: sunk.height * scale)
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

/// The tape wound on both reels.
struct ReelPacks: View {
    let progress: Double
    var shift = CGSize.zero

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 478, y: size.height / 135)
            g.box(0, 0, 478, 135, 0, g.wash(0, 135, "#16141B", "#413C3D", "#71635A", "#393238", "#15151B"))
            g.translateBy(x: 67.5 + shift.width, y: 67.5 + shift.height)
            Self.drawRoll(g, fill: 1 - progress)
            g.translateBy(x: 343, y: 0)
            Self.drawRoll(g, fill: progress)
        }
    }

    private static func drawRoll(_ g: GraphicsContext, fill: Double) {
        let r = TapeReel.radius(fill: fill, hub: 68, full: 149)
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
    }
}

/// The cog in the middle of a reel. It’s a hole through the tape, so from an angle you see its walls, the sides
/// of its teeth, and the spindle standing in it.
struct Hub: View {
    /// Along the hub’s own axes, which turn with it.
    var lean = CGSize.zero
    private static let floor: CGFloat = 20
    private static let tooth: CGFloat = 9
    private static let cap: CGFloat = 5

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 120, y: size.height / 120)
            g.translateBy(x: 60, y: 60)
            let front = g
            let slope = hypot(lean.width, lean.height)
            let tilted = slope > 0.01
            func at(_ depth: CGFloat) -> GraphicsContext {
                var layer = front
                layer.translateBy(x: lean.width * depth, y: lean.height * depth)
                return layer
            }
            func shade(_ light: String, _ dark: String, _ depth: Double) -> GraphicsContext.Shading {
                .color(Color(hex: light).blended(with: Color(hex: dark), amount: depth))
            }

            if tilted {
                for step in [4.0, 3, 2, 1] { at(step * 1.7).plate(57, shade("#8C7A5E", "#3A3029", step / 4)) }
            } else {
                g.disc(59, "#120E13", "#100D13", 2)
            }
            g.disc(56, "#D1BD98", "#5E5244")
            g.disc(54, "#FFF1CF", "#FFF9EB", 1)
            g.disc(51, "#F9EACA", "#AF9176", 1)
            g.disc(39, "#140F16", "#594943", 2)

            let hole = CGRect(x: -38.2, y: -38.2, width: 76.4, height: 76.4)
            if tilted {
                // The wall across from you catches the light.
                let side = CGPoint(x: lean.width / slope * 38, y: lean.height / slope * 38)
                g.fill(
                    Path(ellipseIn: hole),
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color(hex: "#A08C6E"), location: 0),
                            .init(color: Color(hex: "#5A4A40"), location: 0.35),
                            .init(color: Color(hex: "#1B151B"), location: 1),
                        ]), startPoint: CGPoint(x: -side.x, y: -side.y), endPoint: side))
            }
            func inside(_ depth: CGFloat) -> GraphicsContext {
                guard tilted else { return front }
                var layer = front
                layer.clip(to: Path(ellipseIn: hole))
                layer.translateBy(x: lean.width * depth, y: lean.height * depth)
                return layer
            }
            if tilted {
                for depth in [5.0, 10, 15] {
                    inside(depth).stroke(Path(ellipseIn: hole), with: .color(Color(hex: "#140E12").opacity(0.35)))
                }
                inside(Self.floor).plate(37.5, .color(Color(hex: "#0D0A10")))
            }
            var deep = inside(Self.floor)
            deep.disc(24, "#0B090E", "#393236")
            deep.rotate(by: .degrees(30))
            for _ in 0..<6 {
                deep.box(-5, -35, 10, 17, 3, .color(Color(hex: "#0D0B0F")))
                deep.box(-4, -34, 8, 6, 2, .color(Color(hex: "#292128")))
                deep.rotate(by: .degrees(60))
            }
            if tilted {
                for step in [6.0, 5, 4, 3, 2, 1] {
                    var layer = inside(Self.tooth * step / 6)
                    for _ in 0..<6 {
                        layer.box(-7, -46, 14, 19, 3, shade("#B7A27C", "#544639", step / 6))
                        layer.rotate(by: .degrees(60))
                    }
                }
            }
            for tooth in 0..<6 {
                g.box(-7, -46, 14, 19, 3, .color(Color(hex: "#FFF0CE")))
                var arc = Path()
                arc.addArc(
                    center: .zero, radius: 45, startAngle: .degrees(-81), endAngle: .degrees(-38), clockwise: false)
                g.stroke(arc, with: .color(Color(hex: tooth == 1 ? "#AD6843" : "#AA9175")), lineWidth: 2.3)
                g.box(-1.65, -47.65, 3.3, 3.3, 1.65, .color(Color(hex: "#907B6C")))
                g.rotate(by: .degrees(60))
            }
            if tilted {
                for step in [5.0, 4, 3, 2, 1] {
                    at(Self.cap + step * 2.2).plate(18, shade("#4A4145", "#17131A", step / 5))
                }
            }
            let cap = at(tilted ? Self.cap : 0)
            cap.disc(18, "#241F25", "#605450")
            cap.disc(14, "#121015", "#0C0B0F", 2)
            cap.box(-7, -7, 14, 14, 7, cap.wash(-6, 6, "#C9B398", "#7D716A", "#3F3533", "#9D856F"), .color(.black))
            cap.disc(2.2, "#211923")
            g.box(-6, -55, 12, 15, 2, .color(Color(hex: "#CD4520")))
        }
    }
}

/// The ticks and reflected light sit on the clear plastic above both rotating spools.
struct RegisterMarks: View {
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 478, y: size.height / 135)
            let glint = Gradient(colors: [.black.opacity(0.6), .clear, .cream.opacity(0.06), .black.opacity(0.46)])
            g.box(
                0, 0, 478, 135, 67.5, .linearGradient(glint, startPoint: .zero, endPoint: CGPoint(x: 0, y: 135)),
                g.wash(0, 135, "#090708", "#85695D", "#D8BC96"), 4)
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
