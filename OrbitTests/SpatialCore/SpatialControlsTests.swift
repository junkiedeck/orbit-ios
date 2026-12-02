import XCTest
import simd
@testable import SpatialCore

final class SpatialControlsTests: XCTestCase {
    private let cam = PinholeCamera(fx: 1400, fy: 1400, cx: 960, cy: 720, transform: matrix_identity_float4x4,
                                    imageSize: SIMD2(1920, 1440))

    func testLayoutArcsAboveTheCentre() {
        let c = SIMD3<Float>(0, 0, -1)
        let ps = RadialLayout.positions(count: 4, center: c, right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0))
        XCTAssertEqual(ps.count, 4)
        for p in ps { XCTAssertGreaterThan(p.y, c.y + 0.04, "every item sits above the object") }
        XCTAssertLessThan(ps[0].x, ps[3].x, "items run left to right")
        XCTAssertEqual(ps[0].x, -ps[3].x, accuracy: 1e-5)
        XCTAssertEqual(ps[1].y, ps[2].y, accuracy: 1e-5)
    }

    func testHoverPicksTheNearestProjectedItem() {
        let ps = RadialLayout.positions(count: 4, center: SIMD3(0, 0, -1), right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0))
        let target = cam.project(ps[2])!.pixel
        XCTAssertEqual(RadialLayout.hover(pixel: target + SIMD2(6, -4), items: ps, camera: cam, radius: 60), 2)
        XCTAssertNil(RadialLayout.hover(pixel: SIMD2(10, 10), items: ps, camera: cam, radius: 60))
    }

    func testRollDialSnapsClampsAndReportsDetents() {
        var dial = RollDial(value: 0.30, min: 0.10, max: 1.0, perDegree: 0.01, detent: 0.05)
        XCTAssertFalse(dial.update(roll: 1))                          // 0.31 snaps back to 0.30
        XCTAssertEqual(dial.value, 0.30, accuracy: 1e-5)
        XCTAssertTrue(dial.update(roll: 6))                           // 0.36 → 0.35
        XCTAssertEqual(dial.value, 0.35, accuracy: 1e-5)
        _ = dial.update(roll: 200)
        XCTAssertEqual(dial.value, 1.0, accuracy: 1e-5)
        _ = dial.update(roll: -200)
        XCTAssertEqual(dial.value, 0.10, accuracy: 1e-5)
    }

    func testZoneMembership() {
        let c = SIMD3<Float>(0, 0, -1)
        let members = ZoneCheck.members(center: c, radius: 0.3,
                                        locks: [("L2", SIMD3(0.2, 0.5, -1.1)), ("L3", SIMD3(0.5, 0, -1))],
                                        hands: [("R", SIMD3(0.1, 0.1, -1)), ("L", SIMD3(0, 0.6, -1))])
        XCTAssertEqual(members, [ZoneCheck.Member(id: "L2", estimated: false), ZoneCheck.Member(id: "R", estimated: true)])
    }
}
