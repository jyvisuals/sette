import SwiftUI

// Door and bay share a 900 × 528 coordinate system. Only the door and cassette
// hinge outwards. Their parent projects the three flat surfaces together.
struct DeckBay: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 900, y: size.height / 528)
            context.fill(panel(0, 0, 900, 528, 45), with: .vertical(0, 528, 0x0B080F, 0x1E151D, 0xC8A98C))
            context.fill(panel(2, 2, 896, 524, 43), with: .paint(0x09080D))
            context.fill(
                panel(14, 14, 872, 500, 32),
                with: .metal(486, 248, 441, 0x45383D, 0x1A151D, 0x09070E))

            for x: CGFloat in [19, 859] {
                // The notes arrow sits over the other end.
                if x == 19 {
                    context.fill(panel(x, 106, 23, 317, 3), with: .horizontal(x, x + 22, 0x17151B, 0x373135, 0x19171D))
                    for i in 0..<27 {
                        context.fill(panel(x + 2, 111 + CGFloat(i) * 11, 18, 3, 1), with: .paint(0x0A0811))
                    }
                    context.fill(panel(x + 3, 354, 16, 77, 3), with: .paint(0x100D14))
                }
                context.fill(disc(x + 11, 68, 11), with: .paint(0x3D343A))
                context.fill(disc(x + 11, 68, 7), with: .paint(0x0B0910))
            }
            context.fill(panel(175, 16, 550, 13, 3), with: .paint(0x3A3134, 0.32))
            context.fill(panel(231, 19, 438, 5, 2), with: .paint(0x0A080D))

            // Locate both drive shafts directly beneath the reel hubs.
            context.translateBy(x: 55.2, y: 33)
            context.scaleBy(x: 0.987, y: 0.987)
            context.clip(to: Path(CGRect(x: 0, y: 0, width: 800, height: 488)))
            context.moulding(
                panel(8, 8, 784, 486, 15), .vertical(0, 496, 0x18171B, 0x09090C, 0x232126, 0x0A090B),
                .paint(0x79665F, 0.4), 2)
            context.moulding(panel(82, 103, 636, 270, 29), .paint(0x08070C), .paint(0x383237), 5)
            context.moulding(panel(310, 84, 180, 61, 7), .paint(0x131216), .paint(0x46434A), 2)
            for i in 0..<12 {
                context.fill(panel(323 + CGFloat(i) * 13, 93, 8, 41, 2), with: .paint(0x08080B))
            }
            for x: CGFloat in [228.5, 571.5] {
                Self.spindle(context, at: x)
            }
            for x: CGFloat in [68, 732] {
                context.moulding(panel(x - 6, 147, 12, 208, 4), .paint(0x322F33), .paint(0x78746C), 1)
                context.moulding(disc(x, 58, 12), .paint(0x09090D), .paint(0xFFFFFF, 0.21), 1.4)
                context.fill(disc(x, 58, 9), with: .vertical(49, 67, 0xE3D5BC, 0x696268, 0x242128, 0x9A8A79))
                var screw = context
                screw.translateBy(x: x, y: 58)
                screw.rotate(by: .radians(0.65))
                screw.fill(panel(-6, -1.2, 12, 2.4, 0.6), with: .paint(0x120E12))
                screw.fill(panel(-1.2, -6, 2.4, 12, 0.6), with: .paint(0x120E12))
            }
            context.moulding(
                panel(349, 414, 102, 70, 9), .horizontal(349, 451, 0x282328, 0x9B9193, 0x302C31, 0x645A59),
                .paint(0x0A0A10), 4)
        }
        .accessibilityHidden(true)
    }

    private static func spindle(_ context: GraphicsContext, at x: CGFloat) {
        var shaft = context
        shaft.translateBy(x: x, y: 247.5)
        shaft.moulding(disc(0, 0, 95), .paint(0x111116), .paint(0x383138), 6)
        shaft.moulding(disc(0, 0, 71), .metal(-28, -38, 114, 0x52494B, 0x131116, 0x050408), .paint(0x040306), 3)
        shaft.moulding(disc(0, 0, 43), .paint(0x09090D), .paint(0x635A57), 3)
        shaft.moulding(disc(0, 0, 29), .metal(-6, -17, 45, 0xACA29A, 0x373032, 0x070709), .paint(0x1A1418), 2)
        for _ in 0..<6 {
            shaft.rotate(by: .degrees(60))
            shaft.moulding(panel(-5, 26, 10, 12, 3), .paint(0x383336), .paint(0x827A73), 0.7)
        }
        shaft.fill(disc(0, 0, 18), with: .metal(-8, -9, 26, 0xEEE1CE, 0x787174, 0x18161A))
        shaft.fill(disc(0, 0, 7), with: .paint(0x141216))
    }
}

