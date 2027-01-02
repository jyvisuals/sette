import SwiftUI

/// Where the recorder is. It stands behind the tabs with its top showing, and comes up to fill the screen.
@MainActor @Observable final class RecorderLift {
    /// 1 is behind the tabs, 0 fills the screen, and -1 is off the top.
    private(set) var place = 1.0
    /// What a finger adds to that, in points. Down is positive.
    private(set) var pull: CGFloat = 0
    /// All of it is there, or on its way in or out. Otherwise only the bar is.
    private(set) var present = false
    /// It fills the screen and nothing moves.
    private(set) var resting = false
    /// The finger that sends it away is going up.
    @ObservationIgnored var upward = false
    @ObservationIgnored private var starts = false
    @ObservationIgnored private var move = 0

    static let spring = Animation.spring(duration: 0.54, bounce: 0.04)

    /// Bring it up from behind the tabs, or from wherever a finger left it.
    func rise(atOnce: Bool) {
        upward = false
        guard !atOnce else {
            move += 1
            present = true
            place = 0
            pull = 0
            resting = true
            return
        }
        if present {
            go(to: 0) { $0.resting = true }
        } else {
            place = 1
            present = true
            starts = true  // It moves once it’s on screen.
        }
    }

    func appeared() {
        guard starts else { return }
        starts = false
        go(to: 0) { $0.resting = true }
    }

    func leave() {
        guard present else { return }
        starts = false
        resting = false
        go(to: upward ? -1 : 1) { $0.remove() }
    }

    func remove() {
        move += 1
        starts = false
        present = false
        resting = false
        place = 1
        pull = 0
    }

    /// It goes along with a finger. From behind the tabs it can only come up.
    func follow(_ distance: CGFloat) {
        if !present {
            place = 1
            present = true
        }
        move += 1
        resting = false
        var tracked = Transaction()
        tracked.tracksVelocity = true
        withTransaction(tracked) { pull = place == 1 ? min(0, distance) : distance }
    }

    /// A finger let go too soon. Back to where it was.
    func fallBack() {
        guard present, pull != 0 else { return }
        let low = place == 1
        go(to: place) { low ? $0.remove() : ($0.resting = true) }
    }

    #if targetEnvironment(simulator)
        /// Hold it partway, for a picture.
        func pose(_ place: Double) {
            move += 1
            present = true
            resting = false
            self.place = place
            pull = 0
        }
    #endif

    private func go(to target: Double, then done: @escaping @MainActor (RecorderLift) -> Void) {
        move += 1
        let current = move
        withAnimation(Self.spring) {
            place = target
            pull = 0
        } completion: { [weak self] in
            guard let self, move == current else { return }
            done(self)
        }
    }
}

/// The recorder on its way between the bar and the whole screen.
struct Arrival: Sendable {
    /// 0 behind the tabs, 1 in place.
    let rise: Double
    /// How far it still has to go.
    let y: CGFloat
    /// The middle of the window in the bar, on the screen.
    let window: CGPoint
}

extension EnvironmentValues {
    /// Nil when it’s there.
    @Entry var arrival: Arrival?
}

/// The little window in the bar lies on its side. On the way up it stands up and grows into the window of the
/// whole recorder, with the tape in it.
struct StandingUp: ViewModifier {
    @Environment(\.arrival) private var arrival

    func body(content: Content) -> some View {
        let arrival = arrival
        content.visualEffect { view, proxy in
            let frame = proxy.frame(in: .global)
            let t = arrival.map { TapeMotion.ramp($0.rise, 0.01, 0.95) } ?? 1
            let small = TapeWindow.size.width / max(1, frame.height)
            let place = arrival.map { way in
                CGSize(
                    width: (way.window.x - frame.midX) * (1 - t),
                    height: (way.window.y - (frame.midY - way.y)) * (1 - t) - way.y)
            }
            return view.scaleEffect(pow(small, 1 - t)).rotationEffect(.degrees(-90 * (1 - t)))
                .offset(place ?? .zero)
        }
    }
}

/// What makes room for the bar on the way down, and comes back after it on the way up.
struct AfterTheBar: ViewModifier {
    @Environment(\.arrival) private var arrival

    func body(content: Content) -> some View {
        content.opacity(arrival.map { TapeMotion.ramp($0.rise, 0.16, 0.5) } ?? 1)
    }
}

