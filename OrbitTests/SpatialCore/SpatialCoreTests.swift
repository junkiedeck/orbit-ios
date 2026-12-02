import Foundation
import XCTest
import simd
@testable import SpatialCore

final class OneEuroFilterTests: XCTestCase {
    func testFirstSamplePassesThroughAndConstantStaysConstant() {
        var f = OneEuroFilter(minCutoff: 1, beta: 0)
        XCTAssertEqual(f.filter(5, at: 0), 5)
        for i in 1...30 {
            XCTAssertEqual(f.filter(5, at: Double(i) / 30), 5, accuracy: 1e-9)
        }
    }

    func testJitterIsReduced() {
        var f = OneEuroFilter(minCutoff: HandSmoother.jointMinCutoff, beta: HandSmoother.jointBeta)
        var rng = SplitMix(seed: 7)
        var inDev: Double = 0
        var outDev: Double = 0
        for i in 0..<300 {
            let noisy: Double = 500 + (rng.unit() - 0.5) * 8      // ±4 px of Vision-style jitter
            let y: Double = f.filter(noisy, at: Double(i) / 30)
            if i > 30 {
                inDev += abs(noisy - 500)
                outDev += abs(y - 500)
            }
        }
        // At 30 Hz a 1.5 Hz cutoff gives α ≈ 0.24; an EMA keeps √(α/(2−α)) ≈ 0.37 of white noise. Measured on CI
        // (2026-12-01): 0.36. The bound leaves room for the small cutoff lift beta adds on noise.
        XCTAssertLessThan(outDev, inDev * 0.45, "a still hand should lose most of its jitter")
    }

    func testBetaCutsLagOnFastMotion() {
        var slow = OneEuroFilter(minCutoff: 1.5, beta: 0)
        var adaptive = OneEuroFilter(minCutoff: 1.5, beta: 0.01)
        var lagSlow: Double = 0
        var lagAdaptive: Double = 0
        for i in 0..<60 {
            let t: Double = Double(i) / 30
            let x: Double = 2000 * t                                  // a 2000 px/s swipe
            lagSlow = x - slow.filter(x, at: t)
            lagAdaptive = x - adaptive.filter(x, at: t)
        }
        XCTAssertLessThan(lagAdaptive, lagSlow * 0.3)
    }
}

final class CameraGeometryTests: XCTestCase {
    private func camera(_ transform: simd_float4x4 = matrix_identity_float4x4) -> PinholeCamera {
        PinholeCamera(fx: 1400, fy: 1400, cx: 960, cy: 720, transform: transform, imageSize: SIMD2<Float>(1920, 1440))
    }

    private func turned(_ degrees: Float, axis: SIMD3<Float>, at p: SIMD3<Float>) -> simd_float4x4 {
        var m = simd_float4x4(simd_quatf(angle: degrees * Float.pi / 180, axis: simd_normalize(axis)))
        m.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
        return m
    }

    func testPrincipalPointLooksDownMinusZ() {
        let r = camera().ray(pixel: SIMD2<Float>(960, 720))
        XCTAssertEqual(r.direction.x, 0, accuracy: 1e-5)
        XCTAssertEqual(r.direction.y, 0, accuracy: 1e-5)
        XCTAssertEqual(r.direction.z, -1, accuracy: 1e-5)
    }

    func testImageYDownIsCameraYDown() {
        let p = camera().cameraPoint(pixel: SIMD2<Float>(960, 1000), depth: 1)
        XCTAssertLessThan(p.y, 0)
    }

    func testProjectInvertsUnprojectUnderAnyPose() {
        let cams: [PinholeCamera] = [
            camera(),
            camera(turned(35, axis: SIMD3<Float>(0, 1, 0), at: SIMD3<Float>(0.4, 1.2, -0.3))),
            camera(turned(-70, axis: SIMD3<Float>(1, 0.3, 0.2), at: SIMD3<Float>(-2, 0.1, 3))),
        ]
        let pixels: [SIMD2<Float>] = [SIMD2(10, 10), SIMD2(960, 720), SIMD2(1900, 1400), SIMD2(300, 1200)]
        for cam in cams {
            for px in pixels {
                for depth: Float in [0.2, 0.75, 4] {
                    let w = cam.worldPoint(pixel: px, depth: depth)
                    guard let back = cam.project(w) else { return XCTFail("point behind the camera") }
                    XCTAssertEqual(back.pixel.x, px.x, accuracy: 0.05)
                    XCTAssertEqual(back.pixel.y, px.y, accuracy: 0.05)
                    XCTAssertEqual(back.depth, depth, accuracy: 1e-4)
                }
            }
        }
    }