struct DeckWindow: View {
    let open: Double

    var body: some View {
        ZStack {
            SmokedGlass()
            if open > 0 {
                Canvas { context, size in
                    context.scaleBy(x: size.width / 900, y: size.height / 528)
                    context.moulding(
                        panel(13, 9, 874, 508, 31),
                        .sheen(
                            0, 0, 92, 528, (0, 0xFFF0D8, 0.27), (0.29, 0xECEAFA, 0.06),
                            (0.71, 0x170C20, 0.016), (1, 0x2B1826, 0.47)),
                        .paint(0xD1B9A7, 0.64), 3)
                    let edge = 528 * (1.1 - open)
                    context.fill(
                        panel(15, 12, 870, 503, 28),
                        with: .sheen(
                            0, edge - 152, 0, edge + 108, (0, 0xFFFEEB, 0), (0.35, 0xFFEEE8, 0.05),
                            (0.49, 0xFFF0CD, 0.13), (0.53, 0xFFFFF7, 0.09), (1, 0xFFFFFF, 0)))
                    context.fill(
                        panel(26, 3, 848, 22, 11),
                        with: .vertical(3, 25, 0x08070B, 0x928884, 0xD1C2AD, 0x363037, 0x0A070E))
                    context.fill(panel(345, 4, 210, 13, 6), with: .paint(0x0A090D))
                    context.fill(panel(366, 7, 168, 3, 1), with: .paint(0x978E83))
                }
                .opacity(min(1, open))
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct SmokedGlass: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 900, y: size.height / 528)
            let pane = panel(11, 11, 878, 506, 33)
            // A through-hole in the bevel keeps the label and hubs visible.
            var bezel = panel(0, 0, 900, 528, 45)
            bezel.addPath(pane)
            context.fill(
                bezel, with: .vertical(0, 528, 0x0B080F, 0x1E151D, 0x725956, 0xB49786, 0xC8A98C),
                style: FillStyle(eoFill: true))
            context.stroke(panel(4, 4, 892, 520, 41), with: .paint(0x120E15), lineWidth: 5)
            context.stroke(
                panel(8, 8, 884, 512, 37),
                with: .vertical(0, 528, 0x7A6A65, 0x393338, 0x191920, 0x221E24, 0x423338, 0x635556), lineWidth: 4)
            context.stroke(pane, with: .paint(0x18151A), lineWidth: 3)
            for flip in [false, true] {
                var shade = context
                if flip {
                    shade.translateBy(x: 900, y: 528)
                    shade.rotate(by: .degrees(180))
                }
                shade.fill(
                    pane,
                    with: .sheen(
                        0, 9, 0, 88, (0, 0x030207, 0.91), (0.21, 0x080713, 0.52),
                        (0.48, 0x06060C, 0.21), (1, 0x130F1B, 0)))
                shade.fill(
                    pane, with: .sheen(9, 0, 88, 0, (0, 0x03020A, 0.85), (0.27, 0x06040C, 0.38), (1, 0x0A070E, 0)))
            }
            context.fill(
                pane, with: .sheen(0, 0, 0, 528, (0, 0x302333, 0.2), (0.5, 0x1C121D, 0.06), (1, 0x0C0B21, 0.16)))
            context.fill(
                pane, with: .sheen(0, 0, 0, 528, (0, 0xDCE8FF, 0.09), (0.5, 0xFFFDF4, 0), (1, 0xBC98BC, 0.025)))
            context.fill(
                pane,
                with: .sheen(
                    68, 0, 827, 351, (0, 0xE8EDFF, 0.01), (0.172, 0xF9F8FF, 0.02), (0.174, 0xFFFFFA, 0.13),
                    (0.375, 0xF7F3FD, 0.05), (0.376, 0xE8EBFF, 0), (0.39, 0xE9F5FF, 0), (0.391, 0xFFFCEF, 0.04),
                    (0.439, 0xFFFFFF, 0.02), (0.44, 0xFFFFFF, 0), (0.8, 0xD9D7FC, 0), (1, 0xB5C4DE, 0.05)))
            context.fill(
                pane,
                with: .radialGradient(
                    Gradient(colors: [pigment(0xFFE7D4, 0.075), pigment(0xFFF6DB, 0)]),
                    center: CGPoint(x: 245, y: -30), startRadius: 0, endRadius: 264))
            context.stroke(
                pane,
                with: .sheen(
                    0, 8, 0, 528, (0, 0xD5DCEA, 0.42), (0.33, 0xBEC4D2, 0.29),
                    (0.67, 0x746577, 0.31), (1, 0xFFF6ED, 0.47)), lineWidth: 1.7)
            context.stroke(
                panel(15, 15, 870, 498, 29),
                with: .sheen(0, 16, 0, 528, (0, 0x342830, 0.66), (0.5, 0x5D5366, 0.2), (1, 0x1F1B23, 0.67)),
                lineWidth: 3)
            context.fill(
                panel(37, 11, 826, 1.5, 0.7),
                with: .sheen(
                    24, 0, 849, 0, (0, 0xFFF3DA, 0), (0.25, 0xFFFBEA, 0.42),
                    (0.5, 0xFFFFFF, 0.02), (0.75, 0xFFFEF9, 0.43), (1, 0xFFE9C4, 0)))
        }
    }
}

