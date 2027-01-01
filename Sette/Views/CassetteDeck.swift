import SwiftUI

struct LoadedTape {
    let episode: Episode
    let show: Podcast
    let image: UIImage?
    let progress: Double
    var fill: Double?
}

enum TapeTransition: String, CaseIterable {
    static let key = "tapeTransition"
    case drawer = "Tape drawer"
    case turn = "Flip changer"
    case pair = "Twin decks"
    case classic = "Original"
}

struct DoorCycle {
    let change: TapeMotion.Change
    let outgoing: LoadedTape?
    var style: TapeTransition = .classic
    var direction = 1
    var source: CasePickup?
    let start = Date.now

    var duration: Double {
        if source != nil { return CaseTransfer.duration }
        return change.duration
    }
}

struct CassetteDeck: View {
    let tape: LoadedTape
    let cycle: DoorCycle?
    let playing: Bool
    var empty = false
    var pickup: TapeHinge.Pickup?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // Keep one face and reel clock alive when the transfer finishes.
            // The case timeline already supplies frames during a pickup.
            TimelineView(.animation(paused: pickup != nil || cycle == nil)) { clock in
                let t = cycle.map { min(1, max(0, clock.date.timeIntervalSince($0.start) / $0.duration)) } ?? 1
                if let cycle, pickup == nil, cycle.change != .eject, cycle.style != .classic {
                    Changer(tape: tape, cycle: cycle, time: t, size: size)
                } else {
                    let frame = pickup?.scene.motion ?? cycle.map { TapeMotion.frame($0.change, at: t) } ?? TapeMotion()
                    let hinge = TapeHinge(size: size, motion: frame)
                    bay
                    if !empty {
                        door(hinge, showing: frame.outgoing ? cycle?.outgoing ?? tape : tape, pickup: pickup)
                    }
                }
            }
        }
        .aspectRatio(900 / 528, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var bay: some View { DeckBay().shadow(color: .black.opacity(0.43), radius: 12, x: 8) }

    private func door(_ hinge: TapeHinge, showing item: LoadedTape, pickup: TapeHinge.Pickup? = nil) -> some View {
        let motion = hinge.motion
        let height = hinge.cassetteWidth * 505 / 800
        let shell = TapeStyle.shell(item.show)
        let bottom = hinge.size.height - hinge.top - 13 * hinge.scale
        return ZStack(alignment: .topLeading) {
            CassetteFace(
                image: item.image, title: item.episode.displayTitle, tint: item.show.tint, progress: item.progress,
                playing: playing && cycle == nil, speed: item.show.speed, duration: item.episode.duration,
                showName: item.show.title, shell: shell, hand: TapeStyle.hand(item.show), fill: item.fill,
                stripOpacity: pickup?.scene.reveal ?? 1
            )
            .frame(width: hinge.cassetteWidth, height: height)
            .overlay {
                if let scene = pickup?.scene, let miniature = scene.pickup.miniature, scene.reveal < 1 {
                    Image(uiImage: miniature).resizable().opacity(1 - scene.reveal)
                }
            }
            .frame(height: min(height, bottom), alignment: .top)
            .clipped()
            .shadow(color: .black.opacity(0.7 * motion.open), radius: 6, x: 5)
            .projectionEffect(hinge.projection(.face, pickup: pickup))

            if motion.open > 0 {
                TapeEdge(shell: shell)
                    .frame(width: hinge.cassetteWidth, height: hinge.spineDepth)
                    .opacity(
                        min(1, motion.open * 3) * (pickup.map { $0.scene.spine } ?? 1)
                    )
                    .projectionEffect(hinge.projection(.spine, pickup: pickup))
            }
            DeckWindow(open: motion.open)
                .frame(width: hinge.size.width, height: hinge.size.height)
                .projectionEffect(hinge.projection(.window))
        }
    }
}

/// The counter on the recorder’s top panel.
struct MinuteCounter: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let remaining: Double?

    private var reading: String {
        guard let remaining, remaining.isFinite else { return "––" }
        return String(format: "%02d", Int(min(99999, ceil(max(0, remaining) / 60))))
    }

    var body: some View {
        VStack(spacing: 2) {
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
