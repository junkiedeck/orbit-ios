import Foundation
import simd
import XCTest
@testable import SpatialCore

// ORBIT 3.0 #4 Find Anything: photo-to-camera pixels, box centres, and the marker or edge arrow.

final class FindMathTests: XCTestCase {
    private let size = SIMD2<Float>(1920, 1440)                 // the camera's landscape picture

    func testPortraitPhotoPointsMapBackToTheCameraPicture() {
        // The photo is the picture turned 90 degrees clockwise: the picture's top-left corner is the photo's top right.
        XCTAssertEqual(FindMath.nativePixel(portrait: SIMD2(1, 0), imageSize: size), SIMD2(0, 0))
        XCTAssertEqual(FindMath.nativePixel(portrait: SIMD2(0, 0), imageSize: size), SIMD2(0, 1440))
        XCTAssertEqual(FindMath.nativePixel(portrait: SIMD2(1, 1), imageSize: size), SIMD2(1920, 0))
        XCTAssertEqual(FindMath.nativePixel(portrait: SIMD2(0.5, 0.5), imageSize: size), SIMD2(960, 720))
        // the top of the photo (what's ahead and up when held upright) is the left of the picture
        XCTAssertEqual(FindMath.nativePixel(portrait: SIMD2(0.5, 0), imageSize: size).x, 0)
    }

    func testBoxCentres() {
        XCTAssertEqual(FindMath.centre([0.2, 0.4, 0.4, 0.8]), SIMD2(0.3, 0.6))
        XCTAssertNil(FindMath.centre([0.2, 0.4, 0.4]))                       // not a box
        XCTAssertNil(FindMath.centre([0.5, 0.5, 0.4, 0.8]))                  // inside out
        XCTAssertNil(FindMath.centre([.nan, 0, 1, 1]))
        XCTAssertNil(FindMath.centre([1.2, 1.2, 1.6, 1.6]))                  // off the photo
    }

    func testAThingInViewGetsAMarkerOnIt() {
        let view = SIMD2<Float>(390, 844)
        let p = FindMath.pointer(projected: SIMD3(200, 400, 0.98), viewSize: view, margin: 40, metres: 2)
        XCTAssertEqual(p?.onScreen, true)
        XCTAssertEqual(p?.point, SIMD2(200, 400))
        XCTAssertEqual(p?.metres, 2)
    }

    func testAThingOffToTheSideGetsAnArrowAtThatEdge() throws {
        let view = SIMD2<Float>(390, 844)
        let right = try XCTUnwrap(FindMath.pointer(projected: SIMD3(900, 422, 0.98), viewSize: view, margin: 40, metres: 3))
        XCTAssertFalse(right.onScreen)
        XCTAssertEqual(right.point.x, 350, accuracy: 0.01)                  // the right edge, inset by the margin
        XCTAssertEqual(right.point.y, 422, accuracy: 0.01)
        XCTAssertEqual(right.angle, 0, accuracy: 1e-4)                       // pointing right
        let above = try XCTUnwrap(FindMath.pointer(projected: SIMD3(195, -2000, 0.98), viewSize: view, margin: 40, metres: 3))
        XCTAssertEqual(above.point.y, 40, accuracy: 0.01)
        XCTAssertEqual(above.angle, -.pi / 2, accuracy: 1e-4)                // pointing up
    }

    func testAThingBehindYouPointsTheOtherWay() throws {
        let view = SIMD2<Float>(390, 844)
        // behind the camera SceneKit mirrors it: projected to the right means it's behind you on the left
        let p = try XCTUnwrap(FindMath.pointer(projected: SIMD3(300, 422, 1.02), viewSize: view, margin: 40, metres: 4))
        XCTAssertFalse(p.onScreen)
        XCTAssertEqual(p.point.x, 40, accuracy: 0.01)
        XCTAssertEqual(abs(p.angle), .pi, accuracy: 1e-4)                    // pointing left
        let dead = try XCTUnwrap(FindMath.pointer(projected: SIMD3(195, 422, 1.5), viewSize: view, margin: 40, metres: 4))
        XCTAssertEqual(dead.angle, .pi / 2, accuracy: 1e-4)                  // dead behind: down, turn around
        XCTAssertNil(FindMath.pointer(projected: SIMD3(.nan, 0, 0.5), viewSize: view, margin: 40, metres: 1))
        XCTAssertNil(FindMath.pointer(projected: SIMD3(1, 1, 0.5), viewSize: SIMD2(50, 50), margin: 40, metres: 1))
    }

    func testDistanceText() {
        XCTAssertEqual(FindMath.distance(0.6), "60 cm")
        XCTAssertEqual(FindMath.distance(2.44), "2.4 m")
        XCTAssertEqual(FindMath.distance(.nan), "")
    }
}