/// The narrow top plane, hinged to the cassette face along the edge at y = 82.
struct CassetteSpine: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 800, y: size.height / 82)
            let shell = panel(2, 1, 796, 81, 12)
            context.clip(to: shell)
            context.fill(
                shell,
                with: .sheen(
                    0, 0, 0, 82, (0, 0x95908C, 1), (0.055, 0x49484B, 1), (0.4, 0x2A292C, 1),
                    (0.48, 0x232225, 1), (0.54, 0x464347, 1), (0.64, 0x3A3739, 1), (0.92, 0x242226, 1),
                    (1, 0x747075, 1)))
            context.fill(
                shell,
                with: .sheen(
                    0, 0, 800, 0, (0, 0x0A0A0D, 0.7), (0.14, 0xE5D6BD, 0.17), (0.28, 0xFFF7D5, 0.1),
                    (0.5, 0x221623, 0.08), (0.83, 0x060612, 0.29), (1, 0x100C17, 0.7)))
            context.fill(Self.grain.light, with: .paint(0xFFEAC6, 0.16))
            context.fill(Self.grain.dark, with: .paint(0x100917, 0.34))

            // The two halves meet in a fine stepped seam.
            context.fill(panel(0, 37, 800, 3), with: .paint(0xB9B4AC, 0.36))
            context.fill(panel(0, 40, 800, 4), with: .paint(0x0A0A0C))
            context.fill(panel(0, 44, 800, 1.65), with: .paint(0xE4D4BD, 0.45))
            Self.end(context)
            var right = context
            right.translateBy(x: 800, y: 0)
            right.scaleBy(x: -1, y: 1)
            Self.end(right)
            context.moulding(
                panel(325, 16, 150, 50, 8), .vertical(14, 64, 0x0D0B10, 0x282529, 0x19181B),
                .paint(0xB5A599, 0.34), 1.4)
            context.fill(panel(336, 24, 128, 34, 3), with: .paint(0x0C0B0E))
            let ridge = GraphicsContext.Shading.vertical(28, 53, 0x161318, 0x6D6865, 0x19181B)
            for i in 0..<16 {
                context.fill(panel(342 + 7.5 * CGFloat(i), 29, 3, 24, 1), with: ridge)
            }
            context.fill(
                panel(8, 77, 784, 3, 1),
                with: .sheen(
                    8, 0, 792, 0, (0, 0xFFF3D9, 0.23), (0.33, 0xEAE1D8, 0.67),
                    (0.67, 0xFBE5BC, 0.21), (1, 0xE2E0D5, 0.38)))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private static func end(_ context: GraphicsContext) {
        // Break-out record tab and smaller tape-type detection hole.
        context.moulding(panel(35, 8, 83, 66, 5), .paint(0x131215), .paint(0xBEB5A7, 0.67), 2.1)
        context.moulding(panel(39, 11, 75, 58, 4), .vertical(11, 68, 0x020204, 0x09090B, 0x18161B), .paint(0x040407), 2)
        context.moulding(
            panel(46, 22, 61, 37, 3), .vertical(22, 59, 0x817B72, 0x454349, 0x2B292E, 0x101017), .paint(0x070608), 2)
        for i in 0..<7 {
            context.moulding(
                panel(52 + CGFloat(i) * 7.6, 28, 3.6, 23, 1.3), .paint(0x121116), .paint(0xCCC0AA, 0.4), 0.8)
        }
        context.moulding(panel(129, 14, 32, 53, 3), .paint(0x0A090C), .paint(0x948A80, 0.45), 2)
        context.fill(panel(133, 23, 24, 34, 2), with: .vertical(23, 57, 0x222025, 0x100D12, 0x665E55))
        for i in 0..<14 {
            let x = CGFloat(185 + i * 6)
            context.moulding(panel(x, 7, 2.5, 27, 1), .paint(0x161417), .paint(0xFFEDDC, 0.16), 0.7)
            context.moulding(panel(x, 50, 2.5, 25, 1), .paint(0x18151A), .paint(0xFFEDDC, 0.14), 0.8)
        }
        context.fill(panel(4, 6, 8, 71, 3), with: .paint(0x171418))
    }

    // The texture stays fixed to the plastic as the cassette moves.
    private static let grain: (light: Path, dark: Path) = {
        var seed: UInt32 = 234
        func next() -> CGFloat {
            seed = (seed &* 1_664_525) &+ 1_013_904_223
            return CGFloat(seed) / CGFloat(UInt32.max)
        }
        var light = Path()
        var dark = Path()
        for i in 0..<1_250 {
            let fleck = CGRect(x: 800 * next(), y: 82 * next(), width: 0.6 + next() * 2.7, height: 0.4 + next() * 1.45)
            if i.isMultiple(of: 2) {
                dark.addRect(fleck)
            } else {
                light.addRect(fleck)
            }
        }
        return (light, dark)
    }()
}

