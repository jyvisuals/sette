import SwiftUI

/// Measured along the rails of the opened door, in units of the deck height.
struct TapeMotion {
    var open = 0.0
    var lift = 0.0
    var outgoing = false

    enum Change {
        case swap, eject
        /// Into an empty deck. The door waits open while the player comes up.
        case insert
        var duration: Double {
            switch self {
            case .swap: 1.31
            case .eject: 0.76
            case .insert: 1.08
            }
        }
    }

    static func ramp(_ value: Double, _ start: Double, _ end: Double) -> Double {
        ease((value - start) / (end - start))
    }

    private static func ease(_ phase: Double) -> Double {
        let t = min(1, max(0, phase))
        return t * t * (3 - 2 * t)
    }

    // Light resistance near the slot. Keep moving past the screen edge.
    private static func travel(_ phase: Double) -> Double {
        let t = min(1, max(0, phase))
        return t * t * (2 - t)
    }

    /// Far enough for the tape to leave the side of the screen.
    private static let clear = 2.12

    static func frame(_ change: Change, at t: Double) -> Self {
        if change == .eject {
            let door = ease((t - 0.06) / 0.34)
            let release = 0.17 * ease((t - 0.16) / 0.25) - 0.017 * ease(t / 0.09)
            return Self(open: door, lift: release + (clear - 0.153) * travel((t - 0.42) / 0.53))
        }
        if t >= 1 { return Self() }  // A closed door has no exposed edge.
        if change == .insert {
            // The second half of a swap, at the same pace.
            return frame(.swap, at: 0.44 + 0.56 * max(0, (t - 0.32) / 0.68))
        }
        // The spring frees the lid first. It meets the stop before the shell
        // starts travelling. A short last stroke locks the catch.
        let door = ease(t / 0.195) * (1 - 0.945 * ramp(t, 0.845, 0.966) - 0.055 * ramp(t, 0.975, 1))
        if t < 0.44 {
            let pop = 0.25 * ease((t - 0.08) / 0.125)
            return Self(open: door, lift: pop + (clear - 0.25) * travel((t - 0.22) / 0.215), outgoing: true)
        }
        // The lower edge finds the slot. Friction checks the drop before the final push.
        let drop = (clear - 0.265) * travel((0.675 - t) / 0.22)
        let catchPoint = 0.02 * ease((t - 0.675) / 0.045)
        let push = 0.245 * ease((t - 0.722) / 0.114)
        return Self(open: door, lift: max(0, 0.265 + drop - catchPoint - push))
    }
}

/// Project all three planes around a common bottom hinge. The narrow top
/// face is perpendicular to the label, with its front edge on the same rail.
struct TapeHinge {
    let size: CGSize
    let motion: TapeMotion

    var scale: CGFloat { size.width / 900 }
    var cassetteWidth: CGFloat { 800 * 0.987 * scale }
    var spineDepth: CGFloat { 82 * 0.987 * scale }
    var top: CGFloat { 33 * scale - motion.lift * size.height }
    private var angle: CGFloat { 58 * motion.open * .pi / 180 }

    enum Plane { case window, face, spine }

    /// The little tab on the edge, in the edge’s own 800 × 82 space.
    static let recordTab = CGRect(x: 39, y: 11, width: 75, height: 58)

    /// Where that tab shows, on an upright deck of this size with its door open.
    static func tab(on deck: CGSize) -> CGRect {
        let hinge = TapeHinge(
            size: CGSize(width: deck.height, height: deck.width),
            motion: .frame(.swap, at: TapeTransition.classic.lead))
        let tab = recordTab
        let corners = [(tab.minX, tab.minY), (tab.maxX, tab.minY), (tab.minX, tab.maxY), (tab.maxX, tab.maxY)].map {
            CGPoint(x: $0.0 / 800 * hinge.cassetteWidth, y: $0.1 / 82 * hinge.spineDepth)
                .applying(hinge.projection(.spine))
        }
        // The deck is drawn lying down and stands on its end.
        let x = corners.map { deck.width - $0.y }
        let y = corners.map(\.x)
        return CGRect(
            x: x.min() ?? 0, y: y.min() ?? 0, width: (x.max() ?? 0) - (x.min() ?? 0),
            height: (y.max() ?? 0) - (y.min() ?? 0))
    }

    struct Pickup {
        let scene: CaseTransfer
        let pose: CasePlacement
    }

    private var focalLength: CGFloat { max(1, size.width * 12) }

    /// How the face of the tape leans, for what lies deeper in it.
    func lean(pickup: Pickup? = nil) -> CGSize { place(.face, pickup: pickup).lean }

