import SwiftUI
import UIKit

/// A horizontal tape under the same clear hinged lid in the list and the player.
/// Only the selected tape needs a live face. Scrolling uses the cached miniature.
struct HorizontalCase: View {
    @Environment(\.casePull) private var pull
    let show: Podcast
    let episode: Episode
    let width: CGFloat

    var body: some View {
        let height = width * CaseLid.aspect
        let shape = RoundedRectangle(cornerRadius: width * 0.024)
        // Divide the travel between the two pieces so the sleeve stays
        // inside the row and the cassette never reaches the title.
        let travel = pull * min(width * 0.23, 21)
        let sleeve = min(8, max(-11, travel * 0.45))
        ZStack {
            shape.fill(Color(hex: "#17161B"))
                .overlay { shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.8) }
                .offset(x: -sleeve)
            SmallTape(show: show, episode: episode, width: width * CaseLid.tapeFraction)
                .rotationEffect(.degrees(-2.1 * pull))
                .offset(x: travel - sleeve, y: -abs(pull) * 2)
            Image(uiImage: CassetteJacket.lid).resizable()
                .clipShape(shape)
                .offset(x: -sleeve)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.42), radius: 2, y: 2)
        .accessibilityHidden(true)
    }
}

/// A closed case in a list, with the cover printed under its lid. A swipe pulls the tape out a little.
struct TapeCase: View {
    @Environment(\.casePull) private var pull
    let show: Podcast
    let width: CGFloat

    var body: some View {
        let travel = pull * min(width * 0.23, 21)
        let sleeve = min(8, max(-11, travel * 0.45))
        ZStack {
            if abs(pull) > 0.01 {
                // Only an edge of it ever shows, so there’s no need to print its label.
                let inside = width * CaseLid.tapeFraction
                TapeBody(shell: TapeStyle.shell(show))
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: inside * 0.022).fill(show.tile)
                            .frame(width: inside * 0.92, height: inside * 0.455)
                            .padding(.top, inside * 0.036)
                    }
                    .frame(width: inside, height: inside * 505 / 800)
                    .rotationEffect(.degrees(-2.1 * pull))
                    .offset(x: travel - sleeve, y: -abs(pull) * 2)
            }
            Cover(show: show, size: width, art: true)
                .offset(x: -sleeve)
        }
        .frame(width: width, height: width * CaseLid.aspect)
        .shadow(color: .black.opacity(0.42), radius: 2, y: 2)
        .accessibilityHidden(true)
    }
}

/// Keep a weak reference to the actual cover. Reading the coordinates only on a tap
/// avoids publishing hundreds of new rectangles while the Feed scrolls.
@MainActor final class TapeSource {
    weak var marker: UIView?

    func pickup(show: Podcast, fill: Double?) -> CasePickup? {
        guard let marker, let window = marker.window, marker.bounds.width > 0,
            let page = window.snapshotView(afterScreenUpdates: false)
        else { return nil }
        let frame = marker.convert(marker.bounds, to: window)
        // Punch the jacket out of the captured list itself. Dimming two stacked
        // views independently would let a second copy of the print show through.
        let path = UIBezierPath(rect: page.bounds)
        path.append(UIBezierPath(roundedRect: frame, cornerRadius: frame.width * 0.024))
        let well = CAShapeLayer()
        well.path = path.cgPath
        well.fillRule = .evenOdd
        well.frame = page.bounds
        page.layer.mask = well
        // The row can be on disk even when its full artwork is not in memory.
        // Carry its exact print through the first frames of the lift.
        let pixels = marker.bounds.width * CaseLid.tapeFraction * marker.traitCollection.displayScale
        let miniature = TapeShelf.cached(SmallTape.key(show, fill: fill, pixels: pixels))
        return CasePickup(
            frame: frame, page: page, miniature: miniature, cover: Cover.cached(show, size: marker.bounds.width))
    }

    struct Marker: UIViewRepresentable {
        let source: TapeSource
        func makeUIView(context: Context) -> UIView {
            let marker = UIView()
            marker.isUserInteractionEnabled = false
            source.marker = marker
            return marker
        }
        func updateUIView(_ view: UIView, context: Context) { source.marker = view }
    }
}