    func testPointsBehindTheCameraDoNotProject() {
        XCTAssertNil(camera().project(SIMD3<Float>(0, 0, 1)))
    }

    func testVisionPortraitMapping() {
        let size = SIMD2<Float>(1920, 1440)
        let centre = SpatialImageMap.rawPixel(fromVisionPortrait: SIMD2(0.5, 0.5), imageSize: size)
        XCTAssertEqual(centre, SIMD2(960, 720))
        // Upright bottom-left is the raw image's bottom-right: rotating raw 90° clockwise carries it there.
        XCTAssertEqual(SpatialImageMap.rawPixel(fromVisionPortrait: SIMD2(0, 0), imageSize: size), SIMD2(1920, 1440))
        // Upright top-left (Vision (0, 1)) is raw bottom-left.
        XCTAssertEqual(SpatialImageMap.rawPixel(fromVisionPortrait: SIMD2(0, 1), imageSize: size), SIMD2(0, 1440))
    }

    func testVisionMappingRoundTrips() {
        let size = SIMD2<Float>(1920, 1440)
        for v in [SIMD2<Float>(0.1, 0.9), SIMD2<Float>(0.5, 0.25), SIMD2<Float>(0.77, 0.03)] {
            let back = SpatialImageMap.visionPortrait(fromRawPixel: SpatialImageMap.rawPixel(fromVisionPortrait: v, imageSize: size),
                                                      imageSize: size)
            XCTAssertEqual(back.x, v.x, accuracy: 1e-5)
            XCTAssertEqual(back.y, v.y, accuracy: 1e-5)
        }
    }

    func testRayPlaneIntersection() {
        let hit = SpatialGeometry.intersect(rayOrigin: SIMD3(0, 1.5, 0), direction: simd_normalize(SIMD3(0, -1, -1)),
                                            planePoint: SIMD3(0, 0, 0), normal: SIMD3(0, 1, 0))
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.z, -1.5, accuracy: 1e-4)
        XCTAssertNil(SpatialGeometry.intersect(rayOrigin: SIMD3(0, 1, 0), direction: SIMD3(0, 1, 0),
                                               planePoint: .zero, normal: SIMD3(0, 1, 0)))
    }
}

final class HandDepthTests: XCTestCase {
    func testPalmSizeGivesDistance() {
        let hand = SyntheticHand.make(t: 0)
        // wrist→middle knuckle is ~180.6 px; 1400 px focal × 8.3 cm / 180.6 px ≈ 0.64 m, but the least
        // foreshortened segment wins, so the answer is the minimum over the rigid segments.
        guard let d = HandDepth.estimate(hand, focal: 1400) else { return XCTFail("no estimate") }
        XCTAssertGreaterThan(d, 0.4)
        XCTAssertLessThan(d, 0.7)
    }

    func testFartherHandsLookSmaller() {
        let near = SyntheticHand.make(t: 0)
        var far = near
        for (j, p) in near.points { far.points[j] = SyntheticHand.wrist + (p - SyntheticHand.wrist) * 0.5 }
        let dn = HandDepth.estimate(near, focal: 1400)!
        let df = HandDepth.estimate(far, focal: 1400)!
        XCTAssertEqual(df / dn, 2, accuracy: 0.01)
    }
}

final class GestureEngineTests: XCTestCase {
    private func run(_ engine: inout GestureEngine, _ samples: [HandSample]) -> [GestureEvent] {
        samples.flatMap { engine.update($0) }
    }

    private func frames(from t0: Double, count: Int, _ make: (Double) -> HandSample) -> [HandSample] {
        (0..<count).map { make(t0 + Double($0) / 30) }
    }

    func testOpenPalmAfterDwellOnly() {
        var g = GestureEngine()
        let first = g.update(SyntheticHand.make(t: 0))
        XCTAssertFalse(first.contains(.poseChanged(.openPalm)), "a pose needs to persist before it counts")
        let later = run(&g, frames(from: 1.0 / 30, count: 6) { SyntheticHand.make(t: $0) })
        XCTAssertTrue(later.contains(.poseChanged(.openPalm)))
        XCTAssertEqual(g.pose, .openPalm)
    }

