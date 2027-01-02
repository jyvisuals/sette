import SwiftUI

/// The cassette from the launch screen flies up, and its stripes stretch out into the lines at the top.
struct Opening: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    /// Where the lines go, on the screen.
    let lines: CGRect
    /// There is something to see behind it.
    let ready: Bool
    let landed: () -> Void
    @State private var flight = 0.0
    @State private var began = Date.now
    static let duration = 0.84

    var body: some View {
        Group {
            if reduced {
                Launching(flight: 0, lines: lines).opacity(1 - flight)
            } else {
                Launching(flight: flight, lines: lines)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        // Whatever is behind it works as soon as it leaves.
        .allowsHitTesting(flight == 0)
        .task(id: ready) {
            guard ready else { return }
            // Long enough to see that it’s a cassette.
            let wait = 0.2 - Date.now.timeIntervalSince(began)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? .easeOut(duration: 0.2) : .linear(duration: Self.duration)) {
                flight = 1
            } completion: {
                landed()
            }
        }
    }
}

/// The logo between the middle of the screen and the lines. At 0 it covers the picture of the launch screen
/// exactly, and at 1 the lines.
struct LaunchPose {
    var stripes: CGRect
    /// The cream over and under them.
    var above: CGFloat
    var below: CGFloat
    var corner: CGFloat
    var reel: CGSize
    var spin: Double
    /// The two slanted cuts in the lines.
    var cuts: Double
    var backdrop: Double

    init(at flight: Double, in screen: CGSize, lines: CGRect) {
        func ramp(_ from: Double, _ to: Double) -> Double { TapeMotion.ramp(flight, from, to) }
        func mix(_ a: CGFloat, _ b: CGFloat, _ part: Double) -> CGFloat { a + (b - a) * part }
        // It ducks before it jumps.
        let dip = 9 * sin(.pi * ramp(0, 0.24))
        let up = ramp(0.14, 0.76)
        let wide = ramp(0.36, 0.88)
        let flat = ramp(0.26, 0.82)
        let height = mix(44, lines.height, flat)
        let middle = mix(screen.height / 2 - 4, lines.midY, up) + dip
        stripes = CGRect(
            x: mix(screen.width / 2 - 75, lines.minX, wide), y: middle - height / 2,
            width: mix(150, lines.width, wide), height: height)
        above = 22 * (1 - flat)
        below = 30 * (1 - flat)
        corner = 10.5 * (1 - flat)
        reel = CGSize(width: 17 * (1 - 0.3 * flat), height: 17 * (1 - flat))
        spin = -17 * flight * flight
        cuts = ramp(0.84, 1)
        backdrop = 1 - ramp(0.3, 0.8)
    }
}

private struct Launching: View, Animatable {
    var flight: Double
    let lines: CGRect

    nonisolated var animatableData: Double {
        get { flight }
        set { flight = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let pose = LaunchPose(at: flight, in: size, lines: lines)
            let ink = GraphicsContext.Shading.color(.backgroundInk)
            let cream = GraphicsContext.Shading.color(.cream)
            if pose.backdrop > 0 {
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.backgroundInk.opacity(pose.backdrop)))
            }
            let stripes = pose.stripes
            let body = CGRect(
                x: stripes.minX, y: stripes.minY - pose.above, width: stripes.width,
                height: stripes.height + pose.above + pose.below)
            var tape = context
            tape.clip(to: Path(roundedRect: body, cornerRadius: pose.corner))
            tape.fill(Path(body), with: cream)
            let band = stripes.height / CGFloat(Color.tape.count)
            for (index, color) in Color.tape.enumerated() {
                let row = CGRect(
                    x: stripes.minX, y: stripes.minY + CGFloat(index) * band, width: stripes.width, height: band)
                tape.fill(Path(row), with: .color(color))
            }
            if pose.below > 0.5 {
                let foot = pose.below * 16 / 30
                tape.fill(
                    Path { path in
                        path.move(to: CGPoint(x: body.midX - 28, y: body.maxY - foot))
                        path.addLine(to: CGPoint(x: body.midX + 28, y: body.maxY - foot))
                        path.addLine(to: CGPoint(x: body.midX + 33, y: body.maxY))
                        path.addLine(to: CGPoint(x: body.midX - 33, y: body.maxY))
                    }, with: ink)
            }
            if pose.reel.height > 0.4 {
                for side: CGFloat in [-1, 1] {
                    var reel = tape
                    reel.translateBy(x: body.midX + 28 * side, y: stripes.midY - stripes.height / 44)
                    reel.scaleBy(x: pose.reel.width / 17, y: pose.reel.height / 17)
                    reel.rotate(by: .radians(pose.spin))
                    func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)) }
                    reel.fill(disc(17), with: ink)
                    reel.fill(disc(10), with: cream)
                    reel.fill(disc(6.9), with: ink)
                    for _ in 0..<6 {
                        reel.fill(Path(CGRect(x: -1, y: -7.2, width: 2, height: 2.9)), with: cream)
                        reel.rotate(by: .degrees(60))
                    }
                }
            }
            if pose.cuts > 0 {
                let slant = stripes.height * 0.6
                for middle in [0.59, 0.64] {
                    let x = stripes.minX + stripes.width * middle
                    let half = stripes.width * 0.01 * pose.cuts
                    context.fill(
                        Path { path in
                            path.move(to: CGPoint(x: x - half, y: stripes.minY))
                            path.addLine(to: CGPoint(x: x + half, y: stripes.minY))
                            path.addLine(to: CGPoint(x: x + half - slant, y: stripes.maxY))
                            path.addLine(to: CGPoint(x: x - half - slant, y: stripes.maxY))
                        }, with: ink)
                }
            }
        }
    }
}

/// The pages lie next to each other. A new one slides over the last one, which makes way. The lines at the top
/// and the recorder at the bottom stay where they are.
struct Pages: View {
    @Environment(Session.self) private var model

    var body: some View {
        ZStack {
            switch model.page {
            case .feed: PageLayer(page: .feed) { FeedView() }.transition(Drawer())
            case .filter: PageLayer(page: .filter) { FilterView() }.transition(Drawer())
            case .discover: PageLayer(page: .discover) { DiscoverView() }.transition(Drawer())
            }
        }
    }

    private struct PageLayer<Content: View>: View {
        @Environment(Session.self) private var model
        let page: Page
        @ViewBuilder let content: () -> Content

        var body: some View {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.backgroundInk)
                .zIndex(model.page == page ? 1 : 0)
        }
    }

    private struct Drawer: Transition {
        func body(content: Content, phase: TransitionPhase) -> some View {
            content.modifier(Slid(phase: phase.value))
        }
    }

    private struct Slid: ViewModifier {
        @Environment(Session.self) private var model
        /// -1 before it comes in, 1 once it’s gone.
        let phase: Double

        func body(content: Content) -> some View {
            let way = (phase < 0 ? -phase : -0.32 * phase) * Double(model.pageStep)
            content
                .overlay { Color.black.opacity(0.4 * max(0, phase)).allowsHitTesting(false) }
                .visualEffect { page, proxy in page.offset(x: way * proxy.size.width) }
        }
    }
}
