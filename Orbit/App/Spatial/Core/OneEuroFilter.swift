import Foundation
import simd

// The 1€ filter (Casiez, Roussel & Vogel, CHI 2012): a low-pass filter whose cutoff rises with speed. When the
// hand is still, a low cutoff removes jitter; when it moves fast, a high cutoff removes lag. Used on every hand
// joint and on the hand's estimated distance.

struct OneEuroFilter {
    var minCutoff: Double
    var beta: Double
    var derivativeCutoff: Double

    private var lastValue: Double?
    private var lastDerivative: Double = 0
    private var lastTime: Double?

    init(minCutoff: Double = 1.0, beta: Double = 0.0, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau: Double = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    mutating func reset() {
        lastValue = nil
        lastTime = nil
        lastDerivative = 0
    }

    /// Filters `x` sampled at time `t` (seconds). The first sample passes through unchanged.
    mutating func filter(_ x: Double, at t: Double) -> Double {
        guard let prev = lastValue, let prevT = lastTime else {
            lastValue = x
            lastTime = t
            return x
        }
        let dt: Double = max(t - prevT, 1e-4)
        let dx: Double = (x - prev) / dt
        let aD: Double = Self.alpha(cutoff: derivativeCutoff, dt: dt)
        let edx: Double = aD * dx + (1 - aD) * lastDerivative
        let cutoff: Double = minCutoff + beta * abs(edx)
        let a: Double = Self.alpha(cutoff: cutoff, dt: dt)
        let y: Double = a * x + (1 - a) * prev
        lastValue = y
        lastDerivative = edx
        lastTime = t
        return y
    }
}

/// A 1€ filter per axis for a 2D point.
struct OneEuroFilter2 {
    private var x: OneEuroFilter
    private var y: OneEuroFilter

    init(minCutoff: Double, beta: Double, derivativeCutoff: Double = 1.0) {
        x = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
        y = OneEuroFilter(minCutoff: minCutoff, beta: beta, derivativeCutoff: derivativeCutoff)
    }

    mutating func reset() {
        x.reset()
        y.reset()
    }

    mutating func filter(_ p: SIMD2<Float>, at t: Double) -> SIMD2<Float> {
        SIMD2<Float>(Float(x.filter(Double(p.x), at: t)), Float(y.filter(Double(p.y), at: t)))
    }
}

/// Smooths a whole hand: one 2D filter per joint (pixel space) and one on its distance (metres).
struct HandSmoother {
    // Tuned for captured-image pixels (1920 px wide): still hands lose jitter below ~1.5 Hz, a fast swipe
    // (~2000 px/s) opens the cutoff by ~20 Hz so the skeleton doesn't trail the hand.
    static let jointMinCutoff: Double = 1.5
    static let jointBeta: Double = 0.01
    static let depthMinCutoff: Double = 0.8
    static let depthBeta: Double = 0.6

    private var joints: [HandJoint: OneEuroFilter2] = [:]
    private var depth = OneEuroFilter(minCutoff: HandSmoother.depthMinCutoff, beta: HandSmoother.depthBeta)

    init() {}

    mutating func reset() {
        joints.removeAll()
        depth.reset()
    }

    mutating func smooth(_ sample: HandSample) -> HandSample {
        var out = sample
        for (j, p) in sample.points {
            var f = joints[j] ?? OneEuroFilter2(minCutoff: Self.jointMinCutoff, beta: Self.jointBeta)
            out.points[j] = f.filter(p, at: sample.timestamp)
            joints[j] = f
        }
        return out
    }

    mutating func smoothDepth(_ metres: Float, at t: Double) -> Float {
        Float(depth.filter(Double(metres), at: t))
    }
}
