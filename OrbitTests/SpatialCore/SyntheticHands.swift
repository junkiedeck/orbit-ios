import simd
@testable import SpatialCore

// Test-only hand geometry (captured-image pixels, palm length 180 px, fingers pointing up the image). These are
// unit-test inputs for the pure logic; real recorded sessions (.orbitrec) get added as fixtures next to them.

enum SyntheticHand {
    static let wrist = SIMD2<Float>(1000, 900)

    /// `curled` per finger (index, middle, ring, little). `pinch` puts the thumb tip on the index tip.
    /// `pinchGap` is the thumb-to-index distance in pixels when pinching. `rotate` turns the hand about the wrist.
    static func make(t: Double, curled: [Bool] = [false, false, false, false], pinch: Bool = false,
                     pinchGap: Float = 18, rotate: Float = 0, offset: SIMD2<Float> = .zero,
                     handedness: Handedness = .right) -> HandSample {
        var pts: [HandJoint: SIMD2<Float>] = [:]
        let mcpX: [Float] = [-45, -15, 15, 45]
        let names: [(HandJoint, HandJoint, HandJoint, HandJoint)] = [
            (.indexMCP, .indexPIP, .indexDIP, .indexTip),
            (.middleMCP, .middlePIP, .middleDIP, .middleTip),
            (.ringMCP, .ringPIP, .ringDIP, .ringTip),
            (.littleMCP, .littlePIP, .littleDIP, .littleTip),
        ]
        pts[.wrist] = .zero
        for i in 0..<4 {
            let x: Float = mcpX[i]
            let (m, p, d, tip) = names[i]
            pts[m] = SIMD2<Float>(x, -180)
            if curled[i] {
                pts[p] = SIMD2<Float>(x, -240)
                pts[d] = SIMD2<Float>(x + 4, -200)
                pts[tip] = SIMD2<Float>(x + 6, -160)
            } else {
                pts[p] = SIMD2<Float>(x, -270)
                pts[d] = SIMD2<Float>(x, -330)
                pts[tip] = SIMD2<Float>(x, -370)
            }
        }
        pts[.thumbCMC] = SIMD2<Float>(-40, -40)
        pts[.thumbMP] = SIMD2<Float>(-100, -80)
        pts[.thumbIP] = SIMD2<Float>(-140, -120)
        pts[.thumbTip] = pinch ? pts[.indexTip]! + SIMD2<Float>(-pinchGap, 0) : SIMD2<Float>(-170, -160)

        let r: Float = rotate * Float.pi / 180
        let c: Float = cos(r)
        let s: Float = sin(r)
        var out: [HandJoint: SIMD2<Float>] = [:]
        var conf: [HandJoint: Float] = [:]
        for (j, p) in pts {
            let rotated = SIMD2<Float>(p.x * c - p.y * s, p.x * s + p.y * c)
            out[j] = wrist + offset + rotated
            conf[j] = 0.9
        }
        return HandSample(timestamp: t, handedness: handedness, points: out, confidence: conf)
    }
}