private func panel(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat = 0) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
}

private func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
}

private func pigment(_ rgb: UInt32, _ opacity: Double = 1) -> Color {
    Color(
        red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
        blue: Double(rgb & 255) / 255, opacity: opacity)
}

extension GraphicsContext {
    fileprivate func moulding(_ path: Path, _ base: Shading, _ border: Shading, _ width: CGFloat) {
        fill(path, with: base)
        stroke(path, with: border, lineWidth: width)
    }
}

extension GraphicsContext.Shading {
    fileprivate static func paint(_ rgb: UInt32, _ opacity: Double = 1) -> Self {
        .color(pigment(rgb, opacity))
    }

    fileprivate static func vertical(_ top: CGFloat, _ bottom: CGFloat, _ colors: UInt32...) -> Self {
        .linearGradient(
            Gradient(colors: colors.map { pigment($0) }),
            startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom))
    }

    fileprivate static func horizontal(_ left: CGFloat, _ right: CGFloat, _ colors: UInt32...) -> Self {
        .linearGradient(
            Gradient(colors: colors.map { pigment($0) }),
            startPoint: CGPoint(x: left, y: 0), endPoint: CGPoint(x: right, y: 0))
    }

    fileprivate static func metal(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ colors: UInt32...) -> Self {
        .radialGradient(
            Gradient(colors: colors.map { pigment($0) }),
            center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius)
    }

    fileprivate static func sheen(
        _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ stops: (CGFloat, UInt32, Double)...
    ) -> Self {
        let gradient = Gradient(stops: stops.map { .init(color: pigment($0.1, $0.2), location: $0.0) })
        return .linearGradient(gradient, startPoint: CGPoint(x: x0, y: y0), endPoint: CGPoint(x: x1, y: y1))
    }
}
