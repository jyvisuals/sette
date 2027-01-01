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
            let width = max(1, (geometry.size.width - 6 - 12) / 5)
            HStack(alignment: .top, spacing: 3) {
                key("Playback settings", width: width, sound: .toggle, action: settings) {
                    SliderMark()
                }
                key("Back 15 seconds", width: width, sound: .rewind) {
                    deck.skip(-15)
                    withAnimation(reduceMotion ? nil : Motion.change) { rewind -= 60 }
                } icon: {
                    SkipMark(ahead: false, rotation: rewind)
                }
                key(
                    deck.playing ? "Pause" : "Play", width: width, center: true, sound: deck.playing ? .pause : .play,
                    action: deck.toggle
                ) {
                    Image(systemName: deck.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .contentTransition(.identity)
                        .offset(x: deck.playing ? 0 : 1)
                }
                key("Forward 30 seconds", width: width, sound: .forward) {
                    deck.skip(30)
                    withAnimation(reduceMotion ? nil : Motion.change) { forward += 120 }
                } icon: {
                    SkipMark(ahead: true, rotation: forward)
                }
                key("Eject to Feed", width: width, sound: nil, action: eject) {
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
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.55), trigger: clicks) { _, _ in DeckFeel.enabled }
    }

    private func key<Label: View>(
        _ title: String, width: CGFloat, center: Bool = false, sound: DeckSounds.Cue?,
        action: @escaping () -> Void, @ViewBuilder icon: () -> Label
    ) -> some View {
        Button {
            clicks += 1
            if let sound { DeckSounds.shared.play(sound) }
            action()
        } label: {
            icon()
        }
        .buttonStyle(
            KeyStyle(
                size: CGSize(width: width, height: height - 4),
                latched: center && model.deck.playing && !changing)
        )
        .accessibilityLabel(title)
        .accessibilityIdentifier(center ? "transport.play" : "transport." + title)
    }
}

/// A long key seen from above and in front. Pressing it tips the top away, so less of the ridged front shows.
private struct KeyStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    let size: CGSize
    let latched: Bool

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || latched
        let front = size.height * (down ? 0.2 : 0.335)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 4, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 4)
        return VStack(spacing: 0) {
            configuration.label
                .foregroundStyle(Color(hex: "#F7EEDD"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { top(down: down) }
            ridges(down: down).frame(height: front)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(down ? 0.1 : 0.16), lineWidth: 1) }
        .contentShape(Rectangle())
        .animation(reduce ? nil : .easeOut(duration: configuration.isPressed ? 0.055 : 0.13), value: down)
    }

    private func shades(_ stops: [(String, CGFloat)]) -> LinearGradient {
        LinearGradient(
            stops: stops.map { .init(color: Color(hex: $0.0), location: $0.1) }, startPoint: .top, endPoint: .bottom)
    }

    private func top(down: Bool) -> some View {
        ZStack {
            shades([("#353137", 0), ("#1B181D", 0.13), ("#131115", 0.94), ("#09080A", 1)])
            // The lip of the slot shades a key that is down.
            shades([("#070608", 0), ("#121014", 0.15), ("#17141A", 0.95), ("#060507", 1)]).opacity(down ? 1 : 0)
        }
    }

    private func ridges(down: Bool) -> some View {
        ZStack {
            shades([("#7D776E", 0), ("#57524B", 0.2), ("#2C2824", 0.84), ("#151311", 1)])
            Canvas { context, size in
                var lines = Path()
                for x in stride(from: 2.0, to: size.width, by: 4) {
                    lines.addRect(CGRect(x: x, y: 2, width: 1, height: size.height))
                }
                context.fill(lines, with: .color(.black.opacity(0.3)))
            }
            Color.black.opacity(down ? 0.2 : 0)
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
    @State private var clicks = 0
    static let tapeWidth: CGFloat = 70

    var body: some View {
        let deck = model.deck
        if let show = deck.show, let episode = deck.episode {
            HStack(spacing: 10) {
                Button {
                    model.playerPath = []
                    model.playerVisible = true
                } label: {
                    HStack(spacing: 11) {
                        window(show, episode)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(show.title)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(show.tint.blended(with: .white, amount: 0.54))
                                .lineLimit(1)
                            Text(episode.displayTitle).font(.subheadline.bold()).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.14))
                                Capsule().fill(show.tint).frame(width: geo.size.width * episode.fraction)
                            }
                            .frame(height: 3).padding(.top, 4)
                        }
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open player, \(show.title), \(episode.displayTitle)")
                .accessibilityValue("\(Int(episode.fraction * 100)) percent played")
                .accessibilityIdentifier("mini.open")
                Button {
                    clicks += 1
                    DeckSounds.shared.play(deck.playing ? .pause : .play)
                    deck.toggle()
                } label: {
                    Image(systemName: deck.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .offset(x: deck.playing ? 0 : 1)
                }
                .buttonStyle(KeyStyle(size: CGSize(width: 49, height: 46), latched: deck.playing))
                .padding(3)
                .background(Color(hex: "#080709"), in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.18)) }
                .sensoryFeedback(.impact(weight: .light), trigger: clicks) { _, _ in DeckFeel.enabled }
                .accessibilityLabel(deck.playing ? "Pause" : "Play")
                .accessibilityIdentifier("mini.toggle")
            }
            .padding(6)
            .background {
                RoundedRectangle(cornerRadius: 13)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#353239"), Color(hex: "#19171D")],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.29), .white.opacity(0.06)],
                                    startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
            }
            .padding(.horizontal, 10).padding(.bottom, 6).padding(.top, 4)
        }
    }

    private func window(_ show: Podcast, _ episode: Episode) -> some View {
        HorizontalCase(show: show, episode: episode, width: Self.tapeWidth)
            .opacity(model.returning != nil && model.stowedID == episode.id ? 0 : 1)
            .anchorPreference(key: CaseTargets.self, value: .bounds) { bounds in
                model.returning == nil ? .init() : .init(mini: bounds)
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(.black, in: RoundedRectangle(cornerRadius: 6))
            .overlay { DeckWindow(open: 0) }
            .accessibilityHidden(true)
    }
}
