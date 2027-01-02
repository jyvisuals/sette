import SwiftUI
import UIKit

/// A show’s case on its way from the rack to the top of its page, or back.
struct RackMove: Identifiable {
    let id = UUID()
    let show: Podcast
    /// Where its spine stands in the rack, on the screen.
    var slot: CGRect
    /// The spine exactly as it looked there.
    let spine: UIView
    /// What it leaves behind: the rack above and below it, or the page.
    let pages: [UIView]
    /// Of the whole screen, which is how large those pictures are.
    let screen: CGSize
    let opens: Bool
}

extension TapeSource {
    var frame: CGRect? {
        guard let marker, let window = marker.window, marker.bounds.width > 0 else { return nil }
        return marker.convert(marker.bounds, to: window)
    }

    /// Take its case out of the rack.
    func pull(_ show: Podcast) -> RackMove? {
        guard let slot = frame, let window = marker?.window, window.bounds.contains(CGPoint(x: slot.midX, y: slot.midY)),
            let spine = window.resizableSnapshotView(from: slot, afterScreenUpdates: false, withCapInsets: .zero),
            let above = window.snapshotView(afterScreenUpdates: false),
            let below = window.snapshotView(afterScreenUpdates: false)
        else { return nil }
        let size = window.bounds.size
        for (page, part) in [
            (above, CGRect(x: 0, y: 0, width: size.width, height: slot.minY)),
            (below, CGRect(x: 0, y: slot.maxY, width: size.width, height: size.height - slot.maxY)),
        ] {
            let mask = CALayer()
            mask.backgroundColor = UIColor.black.cgColor
            mask.frame = part
            page.layer.mask = mask
        }
        return RackMove(show: show, slot: slot, spine: spine, pages: [above, below], screen: size, opens: true)
    }
}

@MainActor extension RackMove {
    /// The way back, from the page that is on the screen now. Its cover has left the page already.
    func back(from landing: CGRect) -> RackMove? {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let window, let page = window.snapshotView(afterScreenUpdates: false) else { return nil }
        let gap = UIView(frame: landing.insetBy(dx: -3, dy: -3))
        gap.backgroundColor = UIColor(Color.backgroundInk)
        page.addSubview(gap)
        return RackMove(show: show, slot: slot, spine: spine, pages: [page], screen: window.bounds.size, opens: false)
    }
}

/// A case as a solid box. Its spine faces you in the rack. A quarter turn brings up the cover.
struct RackBox {
    let slot: CGRect
    let landing: CGRect
    /// 0 in the rack, 1 on the page.
    let way: Double
    enum Face { case spine, cover }

    var size: CGSize { CGSize(width: slot.width, height: slot.width * CaseLid.aspect) }
    var pull: Double { 1 - pow(1 - min(1, way / 0.26), 3) }
    var turn: Double { TapeMotion.ramp(way, 0.18, 0.84) }
    private var fly: Double { TapeMotion.ramp(way, 0.24, 1) }

    func projection(_ face: Face) -> ProjectionTransform {
        func mix(_ a: CGFloat, _ b: CGFloat, _ part: Double) -> CGFloat { a + (b - a) * part }
        let depth = size.height
        var box: CATransform3D
        switch face {
        case .spine: box = CATransform3DMakeTranslation(-slot.width / 2, -slot.height / 2, depth / 2)
        case .cover:
            box = CATransform3DMakeTranslation(-slot.width / 2, -depth / 2, slot.height / 2)
            box = CATransform3DConcat(box, CATransform3DMakeRotation(.pi / 2, 1, 0, 0))
        }
        box = CATransform3DConcat(box, CATransform3DMakeRotation(-turn * .pi / 2, 1, 0, 0))
        // Whichever side faces you is as far away as the screen.
        box = CATransform3DConcat(box, CATransform3DMakeTranslation(0, 0, -mix(depth, slot.height, turn) / 2))
        let scale = mix(1 + 0.03 * pull, landing.width / max(1, slot.width), fly)
        box = CATransform3DConcat(box, CATransform3DMakeScale(scale, scale, scale))
        var lens = CATransform3DIdentity
        lens.m34 = -1 / max(1, slot.width * 2.6)
        box = CATransform3DConcat(box, lens)
        box = CATransform3DConcat(
            box,
            CATransform3DMakeTranslation(
                mix(slot.midX + 11 * pull, landing.midX, fly),
                mix(slot.midY, landing.midY, fly) - 24 * sin(.pi * fly), 0))
        return ProjectionTransform(box)
    }
}

/// Plays over the pages and behind the recorder.
struct RackStage: View {
    @Environment(Session.self) private var model
    let move: RackMove
    @State private var time = 0.0

    var body: some View {
        GeometryReader { geo in
            RackScene(time: time, move: move, landing: model.landing, origin: geo.frame(in: .global).origin)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            // The rack comes back first.
            if !move.opens { await model.findSlot() }
            withAnimation(.linear(duration: move.opens ? 0.68 : 0.56)) { time = 1 } completion: { model.racked(move) }
        }
    }
}

private struct RackScene: View, Animatable {
    var time: Double
    let move: RackMove
    let landing: CGRect
    let origin: CGPoint

    nonisolated var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    var body: some View {
        let way = move.opens ? time : 1 - time
        let box = RackBox(
            slot: move.slot.offsetBy(dx: -origin.x, dy: -origin.y),
            landing: landing.offsetBy(dx: -origin.x, dy: -origin.y), way: way)
        ZStack(alignment: .topLeading) {
            if move.opens {
                let gone = TapeMotion.ramp(way, 0.04, 0.5)
                Color.backgroundInk.opacity(1 - TapeMotion.ramp(way, 0.36, 0.72))
                ForEach(move.pages.indices, id: \.self) { index in
                    page(index).offset(y: (index == 0 ? -26 : 64) * gone).opacity(1 - gone)
                }
            } else {
                let here = TapeMotion.ramp(way, 0.4, 0.9)
                ForEach(move.pages.indices, id: \.self) { index in
                    page(index).offset(y: 46 * (1 - here)).opacity(here)
                }
            }
            ZStack(alignment: .topLeading) {
                if box.turn < 0.985 {
                    Snapshot(view: move.spine).frame(width: box.slot.width, height: box.slot.height)
                        .overlay { Color.black.opacity(0.55 * box.turn) }
                        .projectionEffect(box.projection(.spine))
                }
                if box.turn > 0.015 {
                    CassetteJacket(image: Cover.best(move.show), show: move.show, width: box.size.width)
                        .overlay { Color.black.opacity(0.5 * (1 - box.turn)) }
                        .projectionEffect(box.projection(.cover))
                }
            }
            .shadow(color: .black.opacity(0.6 * sin(.pi * min(1, way * 1.05))), radius: 16, y: 12)
        }
    }

    /// As large as the whole screen. This only reaches down to the recorder, and squeezing one would stretch it.
    private func page(_ index: Int) -> some View {
        Snapshot(view: move.pages[index]).frame(width: move.screen.width, height: move.screen.height)
            .offset(x: -origin.x, y: -origin.y)
    }
}

private struct Snapshot: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// What the back button of a page does instead. A swipe still slides the page away.
struct BackAction: UIViewControllerRepresentable {
    let action: (() -> Void)?

    final class Probe: UIViewController {
        var action: (() -> Void)?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        func apply() {
            var host = parent
            while let here = host, !(here.parent is UINavigationController) { host = here.parent }
            host?.navigationItem.backAction = action.map { action in UIAction { _ in action() } }
        }
    }

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.action = action
        probe.apply()
    }
}