/// A transient view of the originating list. Never saved to disk.
struct CasePickup {
    let frame: CGRect
    // Only the opening move needs a snapshot. The return runs over the live Feed.
    let page: UIView?
    var miniature: UIImage?
    /// The very picture under the lid in the list, so the lid doesn’t change as it lifts.
    var cover: UIImage?
    /// Cases in a list have their cover under the lid. The one in the small player is clear.
    var printed = true
}

private struct PreviousPage: UIViewRepresentable {
    let page: UIView
    func makeUIView(context: Context) -> UIView { page }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Keep physical events on the hinge clock, including when a presentation
/// starts late. A cancelled move must never buzz after the player has closed.
enum DeckFeel {
    static let setting = "deckHaptics"
    static var enabled: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }

    enum Contact { case release, seat, latch }
    struct Cue {
        let time: Double
        var sound: DeckSounds.Cue?
        var contact: Contact?
    }

    @MainActor static func perform(_ cues: [Cue], from start: Date) async throws {
        for cue in cues {
            let impact: UIImpactFeedbackGenerator?
            if let contact = cue.contact, enabled {
                impact = UIImpactFeedbackGenerator(style: contact == .seat ? .soft : .rigid)
                impact?.prepare()
            } else {
                impact = nil
            }
            let delay = cue.time - Date.now.timeIntervalSince(start)
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            try Task.checkCancellation()
            let late = Date.now.timeIntervalSince(start) - cue.time
            guard late < 0.2, UIApplication.shared.applicationState == .active else { continue }
            if let sound = cue.sound { DeckSounds.shared.play(sound) }
            if let contact = cue.contact, late < 0.09, enabled {
                impact?.impactOccurred(intensity: contact == .release ? 0.38 : (contact == .seat ? 0.62 : 0.78))
            }
        }
    }
}

/// One continuous camera move. Times are in seconds so the plastic lid,
/// the catch and the winding sound can be timed independently.
struct CaseTransfer {
    static let setting = "openTapeCase"
    static let duration = 1.24
    static let returnDuration = 1.06
    static let end = 2.36
    static let seatTime = 2.1
    static let latchTime = 2.345
    static let cues: [DeckFeel.Cue] = [
        .init(time: 0.045, sound: .slide, contact: .release),
        .init(time: 0.18, sound: .insert),
        .init(time: duration * seatTime / end, contact: .seat),
        .init(time: duration * latchTime / end, contact: .latch),
    ]
    static let returnCues: [DeckFeel.Cue] = [
        .init(time: returnDuration * (1 - 0.9 / end), contact: .seat),
        .init(time: 0.78, sound: .slide),
        .init(time: returnDuration * (1 - 0.065 / end), contact: .latch),
    ]
    let pickup: CasePickup
    let elapsed: Double
    let width: CGFloat

    init(pickup: CasePickup, elapsed seconds: Double, width: CGFloat, reversing: Bool = false) {
        self.pickup = pickup
        self.width = width
        // Both directions follow the same hinge, turn and rails. Keep the
        // original keyframe times independent of the actual playback speed.
        let duration = reversing ? Self.returnDuration : Self.duration
        let progress = min(1, max(0, seconds / duration))
        elapsed = Self.end * (reversing ? 1 - progress : progress)
    }

    var backdrop: Double { 1 - (1 - 0.94 * dim) * (1 - pan) }

    // The latch releases in the row. Hold the hinge fixed until the lid
    // has visibly moved, then frame the whole open case before the pan.
    var lid: Double {
        166 * TapeMotion.ramp(elapsed, 0.065, 0.89)
            + 3 * (TapeMotion.ramp(elapsed, 0.73, 0.89) - TapeMotion.ramp(elapsed, 0.89, 0.975))
    }
    var reveal: Double { TapeMotion.ramp(elapsed, 0.235, 0.935) }
    var dim: Double { TapeMotion.ramp(elapsed, 0.085, 0.905) }
    var out: Double { TapeMotion.ramp(elapsed, 0.9, 1.575) }
    var pan: Double { TapeMotion.ramp(elapsed, 0.985, 1.7) }
    var recorderX: CGFloat { -width * 1.12 * (1 - pan) }
    var roll: Double { TapeMotion.ramp(elapsed, 1.01, 1.645) }
    var pitch: Double { TapeMotion.ramp(elapsed, 1.23, 1.7) }
    var spine: Double { TapeMotion.ramp(elapsed, 1.23, 1.395) }
    var approach: Double { TapeMotion.ramp(elapsed, 1.235, 1.7) }
    var join: Double { TapeMotion.ramp(elapsed, 1.285, 1.7) }

