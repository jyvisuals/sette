import SwiftUI

/// The body of a shoebox tape recorder: grained black plastic with a strip of chrome along the top.
struct ShoeboxBody: View {
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color(hex: "#3B373C"), Color(hex: "#29262B"), Color(hex: "#232025")],
                startPoint: .top, endPoint: .bottom)
            Image(uiImage: Self.leather).resizable(resizingMode: .tile)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.72), .init(color: .black.opacity(0.34), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.white, Color(hex: "#D8D3CA"), Color(hex: "#A39C92")], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 5)
                Color.black.opacity(0.55).frame(height: 1.5)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 9, y: -4)
        .accessibilityHidden(true)
    }

    /// Drawn once. Pebbles that cross an edge come back in on the other side, so the tiles join up.
    private static let leather: UIImage = {
        let side: CGFloat = 220
        var seed: UInt32 = 33
        func next() -> CGFloat {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return CGFloat(seed) / CGFloat(UInt32.max)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
            let g = renderer.cgContext
            for _ in 0..<2600 {
                let center = CGPoint(x: next() * side, y: next() * side)
                let radius = 0.4 + next() * 1.1
                let turn = next() * 3
                let light = next() < 0.5
                let depth = next()
                g.setFillColor(
                    light
                        ? UIColor(red: 1, green: 0.96, blue: 0.92, alpha: depth * 0.085).cgColor
                        : UIColor(white: 0, alpha: depth * 0.28).cgColor)
                for dx in [-side, 0, side] {
                    for dy in [-side, 0, side] {
                        let spot = CGPoint(x: center.x + dx, y: center.y + dy)
                        guard spot.x > -3, spot.x < side + 3, spot.y > -3, spot.y < side + 3 else { continue }
                        g.saveGState()
                        g.translateBy(x: spot.x, y: spot.y)
                        g.rotate(by: turn)
                        g.fillEllipse(
                            in: CGRect(x: -radius * 1.5, y: -radius * 0.8, width: radius * 3, height: radius * 1.6))
                        g.restoreGState()
                    }
                }
            }
        }
    }()
}

