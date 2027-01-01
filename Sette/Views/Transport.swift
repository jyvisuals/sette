import SwiftUI

struct MechanicalKeys: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let height: CGFloat
    var settings: () -> Void
    var eject: () -> Void
    var changing = false
    @State private var rewind = 0.0
    @State private var forward = 0.0
    @State private var clicks = 0

    /// Small phones get shorter keys, so the tape keeps its size.
    static func height(in screen: CGFloat) -> CGFloat { screen < 700 ? 68 : 92 }

    var body: some View {
        let deck = model.deck
        GeometryReader { geometry in
            let width = max(1, (geometry.size.width - 6 - 12) / 5.12)
            HStack(alignment: .top, spacing: 3) {
                key("Playback settings", width: width, action: settings) {
                    SliderMark()
                }
                key("Back 15 seconds", width: width) {
                    deck.skip(-15)
                    withAnimation(reduceMotion ? nil : Motion.change) { rewind -= 60 }
                } icon: {
                    SkipMark(ahead: false, rotation: rewind)
                }
                key(deck.playing ? "Pause" : "Play", width: width * 1.12, center: true, action: deck.toggle) {
                    Image(systemName: deck.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .contentTransition(.identity)
                        .offset(x: deck.playing ? 0 : 1)
                }
                key("Forward 30 seconds", width: width) {
                    deck.skip(30)
                    withAnimation(reduceMotion ? nil : Motion.change) { forward += 120 }
                } icon: {
                    SkipMark(ahead: true, rotation: forward)
                }
                key("Eject to Feed", width: width, action: eject) {
                    Image(systemName: "eject.fill").font(.system(size: 18, weight: .bold))
                }
                .accessibilityHint("Keeps the current episode and playback state.")
            }
            .padding(.horizontal, 3).padding(.top, 3)
        }
        .frame(height: height)
        .background {
            let slot = UnevenRoundedRectangle(
                topLeadingRadius: 5, bottomLeadingRadius: 9, bottomTrailingRadius: 9, topTrailingRadius: 5)
            slot.fill(Color(hex: "#060507"))
            slot.inset(by: -1).stroke(.white.opacity(0.17), lineWidth: 1)
        }
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.55), trigger: clicks)
    }

    private func key<Label: View>(
        _ title: String, width: CGFloat, center: Bool = false,
        action: @escaping () -> Void, @ViewBuilder icon: () -> Label
    ) -> some View {
        Button {
            clicks += 1
            action()
        } label: {
            icon()
        }
        .buttonStyle(
            KeyStyle(
                size: CGSize(width: width, height: height - 4), center: center,
                latched: center && model.deck.playing && !changing))
        .accessibilityLabel(title)
        .accessibilityIdentifier(center ? "transport.play" : "transport." + title)
    }
}

