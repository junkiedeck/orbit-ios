import XCTest
import simd
@testable import SpatialCore

final class SpatialLockTests: XCTestCase {
    func testKalmanLearnsConstantVelocity() {
        var k = KalmanCV3(position: SIMD3(0, 0, -1))
        var rng = SplitMix(seed: 11)
        for i in 1...60 {
            let t: Float = Float(i) / 30
            k.predict(dt: 1.0 / 30)
            let truth = SIMD3<Float>(0.3 * t, 0, -1)                 // 30 cm/s to the right
            let noise = SIMD3<Float>(Float(rng.unit() - 0.5), Float(rng.unit() - 0.5), Float(rng.unit() - 0.5)) * 0.02
            k.update(truth + noise, r: 0.0009)
        }
        XCTAssertEqual(k.velocity.x, 0.3, accuracy: 0.06)
        XCTAssertEqual(k.velocity.y, 0, accuracy: 0.06)
        XCTAssertEqual(k.position.x, 0.6, accuracy: 0.03)
        XCTAssertEqual(k.extrapolate(0.5).x, 0.75, accuracy: 0.05)
    }

    func testGateRejectsATeleport() {
        var track = SpatialLockTrack(name: "Lock 1", position: SIMD3(0, 0, -1), t: 0)
        for i in 1...20 { track.observe(SIMD3(0, 0, -1), t: Double(i) / 30) }
        XCTAssertEqual(track.state, .locked)
        XCTAssertFalse(track.observe(SIMD3(1.5, 0, -1), t: 21.0 / 30), "a 1.5 m jump in one frame is another object")
        XCTAssertEqual(track.filter.position.x, 0, accuracy: 0.01)
    }

    func testStateMachineThroughOcclusion() {
        var track = SpatialLockTrack(name: "Lock 1", position: SIMD3(0, 0, -1), t: 0)
        var t: Double = 0
        for i in 1...30 {
            t = Double(i) / 30
            track.observe(SIMD3(Float(t) * 0.4, 0, -1), t: t)          // moving at 40 cm/s
        }
        XCTAssertEqual(track.state, .moving)
        track.miss(t: t + 0.05)
        XCTAssertEqual(track.state, .moving, "a single missed frame changes nothing")
        track.miss(t: t + 0.3)
        XCTAssertEqual(track.state, .predicting)
        track.miss(t: t + 1.2)
        XCTAssertEqual(track.state, .reacquiring)
        track.reacquire(SIMD3(0.9, 0, -1), t: t + 1.5)
        XCTAssertEqual(track.state, .locked)
        track.miss(t: t + 1.5 + 9)
        XCTAssertEqual(track.state, .lost)
    }

    func testStillTargetIsOccludedNotPredicting() {
        var track = SpatialLockTrack(name: "Lock 1", position: SIMD3(0, 0, -1), t: 0)
        for i in 1...20 { track.observe(SIMD3(0, 0, -1), t: Double(i) / 30) }
        track.miss(t: 20.0 / 30 + 0.4)
        XCTAssertEqual(track.state, .occluded)
    }

    func testPredictionsAreBoundedAndLabelled() {
        var track = SpatialLockTrack(name: "Lock 1", position: SIMD3(0, 0, -1), t: 0)
        for i in 1...30 { track.observe(SIMD3(Float(i) / 30 * 0.5, 0, -1), t: Double(i) / 30) }
        let last: Double = 1.0
        track.miss(t: last + 0.4)
        guard let e = track.estimate(at: last + 0.4) else { return XCTFail("expected a prediction") }
        if case .predicted(let h) = e.provenance {
            XCTAssertEqual(h, 0.4, accuracy: 1e-6)
        } else {
            XCTFail("a prediction must be labelled as one")
        }
        XCTAssertEqual(e.value.x, 0.5 + 0.5 * 0.4, accuracy: 0.06)
        XCTAssertFalse(e.provenance.isMeasured)
        XCTAssertNil(track.estimate(at: last + 1.5), "nothing is shown past the horizon")
    }

    func testObservedEstimateIsTracked() {
        var track = SpatialLockTrack(name: "Lock 1", position: SIMD3(0, 0, -1), t: 0)
        track.observe(SIMD3(0, 0, -1), t: 0.033)
        XCTAssertEqual(track.estimate(at: 0.04)?.provenance, .arkitTracked)
    }

    func testAppearanceGateLearnsItsOwnScale() {
        var g = AppearanceGate()
        XCTAssertFalse(g.accepts(0.0), "no baseline yet: never accept")
        for d: Float in [0.20, 0.25, 0.22, 0.30, 0.24] { g.learn(d) }
        XCTAssertTrue(g.accepts(0.4))
        XCTAssertFalse(g.accepts(1.2), "a different object is far outside the learnt spread")

        var big = AppearanceGate()
        for d: Float in [12, 15, 14] { big.learn(d) }             // another Vision revision's scale
        XCTAssertTrue(big.accepts(25))
        XCTAssertFalse(big.accepts(60))
    }

    func testTrailIsBounded() {
        var track = SpatialLockTrack(name: "Lock 1", position: .zero, t: 0)
        for i in 1...200 { track.observe(SIMD3(Float(i) * 0.001, 0, 0), t: Double(i) / 30) }
        XCTAssertEqual(track.trail.count, track.config.trailLength)
    }
}