    func testFistAndPoint() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 8) { SyntheticHand.make(t: $0, curled: [true, true, true, true]) })
        XCTAssertEqual(g.pose, .fist)
        _ = run(&g, frames(from: 1, count: 8) { SyntheticHand.make(t: $0, curled: [false, true, true, true]) })
        XCTAssertEqual(g.pose, .point)
    }

    func testPinchLifecycle() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 5) { SyntheticHand.make(t: $0) })
        let one = g.update(SyntheticHand.make(t: 0.2, pinch: true))
        XCTAssertTrue(one.isEmpty || !one.contains { if case .pinchBegan = $0 { return true }; return false },
                      "one closed frame is not a pinch")
        let two = g.update(SyntheticHand.make(t: 0.233, pinch: true))
        XCTAssertTrue(two.contains { if case .pinchBegan = $0 { return true }; return false })
        XCTAssertTrue(g.pinching)

        let hold = run(&g, frames(from: 0.27, count: 12) { SyntheticHand.make(t: $0, pinch: true) })
        XCTAssertTrue(hold.contains { if case .pinchHeld = $0 { return true }; return false })
        XCTAssertTrue(g.pinchHeld)

        let open1 = g.update(SyntheticHand.make(t: 0.7, pinch: true, pinchGap: 120))
        XCTAssertFalse(open1.contains { if case .pinchEnded = $0 { return true }; return false })
        let open2 = g.update(SyntheticHand.make(t: 0.733, pinch: true, pinchGap: 120))
        XCTAssertTrue(open2.contains { if case .pinchEnded = $0 { return true }; return false })
        XCTAssertFalse(g.pinching)
    }

    func testHysteresisStopsFlicker() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 3) { SyntheticHand.make(t: $0, pinch: true) })
        XCTAssertTrue(g.pinching)
        // Fingers drift between the enter (0.28) and exit (0.42) ratios: still one pinch, no end, no re-begin.
        let drift = run(&g, frames(from: 0.1, count: 40) { t in
            SyntheticHand.make(t: t, pinch: true, pinchGap: Int(t * 30) % 2 == 0 ? 55 : 72)
        })
        XCTAssertFalse(drift.contains { if case .pinchEnded = $0 { return true }; return false })
        XCTAssertFalse(drift.contains { if case .pinchBegan = $0 { return true }; return false })
        XCTAssertTrue(g.pinching)
    }

    func testSingleOutlierDoesNotRelease() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 3) { SyntheticHand.make(t: $0, pinch: true) })
        let blip = g.update(SyntheticHand.make(t: 0.2, pinch: true, pinchGap: 150))
        let back = g.update(SyntheticHand.make(t: 0.233, pinch: true))
        XCTAssertFalse((blip + back).contains { if case .pinchEnded = $0 { return true }; return false })
        XCTAssertTrue(g.pinching)
    }

    func testPosesAreLockedOutDuringPinch() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 3) { SyntheticHand.make(t: $0, pinch: true) })
        let ev = run(&g, frames(from: 0.1, count: 10) { SyntheticHand.make(t: $0, curled: [false, true, true, true], pinch: true) })
        XCTAssertFalse(ev.contains { if case .poseChanged = $0 { return true }; return false })
    }

    func testLosingTheHandCancelsThePinch() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 3) { SyntheticHand.make(t: $0, pinch: true) })
        XCTAssertTrue(g.missing(at: 0.1).isEmpty, "a short dropout is not a loss")
        XCTAssertEqual(g.missing(at: 0.5), [.pinchCancelled])
        XCTAssertFalse(g.pinching)
    }

    func testWristRollIsTrackedDuringPinch() {
        var g = GestureEngine()
        _ = run(&g, frames(from: 0, count: 3) { SyntheticHand.make(t: $0, pinch: true) })
        var last: Float = 0
        for i in 1...20 {
            _ = g.update(SyntheticHand.make(t: 0.1 + Double(i) / 30, pinch: true, rotate: Float(i) * 3))
            XCTAssertGreaterThanOrEqual(g.roll, last - 0.01)
            last = g.roll
        }
        XCTAssertEqual(g.roll, 60, accuracy: 1)
        XCTAssertEqual(GestureEngine.wrap(350), -10, accuracy: 1e-4)
        XCTAssertEqual(GestureEngine.wrap(-190), 170, accuracy: 1e-4)
    }

    func testNoFalsePinchesFromOrdinaryMovement() {
        // Open hand, point and fist, moving and turning around the frame: never a pinch.
        var g = GestureEngine()
        var rng = SplitMix(seed: 3)
        var pinches = 0
        for i in 0..<1800 {                                            // one minute at 30 Hz
            let t: Double = Double(i) / 30
            let phase: Int = (i / 90) % 3
            let curled: [Bool] = phase == 0 ? [false, false, false, false]
                : phase == 1 ? [false, true, true, true] : [true, true, true, true]
            let wobble = SIMD2<Float>(Float(rng.unit() - 0.5) * 6, Float(rng.unit() - 0.5) * 6)
            let s = SyntheticHand.make(t: t, curled: curled, rotate: Float(sin(t) * 40),
                                       offset: SIMD2<Float>(Float(sin(t * 0.7) * 300), Float(cos(t * 0.5) * 200)) + wobble)
            for e in g.update(s) { if case .pinchBegan = e { pinches += 1 } }
        }
        XCTAssertEqual(pinches, 0)
    }
}