    /// Around the hinge, before the eye comes into it.
    private func place(_ plane: Plane, pickup: Pickup?) -> CATransform3D {
        let center = size.width / 2
        let hinge = size.height
        let x = plane == .window ? center : cassetteWidth / 2
        let y = plane == .window ? -hinge : top - hinge
        var transform = CATransform3DMakeTranslation(-x, plane == .spine ? -spineDepth : 0, 0)
        if plane == .spine {
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(.pi / 2, 1, 0, 0))
        }
        if let pickup, plane != .window && pickup.scene.join < 1 {
            let scene = pickup.scene
            let pose = pickup.pose
            let half = cassetteWidth * 505 / 1600
            let join = scene.join
            let roll = scene.roll
            let pitch = scene.pitch
            let zoom = pose.width * CaseLid.tapeFraction / cassetteWidth
            let k = zoom + (1 - zoom) * scene.approach
            // Start lying flat in the selected jacket. Align the centre and
            // normal of BOTH shell planes with the open door before sliding.
            transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, -half, 0))
            transform = CATransform3DConcat(transform, CATransform3DMakeScale(k, k, k))
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(-angle * pitch, 1, 0, 0))
            let turn = (pose.turn - 90) * (1 - roll) * .pi / 180
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(turn, 0, 0, 1))
            let dx = pose.freeY * (1 - join)
            let dz = -(y + half) * sin(angle) * join
            // Aim for the slot at rest. Cancel the moving deck's offset at
            // this depth so its pan never pulls the loose shell sideways.
            let pan = scene.recorderX * (1 - dz / focalLength)
            let dy = (-pose.freeX - hinge / 2) * (1 - join) + (y + half) * cos(angle) * join + pan
            transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(dx, dy, dz))
        } else {
            transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, y, 0))
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(-angle, 1, 0, 0))
        }
        return transform
    }

    func projection(_ plane: Plane, pickup: Pickup? = nil) -> ProjectionTransform {
        // A long focal length keeps the case steady as the hinge opens.
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / focalLength
        var transform = CATransform3DConcat(place(plane, pickup: pickup), perspective)
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(size.width / 2, size.height, 0))
        return ProjectionTransform(transform)
    }
}

extension CATransform3D {
    /// How far a point right under a tilted surface seems to slide along it, for every point that it lies deeper.
    var lean: CGSize {
        let area = m11 * m22 - m12 * m21
        guard abs(area) > 0.0001 else { return .zero }
        let x = (m32 * m21 - m31 * m22) / area
        let y = (m31 * m12 - m32 * m11) / area
        // Seen from the side it would slide out of sight.
        let most = 1.3
        let much = max(1, hypot(x, y) / most)
        return CGSize(width: x / much, height: y / much)
    }
}

extension EnvironmentValues {
    /// Along the sides of the tape as it lies. Zero when you look straight at it.
    @Entry var tapeLean = CGSize.zero
}

/// A drag on the upright tape. Along the wheels it winds the episode. To the left it opens the glass for the
/// next tape, and to the right it turns this one over.
struct TapeStroke {
    enum Axis { case seek, change }
    /// Anything quicker is a flick.
    static let flick = 0.235
    /// How far across a finger goes before the catch gives way.
    static let catchPoint: CGFloat = 118
    /// The most that one stroke along the whole tape winds.
    static let longest = 1800.0
    let axis: Axis
    let start: TimeInterval
    let position: Double
    /// The catch gave way. The rest of this drag does nothing.
    var spent = false
    /// It began on the wheels, so it can wind.
    var winds = true

    init(delta: CGSize, start: TimeInterval, position: Double) {
        axis = abs(delta.width) > abs(delta.height) ? .change : .seek
        self.start = start
        self.position = position
    }

    /// The tape runs from the top reel to the bottom one, so down is forward.
    func seek(distance: CGFloat, span: CGFloat, duration: Double, end: TimeInterval) -> Double {
        let flick = end - start < Self.flick && abs(distance) >= 18
        let shift = flick ? (distance < 0 ? -15.0 : 30.0) : min(duration, Self.longest) * distance / max(1, span)
        return max(0, min(duration, position + shift))
    }

    /// How far a drag across got toward the catch, from -1 to 1. With nothing to change to, it stops short.
    static func pull(_ distance: CGFloat, blocked: Bool = false) -> Double {
        let way = max(0, abs(distance) - 10) / (catchPoint - 10)
        let amount = blocked ? 0.55 * way / (way + 0.7) : min(1, way)
        return distance < 0 ? -amount : amount
    }

    /// The two wheels and the tape between them, on an upright deck of this size. Only a hand there winds it.
    static func wheels(in size: CGSize) -> CGRect {
        let scale = size.height / 900
        // The window of the lying tape, where it sits in the deck, stood on its end.
        let window = CGRect(x: 170, y: 200, width: 161, height: 500)
        return CGRect(
            x: window.minX * scale, y: window.minY * scale, width: window.width * scale, height: window.height * scale
        ).insetBy(dx: -14, dy: -10)
    }

    /// A clear stroke up or down, or a quick one, puts the player away.
    static func leaves(_ move: CGSize, flung: CGSize = .zero) -> Bool {
        guard abs(move.height) > abs(move.width) else { return false }
        return abs(move.height) > 96 || (abs(flung.height) > 230 && flung.height * move.height > 0)
    }

    /// A finger that was meant to tap seldom stays put.
    static func isTap(_ move: CGSize, lasting time: TimeInterval) -> Bool {
        time < flick && max(abs(move.width), abs(move.height)) < 18
    }
}