    var motion: TapeMotion {
        // Keep pressure on the rails through the last few millimetres.
        // The latch takes over just as the cassette reaches the stop.
        let slide = TapeMotion.ramp(elapsed, 1.61, 2.065)
        let seat = TapeMotion.ramp(elapsed, 1.95, Self.seatTime)
        let door = TapeMotion.ramp(elapsed, 2.045, Self.latchTime)
        return TapeMotion(open: 1 - door, lift: 0.595 * (1 - slide) + 0.06 * (1 - seat))
    }

    // The case opens toward the bottom of the screen. The recorder waits
    // on its left so the shell is already on the correct side of the slot.
    func placement(in stage: CGRect) -> CasePlacement {
        let center = CGPoint(x: stage.midX, y: stage.midY)
        let start = pickup.frame
        let w = start.width + (min(width * 0.855, stage.height * 0.54) - start.width) * reveal
        let x = (start.midX - center.x) * (1 - reveal)
        let y = (start.midY - center.y) * (1 - reveal) - stage.height * 0.135 * reveal
        return CasePlacement(
            width: w, x: x + width * 1.14 * pan, y: y, turn: -2 * reveal,
            freeX: x, freeY: y * (1 - out))
    }
}

struct CasePlacement {
    let width, x, y, turn, freeX, freeY: CGFloat
}

struct PickupBackdrop: View {
    let scene: CaseTransfer
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "#534039"), Color(hex: "#24191D"), Color(hex: "#160F14")],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            // A dark, warm work surface. Keep it still while the lid opens.
            Canvas { context, size in
                for i in stride(from: 0.0, to: size.height, by: 3.8) {
                    context.fill(
                        Path(CGRect(x: 0, y: i, width: size.width, height: 0.7)),
                        with: .color(.white.opacity(0.032)))
                }
            }
            if let page = scene.pickup.page, scene.pan < 1 {
                // Push in toward the tapped cover as the row recedes.
                GeometryReader { geo in
                    let source = scene.pickup.frame
                    let bounds = geo.frame(in: .global)
                    PreviousPage(page: page)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(
                            1 + scene.reveal * 0.09,
                            anchor: UnitPoint(
                                x: (source.midX - bounds.minX) / max(1, bounds.width),
                                y: (source.midY - bounds.minY) / max(1, bounds.height))
                        )
                        .offset(x: scene.pan * scene.width * 0.55)
                        .opacity(1 - scene.backdrop)
                }
            }
        }
        .compositingGroup()
        .opacity(scene.pickup.page == nil ? scene.backdrop : 1)
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The clear front and the paper liner sit on opposite faces. A strip
/// connects their free edges when the case is seen nearly edge-on.
struct CaseLid {
    static let aspect: CGFloat = 384.0 / 600
    static let tapeFraction: CGFloat = 0.938
    let width: CGFloat
    let degrees: Double
    var height: CGFloat { width * Self.aspect }
    var depth: CGFloat { width * 0.034 }
    enum Surface { case print, rim, paper }

    func projection(_ surface: Surface) -> ProjectionTransform {
        let angle = -degrees * .pi / 180
        var t = CATransform3DMakeTranslation(-width / 2, surface == .rim ? -depth : -height, 0)
        if surface == .rim {
            t = CATransform3DConcat(t, CATransform3DMakeRotation(.pi / 2, 1, 0, 0))
            t = CATransform3DConcat(t, CATransform3DMakeTranslation(0, -height, 0))
        } else if surface == .paper {
            t = CATransform3DConcat(t, CATransform3DMakeTranslation(0, 0, -depth))
        }
        t = CATransform3DConcat(t, CATransform3DMakeRotation(angle, 1, 0, 0))
        var lens = CATransform3DIdentity
        lens.m34 = -1 / max(1, width * 4)
        t = CATransform3DConcat(t, lens)
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(width / 2, height, 0))
        return ProjectionTransform(t)
    }
}

