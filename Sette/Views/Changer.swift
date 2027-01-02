import SwiftUI

/// The recorder stands on end. This view works in screen coordinates so
/// changing direction also reverses the travel of the physical mechanism.
struct Changer: View {
    let tape: LoadedTape
    let cycle: DoorCycle
    let time: Double
    let size: CGSize

    private var w: CGFloat { size.height }
    private var h: CGFloat { size.width }
    private var length: CGFloat { 800 * 0.987 * h / 900 }
    private var breadth: CGFloat { length * 505 / 800 }
    private var side: CGFloat { CGFloat(cycle.direction) }
    private var offset: CGFloat { (264 - 33 - 505 * 0.987 / 2) * h / 900 }

    private func progress(_ start: Double, _ end: Double) -> Double {
        TapeMotion.ramp(time, start, end)
    }

    var body: some View {
        ZStack {
            switch cycle.style {
            case .turn: flip
            case .pair: pair
            default: drawer
            }
        }
        .frame(width: w, height: h)
        .rotationEffect(.degrees(-90))
        .frame(width: h, height: w)
        .allowsHitTesting(false)
    }

    private var bay: some View {
        DeckBay().frame(width: h, height: w).rotationEffect(.degrees(90))
            .frame(width: w, height: h)
            .shadow(color: .black.opacity(0.43), radius: 12, y: 8)
    }

    private func glass(_ open: Double = 0) -> some View {
        DeckWindow(open: open).frame(width: h, height: w).rotationEffect(.degrees(90))
            .frame(width: w, height: h)
    }

    private func shell(_ item: LoadedTape) -> some View {
        CassetteFace(
            image: item.image, title: item.episode.displayTitle, tint: item.show.tint,
            progress: item.progress, playing: false, speed: item.show.speed, duration: item.episode.duration,
            showName: item.show.title, shell: TapeStyle.shell(item.show), hand: TapeStyle.hand(item.show),
            fill: item.fill, wear: TapeWear(item.show)
        )
        .environment(\.tapeLoose, cycle.style != .pair)
        .frame(width: length, height: breadth)
        .rotationEffect(.degrees(90))
        .frame(width: breadth, height: length)
    }

    // A spring-loaded drawer runs on two guides behind a fixed glass pane.
    // First release the pawl, then travel, then push the final few mm home.
    private var drawer: some View {
        let unlock = progress(0.035, 0.15) * (1 - progress(0.84, 0.97))
        let first = -side * h * (0.045 * progress(0.03, 0.14) + 0.97 * progress(0.17, 0.438))
        let second = side * h * (1.01 - 0.954 * progress(0.46, 0.78) - 0.056 * progress(0.825, 0.93))
        return ZStack {
            bay
            ZStack {
                ForEach([-1.0, 1.0], id: \.self) { d in
                    HStack(spacing: 1) {
                        Color.black
                        Color.white.opacity(0.35)
                        Color.black
                    }
                    .frame(width: 6, height: h * 0.88)
                    .offset(x: d * w * 0.45)
                }
                if let old = cycle.outgoing { sled(old, y: first, catchOpen: unlock) }
                sled(tape, y: second, catchOpen: unlock)
            }
            .frame(width: w - 2, height: h - 2)
            .clipShape(RoundedRectangle(cornerRadius: w * 0.075))
            glass()
        }
    }

    private func sled(_ item: LoadedTape, y: CGFloat, catchOpen: Double) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(white: 0.105))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.24)) }
                .frame(width: w * 0.91, height: h * 0.94)
                .opacity(catchOpen)
            shell(item).offset(x: offset)
            ForEach([-1.0, 1.0], id: \.self) { d in
                HStack(spacing: 3) {
                    ForEach(0..<14) { _ in
                        Capsule().fill(.white.opacity(0.35)).frame(width: 1.4, height: 6)
                    }
                }
                .frame(width: w * 0.45, height: 10)
                .background(.black, in: RoundedRectangle(cornerRadius: 2))
                .offset(y: d * (length / 2 + 7)).opacity(catchOpen)
            }
        }
        .frame(width: w, height: h)
        .offset(y: y)
    }

    // The cradle lifts off the drive shafts and rotates around its long
    // axis. A real edge connects both faces through the edge-on frame.
    private var flip: some View {
        let lifted = progress(0, 0.22) * (1 - progress(0.76, 0.97))
        let rotation = 180 * progress(0.17, 0.8)
        let opened = progress(0, 0.2) * (1 - progress(0.815, 1))
        let angle = side > 0 ? rotation : 180 - rotation
        let first = side > 0 ? (cycle.outgoing ?? tape) : tape
        let last = side > 0 ? tape : (cycle.outgoing ?? tape)
        return ZStack {
            bay
            TurningTape(tape: first, playing: false, angle: angle, height: length) { shell(last) }
                .scaleEffect(1 + 0.038 * lifted)
                .shadow(color: .black.opacity(0.65 * lifted), radius: 14 * lifted, x: 4, y: 12 * lifted)
                .offset(x: offset, y: -6 * lifted)
            glass(opened)
                .rotation3DEffect(.degrees(-94 * opened), axis: (0, 1, 0), anchor: .leading, perspective: 0.23)
        }
    }

    // On a two-deck machine the glass stays shut. A short move across the
    // ribbed divider brings the second transport under the same controls.
    private var pair: some View {
        let pitch = w * 1.34
        let traverse = progress(0.065, 0.928)
        let x = -side * pitch * traverse
        return ZStack {
            compartment(cycle.outgoing).offset(x: x)
            compartment(tape).offset(x: x + side * pitch)
            VStack(spacing: 12) {
                ForEach(0..<2) { lamp in
                    let on = lamp == 0 ? time < 0.41 : time > 0.50
                    Circle().fill(on ? Color.tapeYellow : Color.black)
                        .frame(width: 7, height: 7)
                        .shadow(color: .orange.opacity(on ? 0.85 : 0), radius: 5)
                }
                ForEach(0..<15) { _ in
                    Capsule().fill(.black.opacity(0.85)).frame(width: w * 0.109, height: 3.5)
                        .shadow(color: .white.opacity(0.23), radius: 0.35, y: 1.2)
                }
            }
            .frame(width: pitch - w, height: h)
            .offset(x: x + side * pitch / 2)
        }
        .frame(width: w * 1.32, height: h + 16)
        .clipped()
    }

    private func compartment(_ item: LoadedTape?) -> some View {
        ZStack {
            bay
            if let item { shell(item).offset(x: offset) }
            glass()
        }.frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: w * 0.083))
    }
}