/// The top of the recorder, which shows above the tabs on every page.
struct RecorderBar: View {
    /// Only what’s on it, without the recorder itself. For on the way up.
    var loose = false
    @Environment(Session.self) private var model
    @State private var clicks = 0
    @GestureState private var held = false
    /// A finger that pulls doesn’t press, also when it lets go close by.
    @State private var pulling = false
    static let height: CGFloat = 76

    var body: some View {
        let deck = model.deck
        if let show = deck.show.map(model.colored), let episode = deck.episode {
            HStack(spacing: 11) {
                Button {
                    guard !pulling, !model.lift.present else { return }
                    model.openPlayer()
                } label: {
                    HStack(spacing: 11) {
                        TapeWindow(show: show, episode: episode)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(show.title).font(.system(size: 12, weight: .bold)).lineLimit(1)
                                .foregroundStyle(TapeStyle.matte(show.tint).blended(with: .white, amount: 0.62))
                                .padding(.leading, 2)
                            GeometryReader { geo in
                                let scale = min(geo.size.width / 440, geo.size.height / 92)
                                MaskingStrip(
                                    title: episode.displayTitle, hand: TapeStyle.hand(show), scale: scale,
                                    wear: TapeWear(show).strength
                                )
                                .rotationEffect(.degrees(-1))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open player, \(show.title), \(episode.displayTitle)")
                .accessibilityValue("\(Int(episode.fraction * 100)) percent played")
                .accessibilityIdentifier("mini.open")
                Button {
                    guard !pulling else { return }
                    clicks += 1
                    DeckSounds.shared.play(deck.playing ? .pause : .play)
                    model.pressPlay()
                } label: {
                    Image(systemName: deck.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .contentTransition(.identity)
                        .offset(x: deck.playing ? 0 : 1)
                }
                .buttonStyle(KeyStyle(size: CGSize(width: 54, height: 50), latched: deck.playing))
                .padding(2.5)
                .background(Color(hex: "#060507"), in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).inset(by: -0.5).stroke(.white.opacity(0.17), lineWidth: 1) }
                .sensoryFeedback(.impact(weight: .light), trigger: clicks) { _, _ in DeckFeel.enabled }
                .accessibilityLabel(deck.playing ? "Pause" : "Play")
                .accessibilityIdentifier("mini.toggle")
            }
            // The drag belongs to the whole bar. Keep its two button targets separate.
            .accessibilityElement(children: .contain)
            .padding(.leading, 12).padding(.trailing, 12).padding(.top, 6.5)
            .frame(height: Self.height)
            .background(alignment: .top) {
                // As tall as the whole recorder, so its light falls the same way when it comes up.
                if !loose {
                    ZStack(alignment: .top) {
                        NextStack().offset(y: -NextStack.peek)
                        ShoeboxBody().frame(height: 800)
                    }
                }
            }
            .mask { Rectangle().padding(.top, -24) }
            // It gives a little when a case lands behind it.
            .keyframeAnimator(initialValue: 0.0, trigger: model.landings) { bar, sink in
                bar.offset(y: sink)
            } keyframes: { _ in
                CubicKeyframe(3, duration: 0.07)
                SpringKeyframe(0, duration: 0.3, spring: .bouncy)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($held) { _, state, _ in state = true }
                    .onChanged { drag in
                        pulling = true
                        guard !model.playerVisible, drag.translation.height < 0 || model.lift.present else { return }
                        model.lift.follow(drag.translation.height)
                    }
                    .onEnded { drag in
                        guard !model.playerVisible, model.lift.present else { return }
                        let flick = drag.velocity.height < -650 && drag.predictedEndTranslation.height < -260
                        if drag.translation.height < -110 || flick {
                            model.openPlayer()
                        } else {
                            model.lift.fallBack()
                        }
                    }
            )
            .onChange(of: held) { _, active in
                guard !active else { return }
                if !model.playerVisible { model.lift.fallBack() }
                Task {
                    // The press would come at the same moment.
                    try? await Task.sleep(for: .milliseconds(80))
                    pulling = false
                }
            }
        }
    }
}

/// The tape that’s in the deck, seen through a window at the front of the recorder. Its label says what’s on.
struct TapeWindow: View {
    @Environment(Session.self) private var model
    let show: Podcast
    let episode: Episode
    nonisolated static let size = CGSize(width: 99, height: 60)
    static let tape: CGFloat = 86

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
        SmallTape(show: show, episode: episode, width: Self.tape)
            .opacity(model.stowing ? 0 : 1)
            .overlay {
                // A case that comes back here is as large as its tape.
                let width = Self.tape / CaseLid.tapeFraction
                Color.clear.frame(width: width, height: width * CaseLid.aspect)
                    .anchorPreference(key: CaseTargets.self, value: .bounds) { bounds in
                        model.returning == nil ? .init() : .init(mini: bounds)
                    }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .background {
                LinearGradient(
                    colors: [Color(hex: "#050406"), Color(hex: "#1D181F")], startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                // One reflection across the glass.
                Path { path in
                    path.move(to: CGPoint(x: 52, y: 0))
                    path.addLine(to: CGPoint(x: 75, y: 0))
                    path.addLine(to: CGPoint(x: 41, y: 60))
                    path.addLine(to: CGPoint(x: 18, y: 60))
                }
                .fill(.white.opacity(0.07))
            }
            .clipShape(frame)
            .overlay {
                frame.strokeBorder(
                    LinearGradient(
                        colors: [Color(hex: "#F4F0E9"), Color(hex: "#8C867D"), Color(hex: "#D9D4CB")],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.7)
            }
            .background { frame.inset(by: -1.5).fill(.black.opacity(0.55)) }
            .accessibilityHidden(true)
    }
}

/// The whole player, behind the tabs or filling the screen. It is one thing with the bar: its chrome edge is
/// the edge of the bar, on the way up.
struct RecorderStage: View {
    @Environment(Session.self) private var model
    /// The top of the bar, measured on the screen.
    let bar: CGFloat

    var body: some View {
        @Bindable var model = model
        let lift = model.lift
        GeometryReader { geo in
            let area = geo.frame(in: .global)
            let travel = max(200, bar - area.minY)
            let above = area.height + area.minY + geo.safeAreaInsets.bottom + 30
            let y = CGFloat(lift.place) * (lift.place < 0 ? above : travel) + lift.pull
            NavigationStack(path: $model.playerPath) {
                PlayerView()
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(for: Destination.self) { DetailScreen(destination: $0) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .modifier(Lifted(y: y, travel: travel, resting: lift.resting, foot: geo.safeAreaInsets.bottom, bar: bar))
        }
        .foregroundStyle(Color.paper)
        .accessibilityAddTraits(.isModal)
        .onAppear { lift.appeared() }
    }
}

private struct Lifted: ViewModifier, Animatable {
    @Environment(Session.self) private var model
    var y: CGFloat
    let travel: CGFloat
    let resting: Bool
    /// The room under the tabs at the bottom of the screen.
    let foot: CGFloat
    let bar: CGFloat

    nonisolated var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }

    func body(content: Content) -> some View {
        // 0 behind the tabs, 1 in place.
        let rise = min(1, max(0, 1 - Double(abs(y) / travel)))
        ZStack(alignment: .top) {
            if !resting { Color.black.opacity(0.42 * rise).ignoresSafeArea() }
            // The player brings its own, a moment after it arrives.
            if let show = model.deck.show {
                Drain(show: model.colored(show), fraction: model.deck.episode?.fraction ?? 0, dragging: true)
                    .ignoresSafeArea()
                    .opacity(TapeMotion.ramp(rise, 0.72, 1))
            }
            content
                .environment(\.arrival, resting || y <= 0 ? nil : arrival(rise))
                .clipShape(RecorderOutline(open: resting, lifted: y < 0))
                .offset(y: y)
            if !resting && y >= 0 {
                RecorderBar(loose: true)
                    .opacity(1 - TapeMotion.ramp(rise, 0, 0.2))
                    .offset(y: y)
                    .accessibilityHidden(true)
                TabStrip()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(y: (70 + foot) * TapeMotion.ramp(rise, 0, 0.6))
                    .accessibilityHidden(true)
            }
        }
    }

    private func arrival(_ rise: Double) -> Arrival {
        // Where the bar has its window.
        let window = CGPoint(x: 12 + TapeWindow.size.width / 2, y: bar + 6.5 + (RecorderBar.height - 6.5) / 2)
        return Arrival(rise: rise, y: y, window: window)
    }
}

/// While the recorder moves, nothing shows around its rounded top. At rest the show’s color fills the rest of
/// the screen.
private struct RecorderOutline: Shape {
    let open: Bool
    let lifted: Bool

    func path(in rect: CGRect) -> Path {
        guard !open else { return Path(rect.insetBy(dx: -300, dy: -300)) }
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 60)
        return UnevenRoundedRectangle(
            topLeadingRadius: 16, bottomLeadingRadius: lifted ? 30 : 0, bottomTrailingRadius: lifted ? 30 : 0,
            topTrailingRadius: 16, style: .continuous
        ).path(in: body)
    }
}