/// A long key seen from above and in front. Pressing it tips the top away, so less of the ridged front shows.
private struct KeyStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    let size: CGSize
    let center: Bool
    let latched: Bool

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || latched
        let front = size.height * (down ? 0.2 : 0.335)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 4, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 4)
        return VStack(spacing: 0) {
            configuration.label
                .foregroundStyle(center ? Color.keyInk : Color(hex: "#F7EEDD"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { top(down: down) }
            ridges.frame(height: front)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(Rectangle())
        .animation(reduce ? nil : .easeOut(duration: configuration.isPressed ? 0.055 : 0.13), value: down)
    }

    private func top(down: Bool) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(
                stops: center
                    ? [
                        .init(color: Color(hex: "#FFF8E6"), location: 0), .init(color: Color(hex: "#FBE8C5"), location: 0.12),
                        .init(color: Color(hex: "#EBD3A9"), location: 0.95), .init(color: Color(hex: "#9C7746"), location: 1),
                    ]
                    : [
                        .init(color: Color(hex: "#5B555C"), location: 0), .init(color: Color(hex: "#37323A"), location: 0.12),
                        .init(color: Color(hex: "#2C2830"), location: 0.95), .init(color: Color(hex: "#1A171C"), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            // The lip of the slot shades a key that is down.
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 12).opacity(down ? 1 : 0)
            Color.black.opacity(down ? 0.08 : 0)
        }
    }

    private var ridges: some View {
        ZStack {
            LinearGradient(
                stops: center
                    ? [
                        .init(color: Color(hex: "#FFF6E0"), location: 0), .init(color: Color(hex: "#E3C693"), location: 0.22),
                        .init(color: Color(hex: "#B18553"), location: 0.85), .init(color: Color(hex: "#6F4F2B"), location: 1),
                    ]
                    : [
                        .init(color: Color(hex: "#FBF7EF"), location: 0), .init(color: Color(hex: "#D3CDC3"), location: 0.22),
                        .init(color: Color(hex: "#9D968C"), location: 0.85), .init(color: Color(hex: "#5E5850"), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                var lines = Path()
                for x in stride(from: 2.0, to: size.width, by: 4) {
                    lines.addRect(CGRect(x: x, y: 2, width: 1, height: size.height))
                }
                context.fill(lines, with: .color(.black.opacity(0.27)))
            }
        }
    }
}

private struct SliderMark: View {
    var body: some View {
        VStack(spacing: 6) {
            ForEach([-4.0, 4.0], id: \.self) { x in
                ZStack {
                    Capsule().frame(width: 19, height: 1.7)
                    RoundedRectangle(cornerRadius: 1.15).frame(width: 4, height: 6.7).offset(x: x)
                }
            }
        }
    }
}

private struct SkipMark: View {
    let ahead: Bool
    let rotation: Double
    var body: some View {
        ZStack {
            Canvas { context, _ in
                var p = Path()
                p.addArc(
                    center: CGPoint(x: 16, y: 16), radius: 14.1, startAngle: .degrees(180),
                    endAngle: .degrees(-133), clockwise: true)
                let end = CGPoint(x: 6.38, y: 5.69)
                p.move(to: CGPoint(x: 6.38, y: 1.75))
                p.addLine(to: end)
                p.addLine(to: CGPoint(x: 10.45, y: 5.69))
                context.stroke(
                    p, with: .foreground, style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round))
            }.scaleEffect(x: ahead ? -1 : 1, y: 1)
            ZStack {
                ForEach(0..<6) { n in
                    Capsule().frame(width: 1.75, height: 2.4).offset(y: -10.85)
                        .rotationEffect(.degrees(Double(n * 60)))
                }
            }.opacity(0.57).rotationEffect(.degrees(rotation))
            Text(ahead ? "30" : "15").font(.system(size: 12.5, weight: .heavy, design: .rounded))
        }
        .frame(width: 32, height: 32)
    }
}

struct MiniPlayer: View {
    @Environment(Session.self) private var model
    var body: some View {
        let deck = model.deck
        if let show = deck.show, let episode = deck.episode {
            HStack(spacing: 9) {
                Button {
                    model.playerPath = []
                    model.playerVisible = true
                } label: {
                    HStack(spacing: 9) {
                        TapeReel(fill: 1 - episode.fraction, playing: deck.playing && !deck.waiting)
                        VStack(alignment: .leading, spacing: 7) {
                            Text(episode.displayTitle).font(.subheadline.bold()).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            GeometryReader { geo in
                                Capsule().fill(Color.white.opacity(0.2))
                                Capsule().fill(show.tint).frame(width: geo.size.width * episode.fraction)
                            }.frame(height: 4)
                        }
                        TapeReel(fill: episode.fraction, playing: deck.playing && !deck.waiting)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open player, \(show.title), \(episode.displayTitle)")
                .accessibilityValue("\(Int(episode.fraction * 100)) percent played")
                .accessibilityIdentifier("mini.open")
                Button(action: deck.toggle) {
                    Image(systemName: deck.playing ? "pause.fill" : "play.fill")
                        .font(.headline.weight(.bold)).foregroundStyle(Color.keyInk)
                        .frame(width: 44, height: 44).background(Color.tapeYellow, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(deck.playing ? "Pause" : "Play")
                .accessibilityIdentifier("mini.toggle")
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color(hex: "#15111A"), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.12)) }
            .padding(.horizontal, 10).padding(.bottom, 8).padding(.top, 4)
        }
    }
}
