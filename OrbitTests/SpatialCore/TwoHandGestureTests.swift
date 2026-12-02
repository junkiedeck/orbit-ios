import XCTest
import simd
@testable import SpatialCore

final class TwoHandGestureTests: XCTestCase {
    func testArmsOnlyAfterBothHeld() {
        var g = TwoHandGesture()
        XCTAssertEqual(g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0), [])
        XCTAssertEqual(g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0.2), [])
        XCTAssertEqual(g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0.31), [.began])
        XCTAssertTrue(g.active)
    }

    func testOneHandReleasingResetsTheArmTimer() {
        var g = TwoHandGesture()
        _ = g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0)
        _ = g.update(SIMD2(0, 0), nil, t: 0.2)
        XCTAssertEqual(g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0.35), [], "the 0.3 s restarts after a release")
        XCTAssertEqual(g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0.66), [.began])
    }

    func testSpreadAndRotate() {
        var g = TwoHandGesture()
        _ = g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0)
        _ = g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0.4)
        let e = g.update(SIMD2(0, 0), SIMD2(0, 400), t: 0.5)
        guard case .changed(let s, let r)? = e.first else { return XCTFail("\(e)") }
        XCTAssertEqual(s, 2, accuracy: 1e-5)
        XCTAssertEqual(r, 90, accuracy: 1e-3)
        let end = g.update(nil, SIMD2(0, 400), t: 0.6)
        guard case .ended(let es, let er)? = end.first, end.count == 1 else { return XCTFail("\(end)") }
        XCTAssertEqual(es, 2, accuracy: 1e-5)
        XCTAssertEqual(er, 90, accuracy: 1e-3)
    }

    func testScaleIsClamped() {
        var g = TwoHandGesture()
        _ = g.update(SIMD2(0, 0), SIMD2(100, 0), t: 0)
        _ = g.update(SIMD2(0, 0), SIMD2(100, 0), t: 0.4)
        _ = g.update(SIMD2(0, 0), SIMD2(5000, 0), t: 0.5)
        XCTAssertEqual(g.scale, 4)
    }

    func testTooCloseNeverArms() {
        var g = TwoHandGesture()
        _ = g.update(SIMD2(0, 0), SIMD2(20, 0), t: 0)
        XCTAssertEqual(g.update(SIMD2(0, 0), SIMD2(20, 0), t: 1), [])
    }

    func testCancel() {
        var g = TwoHandGesture()
        _ = g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0)
        _ = g.update(SIMD2(0, 0), SIMD2(200, 0), t: 0.4)
        XCTAssertEqual(g.cancel(), [.cancelled])
        XCTAssertFalse(g.active)
    }
}