/// The transparent base and the printed J-card articulate on the same long hinge.
struct OpenCase: View {
    let tape: LoadedTape
    let pose: CasePlacement
    let scene: CaseTransfer
    let front: Bool

    var body: some View {
        // Keep the insert typeset once. Only the physical scale changes as the
        // jacket travels, so line breaks and the plastic lip stay registered.
        let width: CGFloat = 336
        let lid = CaseLid(width: width, degrees: scene.lid)
        let height = lid.height
        ZStack(alignment: .topLeading) {
            if !front {
                base(width, height)
                if scene.lid > 90 {
                    inside(width, height)
                        .scaleEffect(y: -1)
                        .projectionEffect(lid.projection(.paper))
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 9)
                }
            } else {
                if scene.lid <= 90 {
                    face(width, height)
                        .overlay {
                            LinearGradient(
                                colors: [.white.opacity(0.32 * sin(scene.lid * .pi / 180)), .clear],
                                startPoint: .bottom, endPoint: .top)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: width * 0.024))
                        .projectionEffect(lid.projection(.print))
                }
                if scene.lid > 0 {
                    LinearGradient(
                        colors: [
                            Color(white: 0.15), Color(white: 0.52), Color(white: 0.24),
                            Color(white: 0.12), Color(white: 0.7),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                    .overlay {
                        Capsule().fill(.black.opacity(0.62)).frame(width: width * 0.28, height: lid.depth * 0.46)
                    }
                    .frame(width: width, height: lid.depth)
                    .opacity(min(1, scene.lid / 23))
                    .projectionEffect(lid.projection(.rim))
                    HStack(spacing: 0) {
                        knuckle(width)
                        Spacer()
                        knuckle(width)
                    }
                    .frame(width: width * 0.968)
                    .offset(x: width * 0.016, y: height - width * 0.014)
                    .opacity(min(1, scene.lid / 40))
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .scaleEffect(pose.width / width)
        .rotationEffect(.degrees(pose.turn))
        .offset(x: pose.x, y: pose.y)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func face(_ width: CGFloat, _ height: CGFloat) -> some View {
        if scene.pickup.printed {
            CassetteJacket(image: scene.pickup.cover ?? tape.image, show: tape.show, width: width)
        } else {
            Image(uiImage: CassetteJacket.lid).resizable().frame(width: width, height: height)
        }
    }

    private func knuckle(_ width: CGFloat) -> some View {
        Capsule().fill(
            LinearGradient(
                colors: [.black, .gray, .white, .gray, .black],
                startPoint: .top, endPoint: .bottom)
        )
        .frame(width: width * 0.115, height: width * 0.025)
    }

    private func base(_ width: CGFloat, _ height: CGFloat) -> some View {
        let outline = RoundedRectangle(cornerRadius: width * 0.026)
        return ZStack {
            outline.fill(
                LinearGradient(
                    colors: [Color(hex: "#383235"), Color(hex: "#17161B"), Color(hex: "#2A2425")],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            outline.strokeBorder(.white.opacity(0.33), lineWidth: 1.5)
            outline.inset(by: 4).strokeBorder(.black.opacity(0.9), lineWidth: 3)
            ForEach([-1.0, 1.0], id: \.self) { sign in
                ZStack {
                    Circle().fill(.black.opacity(0.75))
                    Circle().stroke(.white.opacity(0.24), lineWidth: 1.3)
                    ForEach(0..<3) { i in
                        Capsule().fill(Color(hex: "#48434A"))
                            .frame(width: width * 0.016, height: width * 0.061)
                            .rotationEffect(.degrees(Double(i) * 60))
                    }
                }
                .frame(width: width * 0.105, height: width * 0.105)
                .offset(x: sign * width * 0.202)
                RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.16))
                    .frame(width: 5, height: height * 0.52).offset(x: width * sign * 0.468)
            }
            Capsule().fill(.black.opacity(0.92)).frame(width: width * 0.93, height: 5)
                .overlay(alignment: .top) { Color.white.opacity(0.32).frame(height: 1) }
                .offset(y: height * 0.485)
        }
        .shadow(color: .black.opacity(0.68), radius: 10 * scene.reveal, y: scene.reveal * 11)
    }

    private func inside(_ width: CGFloat, _ height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            TapeStripes().frame(height: height * 0.11)
            Text(tape.show.title).font(.system(size: width * 0.052, weight: .bold, design: .serif))
                .lineLimit(1).padding(.horizontal, 12)
            Text(tape.episode.displayTitle).font(.custom("CaveatBrush-Regular", fixedSize: width * 0.068))
                .lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 12)
            Spacer(minLength: 0)
            ForEach(0..<3) { _ in Color.keyInk.opacity(0.22).frame(height: 1).padding(.horizontal, 12) }
        }
        .foregroundStyle(Color.keyInk)
        .padding(.bottom, 10)
        .frame(width: width - 10, height: height - 10, alignment: .topLeading)
        .background(Color.insert)
        .padding(5)
        .background(.black, in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.42), lineWidth: 2) }
    }
}