final class RuntimeTests: XCTestCase {
    func testRateMeter() {
        var m = RateMeter(window: 1)
        for i in 0..<120 { m.tick(Double(i) / 60) }
        XCTAssertEqual(m.rate(now: 119.0 / 60), 60, accuracy: 1.5)
    }

    func testThermalLadder() {
        XCTAssertEqual(SpatialLoad.forThermal(0), .full)
        XCTAssertEqual(SpatialLoad.forThermal(1), .reduced)
        XCTAssertEqual(SpatialLoad.forThermal(2), .minimal)
        XCTAssertEqual(SpatialLoad.forThermal(3), .survival)
        XCTAssertNil(SpatialLoad.survival.handInterval)
        XCTAssertLessThan(SpatialLoad.full.handInterval!, SpatialLoad.minimal.handInterval!)
    }

    func testNearestPinUsesProjection() {
        var world = SpatialWorld()
        let a = SpatialPin(id: UUID(), name: world.nextName(), position: SIMD3(0, 0, -1), provenance: .arkitTracked, created: 0)
        let b = SpatialPin(id: UUID(), name: world.nextName(), position: SIMD3(0.3, 0, -1), provenance: .arkitTracked, created: 0)
        world.add(a)
        world.add(b)
        let cam = PinholeCamera(fx: 1400, fy: 1400, cx: 960, cy: 720, transform: matrix_identity_float4x4,
                                imageSize: SIMD2(1920, 1440))
        XCTAssertEqual(world.nearest(to: SIMD2(965, 722), camera: cam, radius: 60)?.id, a.id)
        XCTAssertEqual(world.nearest(to: SIMD2(960 + 420, 720), camera: cam, radius: 60)?.id, b.id)
        XCTAssertNil(world.nearest(to: SIMD2(100, 100), camera: cam, radius: 60))
        XCTAssertEqual(b.name, "Pin 2")
        let newID = UUID()
        world.rekey(a.id, to: newID)
        XCTAssertEqual(world.pins.first?.name, "Pin 1")
        XCTAssertEqual(world.pins.first?.id, newID)
    }

    func testRecordRoundTrips() throws {
        let hand = SyntheticHand.make(t: 1.5, pinch: true)
        let rec = SpatialFrameRecord(t: 1.5, camera: Array(repeating: 0, count: 16), intrinsics: [1400, 1400, 960, 720],
                                     imageSize: [1920, 1440], tracking: "normal", mapping: "mapped", featurePoints: 212,
                                     hands: [hand], gestures: ["right:pinch"], frame: "f000015.jpg")
        let data = try JSONEncoder().encode(rec)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"thumbTip\""), "joints are encoded by name")
        XCTAssertEqual(try JSONDecoder().decode(SpatialFrameRecord.self, from: data), rec)
    }

    func testProvenanceLabels() {
        XCTAssertTrue(Provenance.arkitTracked.isMeasured)
        XCTAssertTrue(Provenance.triangulated.isMeasured)
        XCTAssertFalse(Provenance.modelEstimated.isMeasured)
        XCTAssertFalse(Provenance.predicted(horizon: 0.2).isMeasured)
        XCTAssertEqual(Provenance.predicted(horizon: 0.25).shortLabel, "predicted +250 ms")
    }
}

/// Deterministic test noise.
struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }

    // MARK: latency percentiles

    func testLatencyPercentilesNearestRank() {
        var m = LatencyMeter()
        XCTAssertNil(m.p50)
        XCTAssertEqual(m.label, "—")
        for v in 1...100 { m.add(ms: Double(v)) }
        XCTAssertEqual(m.p50, 50)
        XCTAssertEqual(m.p95, 95)
        XCTAssertEqual(m.percentile(1.0), 100)
        XCTAssertEqual(m.label, "p50 50 / p95 95 ms")
    }

    func testLatencyWindowKeepsOnlyRecent() {
        var m = LatencyMeter()
        m.capacity = 10
        for _ in 0..<50 { m.add(ms: 500) }          // an old spike...
        for _ in 0..<10 { m.add(ms: 10) }           // ...rolls out of the window
        XCTAssertEqual(m.windowCount, 10)
        XCTAssertEqual(m.p95, 10)
        XCTAssertEqual(m.samples, 60)
    }

    func testLatencyRejectsGarbage() {
        var m = LatencyMeter()
        m.add(ms: -.infinity)
        m.add(ms: .nan)
        m.add(ms: -3)
        XCTAssertEqual(m.samples, 0)
    }
}
