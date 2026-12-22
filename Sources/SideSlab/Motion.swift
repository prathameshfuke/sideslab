import CoreGraphics

/// Damped spring that can be grabbed mid-flight without losing position or speed.
struct Spring {
    var value: CGFloat
    var velocity: CGFloat = 0
    var target: CGFloat
    var stiffness: CGFloat = 260
    var damping: CGFloat = 24

    init(_ value: CGFloat) {
        self.value = value
        self.target = value
    }

    /// `tolerance` is in the unit of `value`. Returns true once at rest.
    mutating func step(_ dt: CGFloat, tolerance: CGFloat) -> Bool {
        // Small substeps keep the motion identical at 60 and 120 Hz.
        var left = min(dt, 0.05)
        while left > 0 {
            let h = min(left, 1.0 / 240)
            velocity += ((target - value) * stiffness - velocity * damping) * h
            value += velocity * h
            left -= h
        }
        if abs(target - value) < tolerance, abs(velocity) < tolerance * 10 {
            snap(to: target)
            return true
        }
        return false
    }

    /// `ratio` 1 stops dead on the target, lower values overshoot.
    mutating func tune(stiffness: CGFloat, ratio: CGFloat) {
        self.stiffness = stiffness
        damping = 2 * ratio * stiffness.squareRoot()
    }

    mutating func snap(to x: CGFloat) {
        value = x
        target = x
        velocity = 0
    }
}

enum Swipe {
    /// Finger travel in the direction that opens the notch. Positive opens.
    /// `dx` is rightward and `dy` is downward finger movement.
    static func opening(_ side: Side, dx: CGFloat, dy: CGFloat) -> CGFloat {
        switch side {
        case .left: return dx
        case .right: return -dx
        case .top: return dy
        case .bottom: return -dy
        }
    }

    /// Where to settle when the fingers lift. A quick flick beats position.
    static func target(progress: CGFloat, velocity: CGFloat) -> CGFloat {
        progress + velocity * 0.12 > 0.5 ? 1 : 0
    }

    /// Follows the finger from 0 to 1, then resists.
    static func drag(_ progress: CGFloat, by delta: CGFloat) -> CGFloat {
        let next = progress + delta
        if next <= 0 { return 0 }
        if next <= 1 { return next }
        return progress > 1 ? progress + delta * 0.2 : 1 + (next - 1) * 0.2
    }
}
