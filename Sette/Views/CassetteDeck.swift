import SwiftUI

struct LoadedTape {
    let episode: Episode
    let show: Podcast
    let image: UIImage?
    let progress: Double
}

struct DoorCycle {
    let change: TapeMotion.Change
    let outgoing: LoadedTape?
    let start = Date.now
}

struct CassetteDeck: View {
    let tape: LoadedTape
    let cycle: DoorCycle?
    let playing: Bool
    let landscape: Bool

    var body: some View {
        GeometryReader { proxy in
            DeckBay().shadow(color: .black.opacity(0.43), radius: 12, y: 8)
            TimelineView(.animation(paused: cycle == nil)) { clock in
                let frame =
                    cycle.map {
                        TapeMotion.frame(
                            $0.change, at: clock.date.timeIntervalSince($0.start) / $0.change.duration,
                            landscape: landscape)
                    } ?? TapeMotion()
                let hinge = TapeHinge(size: proxy.size, motion: frame, landscape: landscape)
                door(hinge, showing: frame.outgoing ? cycle?.outgoing ?? tape : tape)
            }
        }
        .aspectRatio(900 / 528, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func door(_ hinge: TapeHinge, showing item: LoadedTape) -> some View {
        let motion = hinge.motion
        let height = hinge.cassetteWidth * 505 / 800
        let bottom = hinge.size.height - hinge.top - 13 * hinge.scale
        return ZStack(alignment: .topLeading) {
            CassetteFace(
                image: item.image, title: item.episode.displayTitle, tint: item.show.tint, progress: item.progress,
                playing: playing && cycle == nil, speed: item.show.speed, duration: item.episode.duration,
                showName: item.show.title
            )
            .frame(width: hinge.cassetteWidth, height: height)
            .frame(height: min(height, bottom), alignment: .top)
            .clipped()
            .shadow(color: .black.opacity(0.7 * motion.open), radius: 6, y: 5)
            .projectionEffect(hinge.projection(.face))

            if motion.open > 0 {
                CassetteSpine()
                    .frame(width: hinge.cassetteWidth, height: hinge.spineDepth)
                    .opacity(min(1, motion.open * 3))
                    .projectionEffect(hinge.projection(.spine))
            }
            DeckWindow(open: motion.open)
                .frame(width: hinge.size.width, height: hinge.size.height)
                .projectionEffect(hinge.projection(.window))
        }
    }
}

/// The counter stays attached to the case while the clear door moves.
struct MinuteCounter: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let remaining: Double?
    var stacked = false

    private var reading: String {
        guard let remaining, remaining.isFinite else { return "––" }
        return String(format: "%02d", Int(min(99999, ceil(max(0, remaining) / 60))))
    }

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            HStack(spacing: 1.2) {
                let wheels = Array(reading)
                ForEach(wheels.indices, id: \.self) { index in
                    Text(String(wheels[index]))
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(hex: "#F8E9CD"))
                        .contentTransition(.numericText(countsDown: true))
                        .frame(width: 14, height: 21)
                        .background(
                            LinearGradient(
                                colors: [.black, Color(hex: "#534C47"), Color(hex: "#28242A"), .black],
                                startPoint: .top, endPoint: .bottom)
                        )
                        .overlay { Color.black.opacity(0.35).frame(height: 0.65) }
                        .clipped()
                }
            }
            .padding(3)
            .background(.black, in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(
                        LinearGradient(
                            colors: [.black.opacity(0.72), .white.opacity(0.38)],
                            startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .animation(reduce ? nil : .easeInOut(duration: 0.21), value: reading)
            Text("min left").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.paper.opacity(0.82))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(remaining == nil ? "Duration unknown" : "\(reading) minutes left")
    }
}

struct DeckChassis: View {
    var body: some View {
        Canvas { context, size in
            let area = CGRect(origin: .zero, size: size)
            context.fill(
                Path(area),
                with: .linearGradient(
                    Gradient(colors: [
                        Color(hex: "#453F3D"), Color(hex: "#252328"),
                        Color(hex: "#16151A"), Color(hex: "#2A272C"),
                    ]),
                    startPoint: CGPoint(x: 0, y: -size.height * 0.08),
                    endPoint: CGPoint(x: size.width * 0.25, y: size.height * 1.1)))
            for x in stride(from: 0, to: size.width, by: 2.3 as CGFloat) {
                context.fill(
                    Path(CGRect(x: x, y: 0, width: 0.8, height: size.height)), with: .color(.black.opacity(0.075)))
            }
            for x in [size.width * 0.065, size.width * 0.935] {
                for i in -14...14 {
                    let y = size.height * (0.5 + CGFloat(i) * 0.0205)
                    let rect = CGRect(x: x - size.width * 0.016, y: y, width: size.width * 0.032, height: 3)
                    context.fill(
                        Path(roundedRect: rect.offsetBy(dx: 0, dy: 1), cornerRadius: 1),
                        with: .color(.white.opacity(0.2)))
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.black.opacity(0.82)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
