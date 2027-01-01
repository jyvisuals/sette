import SwiftUI

struct MechanicalKeys: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let safeArea: CGFloat
    var settings: () -> Void
    var eject: () -> Void
    var changing = false
    @State private var rewind = 0.0
    @State private var forward = 0.0
    @State private var clicks = 0

    var body: some View {
        let deck = model.deck
        GeometryReader { geometry in
            let width = (geometry.size.width - 14) / 5.12
            HStack(alignment: .bottom, spacing: 3.5) {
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
        }
        .frame(height: 57 + max(0, safeArea - 5))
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
            icon().frame(width: width, height: 50)
        }
        .buttonStyle(KeyStyle(center: center, latched: center && model.deck.playing && !changing, extra: max(0, safeArea - 5)))
        .accessibilityLabel(title)
        .accessibilityIdentifier(center ? "transport.play" : "transport." + title)
    }
}

private struct KeyStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    let center: Bool
    let latched: Bool
    let extra: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || latched
        let inset: CGFloat = down ? 5.5 : 0
        let lip: CGFloat = down ? 2 : 7.5
        let face = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        return configuration.label
            .foregroundStyle(center ? Color.keyInk : Color(hex: "#FFF0D4"))
            .padding(.bottom, extra)
            .background {
                ZStack {
                    if center {
                        face.fill(
                            LinearGradient(
                                colors: [Color(hex: "#FFF1D3"), Color(hex: "#EAD0A5"), Color(hex: "#FDE5B9")],
                                startPoint: .top, endPoint: .bottom))
                    } else {
                        face.fill(
                            LinearGradient(
                                colors: [
                                    .white.opacity(0.18), .white.opacity(0.088), .white.opacity(0.105),
                                    .white.opacity(0.12),
                                ],
                                startPoint: .top, endPoint: .bottom))
                    }
                    Canvas { context, size in
                        for line in stride(from: 1.0, through: size.height, by: 1.35) {
                            let stripe = Path(CGRect(x: 0, y: line, width: size.width, height: 0.32))
                            context.fill(stripe, with: .color(.white.opacity(center ? 0.09 : 0.045)))
                        }
                    }.clipShape(face)
                    face.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.43), .white.opacity(0.08), .white.opacity(0.23)],
                            startPoint: .top, endPoint: .bottom), lineWidth: 0.85)
                }
            }
            .padding(.bottom, lip)
            .background(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        LinearGradient(
                            colors: center
                                ? [Color(hex: "#FFF0CB"), Color(hex: "#B18553")]
                                : [Color.white.opacity(0.25), Color.black.opacity(0.13), Color.black.opacity(0.49)],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .frame(height: lip + 0.4)
            }
            .shadow(color: Color.black.opacity(down ? 0.14 : 0.28), radius: down ? 0.7 : 1.8, y: 1.3)
            .padding(.top, inset)
            .contentShape(Rectangle())
            .animation(reduce ? nil : .easeOut(duration: configuration.isPressed ? 0.055 : 0.13), value: down)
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
