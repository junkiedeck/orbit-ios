import XCTest
import simd
@testable import SpatialCore

final class SpatialDepthTests: XCTestCase {
    private func points(_ n: Int, seed: UInt64, noise: Float = 0.01, outliers: Float = 0,
                        value: (Float) -> Float) -> [DepthCorrespondence] {
        var rng = SplitMix(seed: seed)
        return (0..<n).map { _ -> DepthCorrespondence in
            let z: Float = 0.3 + Float(rng.unit()) * 3.7
            var v: Float = value(z) * (1 + (Float(rng.unit()) - 0.5) * 2 * noise)
            if Float(rng.unit()) < outliers { v = Float(rng.unit()) * 8 }
            return DepthCorrespondence(value: v, depth: z)
        }
    }

    func testBilinearSampling() {
        let m = DepthMap(width: 2, height: 2, values: [0, 1, 2, 3], orientation: .raw)
        XCTAssertEqual(m.sample(u: 0.5, v: 0.5)!, 1.5, accuracy: 1e-6)
        XCTAssertEqual(m.sample(u: 1, v: 0)!, 1, accuracy: 1e-6)
        XCTAssertNil(m.sample(u: 1.2, v: 0))
    }

    func testPortraitMappingMatchesVisionUpright() {
        let size = SIMD2<Float>(1920, 1440)
        let px = SIMD2<Float>(480, 360)                                  // raw (0.25, 0.25)
        let uv = DepthOrientation.portrait.mapUV(rawPixel: px, imageSize: size)
        let vision = SpatialImageMap.visionPortrait(fromRawPixel: px, imageSize: size)
        XCTAssertEqual(uv.x, vision.x, accuracy: 1e-6)                   // same x
        XCTAssertEqual(uv.y, 1 - vision.y, accuracy: 1e-6)               // Vision's y is bottom-up
        XCTAssertEqual(DepthOrientation.raw.mapUV(rawPixel: px, imageSize: size), SIMD2(0.25, 0.25))
    }

    func testRecoversInverseDepth() {
        let pts = points(200, seed: 1) { z in 2.0 / z + 0.1 }
        guard let f = DepthFitter.best(pts) else { return XCTFail("no fit") }
        XCTAssertEqual(f.kind, .inverse)
        XCTAssertLessThan(f.heldOutError, 0.03)
        XCTAssertTrue(f.usable)
        XCTAssertEqual(f.depth(2.0 / 1.5 + 0.1)!, 1.5, accuracy: 0.05)
    }

    func testRecoversDirectDepth() {
        let pts = points(200, seed: 2) { z in 0.5 * z - 0.1 }
        guard let f = DepthFitter.best(pts) else { return XCTFail("no fit") }
        XCTAssertEqual(f.kind, .direct)
        XCTAssertLessThan(f.heldOutError, 0.03)
    }

    func testRobustToOutliers() {
        let pts = points(240, seed: 3, outliers: 0.2) { z in 3.0 / z }
        guard let f = DepthFitter.best(pts) else { return XCTFail("no fit") }
        XCTAssertLessThan(f.heldOutError, 0.08, "a fifth of the points are garbage; the median error stays low")
        XCTAssertGreaterThan(f.inlierRate, 0.65)
    }

    func testGarbageIsNotUsable() {
        let pts = points(200, seed: 4, outliers: 1.0) { z in z }
        if let f = DepthFitter.best(pts) {
            XCTAssertFalse(f.usable, "unrelated values must not pass as metric depth")
        }
    }

    func testTooFewPoints() {
        XCTAssertNil(DepthFitter.best(points(10, seed: 5) { z in 1 / z }))
    }

    func testOrientationTrialPicksTheBetter() {
        var trial = OrientationTrial()
        for _ in 0..<8 {
            let o = trial.next
            trial.record(o, error: o == .raw ? 0.20 : 0.08)
            let o2 = trial.next
            trial.record(o2, error: o2 == .raw ? 0.20 : 0.08)
        }
        XCTAssertEqual(trial.chosen, .portrait)
        XCTAssertEqual(trial.next, .portrait)
    }

    func testBenchmark() {
        var b = DepthBenchmark()
        b.add(estimated: 1.1, reference: 1.0)
        b.add(estimated: 0.95, reference: 1.0)
        b.add(estimated: 2.0, reference: 2.0)
        XCTAssertEqual(b.median!, 0.05, accuracy: 1e-5)
        XCTAssertEqual(b.p90!, 0.05, accuracy: 0.051)
    }

    func testRayMeetsWallFromAMovedCamera() {
        // The map was made by a camera at the origin looking down -z at a wall 2 m away (inverse depth 0.5).
        let cam = PinholeCamera(fx: 1000, fy: 1000, cx: 960, cy: 720, transform: matrix_identity_float4x4,
                                imageSize: SIMD2<Float>(1920, 1440))
        let map = DepthMap(width: 4, height: 4, values: [Float](repeating: 0.5, count: 16), orientation: .raw)
        let fit = DepthFit(kind: .inverse, s: 1, t: 0, heldOutError: 0.02, inlierRate: 1, count: 100)
        // The ray comes from a point 30 cm to the right, aimed slightly left.
        let hit = DepthRay.intersect(origin: SIMD3<Float>(0.3, 0, 0), direction: SIMD3<Float>(-0.1, 0, -1),
                                     camera: cam, map: map, fit: fit)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.z, -2, accuracy: 0.02)
        XCTAssertEqual(hit!.x, 0.1, accuracy: 0.01)
    }

    func testRayBeyondReachFindsNothing() {
        let cam = PinholeCamera(fx: 1000, fy: 1000, cx: 960, cy: 720, transform: matrix_identity_float4x4,
                                imageSize: SIMD2<Float>(1920, 1440))
        let map = DepthMap(width: 4, height: 4, values: [Float](repeating: 1.0 / 8, count: 16), orientation: .raw)
        let fit = DepthFit(kind: .inverse, s: 1, t: 0, heldOutError: 0.02, inlierRate: 1, count: 100)
        XCTAssertNil(DepthRay.intersect(origin: .zero, direction: SIMD3<Float>(0, 0, -1), camera: cam, map: map, fit: fit))
    }
}