/// Rows of holes punched in a dark plate.
struct SpeakerGrille: View {
    var body: some View {
        let plate = RoundedRectangle(cornerRadius: 7)
        Canvas { context, size in
            let gap: CGFloat = 6
            let columns = max(1, Int((size.width - 16) / gap))
            let rows = max(1, Int((size.height - 10) / gap))
            let left = (size.width - CGFloat(columns - 1) * gap) / 2
            let top = (size.height - CGFloat(rows - 1) * gap) / 2
            var rims = Path()
            var holes = Path()
            for column in 0..<columns {
                for row in 0..<rows {
                    let x = left + CGFloat(column) * gap
                    let y = top + CGFloat(row) * gap
                    rims.addEllipse(in: CGRect(x: x - 2.1, y: y - 1.4, width: 4.2, height: 4.2))
                    holes.addEllipse(in: CGRect(x: x - 1.9, y: y - 1.9, width: 3.8, height: 3.8))
                }
            }
            context.fill(rims, with: .color(.white.opacity(0.17)))
            context.fill(holes, with: .color(.black))
        }
        .background(Color(hex: "#0B0A0C"), in: plate)
        .overlay {
            plate.fill(
                LinearGradient(colors: [.white.opacity(0.13), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { plate.strokeBorder(.white.opacity(0.2), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// The red light is on while the tape runs, and pulses while it loads.
struct RunningLamp: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let lit: Bool
    var loading = false
    var body: some View {
        ZStack {
            bulb(lit)
            if loading && !reduced {
                bulb(true).phaseAnimator([0.0, 1.0]) { light, level in
                    light.opacity(level)
                } animation: { _ in
                    .easeInOut(duration: 0.55)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func bulb(_ lit: Bool) -> some View {
        Circle()
            .fill(Color(hex: lit ? "#FF4B37" : "#4A1715"))
            .frame(width: 9, height: 9)
            .padding(2).background(Color(hex: "#0A090B"), in: Circle())
            .padding(1).background(.white.opacity(0.2), in: Circle())
            .shadow(color: Color(hex: "#FF4632").opacity(lit ? 0.8 : 0), radius: 6)
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: lit)
    }
}

/// The small black key beside the speaker.
struct PanelKey: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label
            .foregroundStyle(Color(hex: "#F7EEDD"))
            .frame(width: 46, height: 40)
            .background {
                shape.fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(hex: "#353137"), location: 0), .init(color: Color(hex: "#1B181D"), location: 0.13),
                            .init(color: Color(hex: "#131115"), location: 0.76), .init(color: Color(hex: "#09080A"), location: 1),
                        ], startPoint: .top, endPoint: .bottom))
                shape.fill(.black.opacity(configuration.isPressed ? 0.4 : 0))
            }
            .overlay { shape.inset(by: -0.5).stroke(.black, lineWidth: 1) }
            .overlay { shape.inset(by: -1.5).stroke(.white.opacity(0.17), lineWidth: 1) }
            .frame(width: 50, height: 46).contentShape(Rectangle())
    }
}

/// The loaded tape as a solid box that can turn over. It stands upright, with the notes on its back.
struct TurningTape<Back: View>: View {
    let tape: LoadedTape
    let playing: Bool
    /// 0 shows the front, 180 and -180 the back. A tape pushed to the left turns below zero.
    let angle: Double
    /// Height of the upright tape.
    let height: CGFloat
    @ViewBuilder let back: () -> Back

    var body: some View {
        let width = height * 505 / 800
        let box = TapeBox(size: CGSize(width: width, height: height))
        let shell = TapeStyle.shell(tape.show)
        ZStack(alignment: .topLeading) {
            CassetteFace(
                image: tape.image, title: tape.episode.displayTitle, tint: tape.show.tint, progress: tape.progress,
                playing: playing, speed: tape.show.speed, duration: tape.episode.duration,
                showName: tape.show.title, shell: shell, hand: TapeStyle.hand(tape.show), fill: tape.fill
            )
            .frame(width: height, height: width)
            .rotationEffect(.degrees(90))
            .frame(width: width, height: height)
            .modifier(TurnedSide(side: .front, box: box, angle: angle))
            .allowsHitTesting(false)
            TapeEdge(shell: shell)
                .frame(width: height, height: box.depth)
                .rotationEffect(.degrees(-90))
                .frame(width: box.depth, height: height)
                .modifier(TurnedSide(side: .edge, box: box, angle: angle))
                .allowsHitTesting(false)
            back()
                .frame(width: width, height: height)
                .modifier(TurnedSide(side: .back, box: box, angle: angle))
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

/// Where each side of the turning tape sits. The box spins around its own middle.
struct TapeBox {
    enum Side { case front, edge, back }
    let size: CGSize
    var depth: CGFloat { size.height * 82 / 800 }

    /// A side is only drawn while it faces the listener.
    static func shows(_ side: Side, at angle: Double) -> Bool {
        let turn = abs(angle).truncatingRemainder(dividingBy: 360)
        return switch side {
        case .front: turn < 90 || turn >= 270
        case .back: turn >= 90 && turn < 270
        case .edge: turn.truncatingRemainder(dividingBy: 180) > 0.5 && turn.truncatingRemainder(dividingBy: 180) < 179.5
        }
    }

    func projection(_ side: Side, at angle: Double) -> ProjectionTransform {
        let half = depth / 2
        var transform: CATransform3D
        switch side {
        case .front:
            transform = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, half)
        case .back:
            transform = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, half)
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(.pi, 0, 1, 0))
        case .edge:
            // The edge that comes around depends on which way it turns.
            let left = sin(angle * .pi / 180) >= 0
            transform = CATransform3DMakeTranslation(-half, -size.height / 2, size.width / 2)
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(left ? -.pi / 2 : .pi / 2, 0, 1, 0))
        }
        transform = CATransform3DConcat(transform, CATransform3DMakeRotation(angle * .pi / 180, 0, 1, 0))
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, 0, -half))
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / max(1, size.height * 4.5)
        transform = CATransform3DConcat(transform, perspective)
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
        return ProjectionTransform(transform)
    }
}

private struct TurnedSide: ViewModifier, Animatable {
    let side: TapeBox.Side
    let box: TapeBox
    var angle: Double

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content
            .projectionEffect(box.projection(side, at: angle))
            .opacity(TapeBox.shows(side, at: angle) ? 1 : 0)
    }
}