/// Resolve a new address at eject time. Playback may move an episode to
/// Keep going, and the player may have changed tapes since it opened.
struct CaseTargets: PreferenceKey {
    var row: Anchor<CGRect>?
    var viewport: Anchor<CGRect>?
    var mini: Anchor<CGRect>?

    static var defaultValue: Self { .init() }
    static func reduce(value: inout Self, nextValue: () -> Self) {
        let other = nextValue()
        value.row = value.row ?? other.row
        value.viewport = value.viewport ?? other.viewport
        value.mini = value.mini ?? other.mini
    }

    static func destination(row: CGRect?, viewport: CGRect, mini: CGRect) -> CGRect {
        guard let row, row.width > 0, row.height > 0, viewport.contains(row) else { return mini }
        return row
    }
}

private struct CaseSlot: ViewModifier {
    @Environment(Session.self) private var model
    let episodeID: String

    func body(content: Content) -> some View {
        let receiving = model.returning?.episode.id == episodeID
        content
            .opacity(receiving ? 0 : 1)
            .anchorPreference(key: CaseTargets.self, value: .bounds) { receiving ? .init(row: $0) : .init() }
    }
}

extension View {
    func caseSlot(for episodeID: String) -> some View {
        modifier(CaseSlot(episodeID: episodeID))
    }
}

struct CaseLanding {
    let tape: LoadedTape
    let frame: CGRect
    let start: Date
    /// Back in the list, it gets its cover. In the small player it stays clear.
    var printed = true

    @MainActor var pickup: CasePickup {
        CasePickup(
            frame: frame, page: nil, cover: Cover.cached(tape.show, size: frame.width) ?? tape.image, printed: printed)
    }
}

struct CaseReturn: View {
    @Environment(Session.self) private var model
    let tape: LoadedTape
    let targets: CaseTargets
    @State private var start: Date

    init(tape: LoadedTape, targets: CaseTargets, head: Double) {
        self.tape = tape
        self.targets = targets
        _start = State(initialValue: Date.now.addingTimeInterval(-head))
    }

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let mini =
                targets.mini.map { geo[$0] }
                ?? CGRect(
                    x: 16, y: geo.size.height - 120, width: 92, height: 59)
            // Everything above the bar, on a page that doesn’t say where its list begins.
            let open = CGRect(x: 0, y: 50, width: geo.size.width, height: max(0, mini.midY - RecorderBar.height / 2 - 50))
            // A row under another page can’t take a case back.
            let destination = CaseTargets.destination(
                row: model.path.isEmpty ? targets.row.map { geo[$0] } : nil,
                viewport: targets.viewport.map { geo[$0] } ?? open, mini: mini)
            PlayerView(
                landing: CaseLanding(
                    tape: tape,
                    frame: destination.offsetBy(dx: origin.x, dy: origin.y), start: start,
                    printed: destination != mini)
            )
            .onChange(of: destination == mini, initial: true) { _, low in model.stowing = low }
        }
        .onAppear { model.returnHead = 0 }
        .task {
            do {
                try await DeckFeel.perform(CaseTransfer.returnCues, from: start)
                try await Task.sleep(
                    for: .seconds(max(0, CaseTransfer.returnDuration - Date.now.timeIntervalSince(start))))
            } catch { return }
            model.returning = nil
            model.stowing = false
        }
    }
}
