// Smooth cubic Bézier curved flight for agent cursors.
// Replaces flat linear panel jumps with organic perpendicular-arc cubic Bézier trajectories,
// cubic ease-in-out timing, and velocity-aligned banking tilt that levels to 0° upon arrival.
import AppKit
import Foundation

struct BezierFlight {
    let p0: NSPoint
    let c1: NSPoint
    let c2: NSPoint
    let p1: NSPoint
    let startTime: CFTimeInterval
    let duration: Double
    let distance: CGFloat

    struct Sample {
        let point: NSPoint
        let rawT: Double
        let easedT: Double
        let tangent: CGVector
        let bankTiltDegrees: Double
        let finished: Bool
    }

    /// Creates a cubic Bézier arc from `p0` to `p1` with organic perpendicular control points
    /// proportional to distance. `bowSign` (+1 or -1) gently alternates curve direction.
    static func make(
        from p0: NSPoint,
        to p1: NSPoint,
        now: CFTimeInterval,
        bowSign: CGFloat = 1.0,
        durationOverride: Double? = nil
    ) -> BezierFlight {
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let dist = hypot(dx, dy)

        if dist < 1.0 {
            return BezierFlight(
                p0: p1, c1: p1, c2: p1, p1: p1,
                startTime: now, duration: 0.001, distance: 0
            )
        }

        // Perpendicular unit normal
        var nx = -dy / dist
        var ny = dx / dist
        // Subtle upward bias when bowSign == 1 so horizontal glides arch gracefully
        if ny < 0 && bowSign > 0 {
            nx = -nx
            ny = -ny
        } else if ny > 0 && bowSign < 0 {
            nx = -nx
            ny = -ny
        }

        // Arc bow height proportional to distance, clamped for short hops and cross-screen sweeps.
        let arcHeight = min(max(dist * 0.18, 12.0), 110.0)
        // Asymmetric control points for a natural wrist-like glide
        let c1 = NSPoint(
            x: p0.x + dx * 0.30 + nx * arcHeight,
            y: p0.y + dy * 0.30 + ny * arcHeight
        )
        let c2 = NSPoint(
            x: p0.x + dx * 0.72 + nx * (arcHeight * 0.62),
            y: p0.y + dy * 0.72 + ny * (arcHeight * 0.62)
        )

        let autoDuration = min(max(0.22, 0.18 + Double(dist) / 2600.0), 0.52)
        let duration: Double
        if let override = durationOverride, override > 0 {
            duration = min(max(override, 0.06), 2.0)
        } else {
            duration = autoDuration
        }

        return BezierFlight(
            p0: p0, c1: c1, c2: c2, p1: p1,
            startTime: now, duration: duration, distance: dist
        )
    }

    /// Evaluates the cubic Bézier curve at `u ∈ [0, 1]`.
    static func cubicBezier(_ p0: NSPoint, _ c1: NSPoint, _ c2: NSPoint, _ p1: NSPoint, _ u: Double) -> NSPoint {
        let t = CGFloat(min(max(u, 0.0), 1.0))
        let mt = 1.0 - t
        let mt2 = mt * mt
        let t2 = t * t
        let a = mt2 * mt
        let b = 3.0 * mt2 * t
        let c = 3.0 * mt * t2
        let d = t2 * t
        return NSPoint(
            x: a * p0.x + b * c1.x + c * c2.x + d * p1.x,
            y: a * p0.y + b * c1.y + c * c2.y + d * p1.y
        )
    }

    /// First derivative (velocity tangent vector) of the cubic Bézier curve at `u ∈ [0, 1]`.
    static func cubicBezierDerivative(_ p0: NSPoint, _ c1: NSPoint, _ c2: NSPoint, _ p1: NSPoint, _ u: Double) -> CGVector {
        let t = CGFloat(min(max(u, 0.0), 1.0))
        let mt = 1.0 - t
        let dx = 3.0 * mt * mt * (c1.x - p0.x)
            + 6.0 * mt * t * (c2.x - c1.x)
            + 3.0 * t * t * (p1.x - c2.x)
        let dy = 3.0 * mt * mt * (c1.y - p0.y)
            + 6.0 * mt * t * (c2.y - c1.y)
            + 3.0 * t * t * (p1.y - c2.y)
        return CGVector(dx: dx, dy: dy)
    }

    /// Smooth cubic ease-in-out timing curve.
    static func easeInOut(_ t: Double) -> Double {
        let x = min(max(t, 0.0), 1.0)
        if x < 0.5 {
            return 4.0 * x * x * x
        } else {
            let f = -2.0 * x + 2.0
            return 1.0 - (f * f * f) / 2.0
        }
    }

    /// Samples the flight at timestamp `now`.
    func sample(at now: CFTimeInterval) -> Sample {
        guard distance >= 1.0, duration > 0.001 else {
            return Sample(
                point: p1, rawT: 1.0, easedT: 1.0,
                tangent: .zero, bankTiltDegrees: 0.0, finished: true
            )
        }
        let elapsed = max(0.0, now - startTime)
        let rawT = min(1.0, elapsed / duration)
        let u = Self.easeInOut(rawT)
        let pos = Self.cubicBezier(p0, c1, c2, p1, u)
        let tangent = Self.cubicBezierDerivative(p0, c1, c2, p1, u)

        // Subtle velocity-aligned banking tilt: tilts gently into horizontal motion
        // modulated by sin(pi * rawT) so takeoff and landing settle smoothly at 0°.
        let speed = hypot(Double(tangent.dx), Double(tangent.dy))
        let bank: Double
        if speed > 1e-3 && rawT < 1.0 {
            let normalizedX = Double(tangent.dx) / speed
            let envelope = sin(.pi * rawT)
            // Moving right leans slightly clockwise (+), left leans slightly counter-clockwise (-).
            let rawDeg = normalizedX * 13.5 * envelope
            bank = min(max(rawDeg, -14.0), 14.0)
        } else {
            bank = 0.0
        }

        return Sample(
            point: pos,
            rawT: rawT,
            easedT: u,
            tangent: tangent,
            bankTiltDegrees: bank,
            finished: rawT >= 1.0
        )
    }
}
