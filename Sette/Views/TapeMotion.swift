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
        if change == .insert {
            // The second half of a swap, at the same pace.
            return frame(.swap, at: 0.44 + 0.56 * max(0, (t - 0.32) / 0.68))
        }
        let door = ease(t / 0.20) * (1 - ease((t - 0.83) / 0.16))
        if t < 0.44 {
            let pop = 0.25 * ease((t - 0.08) / 0.125)
            return Self(open: door, lift: pop + (clear - 0.25) * travel((t - 0.22) / 0.215), outgoing: true)
        }
        // The lower edge finds the slot. Friction checks the drop before the final push.
        let drop = (clear - 0.265) * travel((0.675 - t) / 0.22)
        let catchPoint = 0.02 * ease((t - 0.675) / 0.045)
        let push = 0.245 * ease((t - 0.72) / 0.13)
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

    func projection(_ plane: Plane) -> ProjectionTransform {
        let center = size.width / 2
        let hinge = size.height
        let x = plane == .window ? center : cassetteWidth / 2
        let y = plane == .window ? -hinge : top - hinge
        var transform = CATransform3DMakeTranslation(-x, plane == .spine ? -spineDepth : 0, 0)
        if plane == .spine {
            transform = CATransform3DConcat(transform, CATransform3DMakeRotation(.pi / 2, 1, 0, 0))
        }
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(0, y, 0))
        transform = CATransform3DConcat(transform, CATransform3DMakeRotation(-angle, 1, 0, 0))
        // A long focal length keeps the case steady as the hinge opens.
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / max(1, size.width * 12)
        transform = CATransform3DConcat(transform, perspective)
        transform = CATransform3DConcat(transform, CATransform3DMakeTranslation(center, hinge, 0))
        return ProjectionTransform(transform)
    }
}

/// A drag on the upright tape. Along it winds the episode, across it changes tapes.
struct TapeStroke {
    enum Axis { case seek, change }
    /// Anything quicker is a flick.
    static let flick = 0.235
    let axis: Axis
    let start: TimeInterval
    let position: Double

    init(delta: CGSize, start: TimeInterval, position: Double) {
        axis = abs(delta.width) > abs(delta.height) ? .change : .seek
        self.start = start
        self.position = position
    }

    /// The tape runs from the top reel to the bottom one, so down is forward.
    func seek(distance: CGFloat, span: CGFloat, duration: Double, end: TimeInterval) -> Double {
        let flick = end - start < Self.flick && abs(distance) >= 18
        let shift = flick ? (distance < 0 ? -15.0 : 30.0) : duration * distance / max(1, span)
        return max(0, min(duration, position + shift))
    }
}
