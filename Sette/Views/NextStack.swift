import SwiftUI

/// A case that waits behind the small player.
struct Waiting: Identifiable, Equatable {
    let id: String
    let show: Podcast
}

/// A case on its way there from its row.
struct Flight: Identifiable, Equatable {
    let id: String
    let show: Podcast
    let from: CGRect
}

/// The tapes in Next stand behind the small player. Only their tops stick out, so you can see how many wait.
struct NextStack: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    nonisolated static let peek: CGFloat = 13
    nonisolated static let width: CGFloat = 92
    nonisolated static let most = 8

    /// The middle of one of them, and how crooked it stands. The one that plays next is on the left.
    nonisolated static func spot(_ index: Int, of count: Int, across width: CGFloat) -> (x: CGFloat, tilt: Double) {
        let room = width - 2 * 15 - Self.width
        let gap = min(Self.width * 0.94, room / CGFloat(max(1, min(count, most) - 1)))
        let x = 15 + Self.width / 2 + CGFloat(min(index, most - 1)) * gap
        return (x, [-1.6, 1.1, -0.5, 1.7, -1.2, 0.6][index % 6])
    }

    var body: some View {
        let waiting = model.waiting
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // The next one stands in front.
                ForEach(Array(waiting.enumerated()).reversed(), id: \.element.id) { index, tape in
                    let spot = Self.spot(index, of: waiting.count, across: geo.size.width)
                    let coming = model.flights.contains { $0.id == tape.id }
                    TapeCase(show: tape.show, width: Self.width)
                        .rotationEffect(.degrees(spot.tilt))
                        .opacity(coming ? 0 : 1)
                        .offset(x: spot.x - Self.width / 2)
                        .transition(.offset(y: Self.peek + 12))
                }
            }
            .animation(reduced ? nil : .spring(duration: 0.38, bounce: 0.15), value: waiting.map(\.id))
        }
        .frame(height: Self.width * CaseLid.aspect)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Over the pages and behind the recorder.
struct FlightLayer: View {
    @Environment(Session.self) private var model
    /// The top of the small player, on the screen.
    let bar: CGFloat

    var body: some View {
        GeometryReader { geo in
            let area = geo.frame(in: .global)
            let waiting = model.waiting
            ForEach(model.flights) { flight in
                let index = waiting.firstIndex { $0.id == flight.id } ?? waiting.count
                let spot = NextStack.spot(index, of: max(1, waiting.count), across: area.width)
                let height = NextStack.width * CaseLid.aspect
                FlyingCase(
                    flight: flight, tilt: spot.tilt,
                    to: CGPoint(x: area.minX + spot.x, y: bar - NextStack.peek + height / 2), origin: area.origin)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FlyingCase: View {
    @Environment(Session.self) private var model
    let flight: Flight
    let tilt: Double
    let to: CGPoint
    let origin: CGPoint
    @State private var time = 0.0

    var body: some View {
        TapeCase(show: flight.show, width: NextStack.width)
            .modifier(Toss(time: time, from: flight.from, to: to, tilt: tilt, origin: origin))
            .onAppear {
                withAnimation(.linear(duration: 0.56)) { time = 1 } completion: { model.land(flight.id) }
            }
    }
}

/// Up out of its row first, then down behind the recorder.
struct Toss: ViewModifier, Animatable {
    var time: Double
    let from: CGRect
    let to: CGPoint
    let tilt: Double
    let origin: CGPoint

    nonisolated var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    nonisolated func place(at time: Double) -> (center: CGPoint, scale: CGFloat, turn: Double) {
        let glide = TapeMotion.ramp(time, 0, 1)
        let drop = 0.55 * time * time * time + 0.45 * glide
        let arc = sin(.pi * time)
        let small = from.width / NextStack.width
        let grown = 1 - pow(1 - min(1, time / 0.7), 3)
        return (
            CGPoint(
                x: from.midX + (to.x - from.midX) * glide - 22 * arc,
                y: from.midY + (to.y - from.midY) * drop - 38 * sin(.pi * min(1, time / 0.62))),
            small + (1 - small) * grown, -9 * arc + tilt * glide)
    }

    func body(content: Content) -> some View {
        let place = place(at: time)
        content
            .scaleEffect(place.scale)
            .rotationEffect(.degrees(place.turn))
            .shadow(color: .black.opacity(0.45 * sin(.pi * time)), radius: 12, y: 10)
            .position(x: place.center.x - origin.x, y: place.center.y - origin.y)
    }
}
