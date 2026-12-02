import Foundation
import simd
import XCTest
@testable import SpatialCore

// ORBIT 3.0 #28 Room OS, #11 Holo Table, #12 Rose Hologram: anchor names, where things go, the table's layout, and
// which way Rose's listener faces.

private func column(_ m: simd_float4x4, _ i: Int) -> SIMD3<Float> {
    let c = m[i]
    return SIMD3<Float>(c.x, c.y, c.z)
}

private func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ eps: Float = 1e-4) -> Bool {
    simd_distance(a, b) < eps
}

final class PlaceNameTests: XCTestCase {
    func testNamesRoundTripAndIgnorePins() {
        for k in PlaceKind.allCases {
            XCTAssertEqual(PlaceName.kind(PlaceName.make(k)), k)
        }
        XCTAssertEqual(PlaceName.make(.rose), "orbit.place|rose")
        XCTAssertNil(PlaceName.kind("orbit.pin|Pin 1"))
        XCTAssertNil(PlaceName.kind("orbit.place|sofa"))
        XCTAssertNil(PlaceName.kind(nil))
        XCTAssertTrue(PlaceKind.pipeline.isPanel)
        XCTAssertFalse(PlaceKind.table.isPanel)
        XCTAssertFalse(PlaceKind.rose.isPanel)
    }
}

final class PlaceMathTests: XCTestCase {
    func testWallsAndFloors() {
        XCTAssertTrue(PlaceMath.isWall(SIMD3(0, 0, 1)))
        XCTAssertTrue(PlaceMath.isWall(SIMD3(1, 0.3, 0)))
        XCTAssertFalse(PlaceMath.isWall(SIMD3(0, 1, 0)))
        XCTAssertFalse(PlaceMath.isWall(SIMD3(0.2, -1, 0)))           // a ceiling isn't a wall either
        XCTAssertFalse(PlaceMath.isWall(SIMD3(0, 0, 0)))
        XCTAssertNil(PlaceMath.flat(SIMD3(0, 2, 0)))
    }

    func testAPanelHangsOnTheWallFacingTheViewer() throws {
        // A wall facing +Z at z = -2; the viewer stands at the origin.
        let m = try XCTUnwrap(PlaceMath.transform(.pipeline, hit: SIMD3(0.5, 1.4, -2), normal: SIMD3(0, 0, 1),
                                                  camera: SIMD3(0, 1.5, 0)))
        XCTAssertTrue(near(column(m, 2), SIMD3(0, 0, 1)))                  // faces out of the wall
        XCTAssertTrue(near(column(m, 1), SIMD3(0, 1, 0)))                  // upright
        XCTAssertTrue(near(column(m, 0), SIMD3(1, 0, 0)))                  // right-handed
        XCTAssertTrue(near(column(m, 3), SIMD3(0.5, 1.4, -1.99)))          // 1 cm out
        // ARKit's normal can point into the wall; the panel still faces the viewer.
        let flipped = try XCTUnwrap(PlaceMath.transform(.money, hit: SIMD3(0.5, 1.4, -2), normal: SIMD3(0, 0, -1),
                                                        camera: SIMD3(0, 1.5, 0)))
        XCTAssertTrue(near(column(flipped, 2), SIMD3(0, 0, 1)))
    }

    func testOnATableAPanelStandsUpAndTheHologramsSitDown() throws {
        let hit = SIMD3<Float>(1, 0.75, 0)
        let cam = SIMD3<Float>(1, 1.5, 2)                                   // in front of the table, above it
        let panel = try XCTUnwrap(PlaceMath.transform(.calls, hit: hit, normal: SIMD3(0, 1, 0), camera: cam))
        XCTAssertTrue(near(column(panel, 2), SIMD3(0, 0, 1)))              // turned to the camera, level
        XCTAssertEqual(panel[3].y, 0.75 + PlaceMath.panelSize.y / 2 + 0.01, accuracy: 1e-5)   // standing on its edge
        let table = try XCTUnwrap(PlaceMath.transform(.table, hit: hit, normal: SIMD3(0, 1, 0), camera: cam))
        XCTAssertTrue(near(column(table, 3), hit))
        XCTAssertNil(PlaceMath.transform(.table, hit: hit, normal: SIMD3(1, 0, 0), camera: cam))     // not on a wall
        XCTAssertNil(PlaceMath.transform(.rose, hit: hit, normal: SIMD3(0, 0, 1), camera: cam))
        XCTAssertNil(PlaceMath.transform(.rose, hit: SIMD3(.nan, 0, 0), normal: SIMD3(0, 1, 0), camera: cam))
        // Looking straight down: still a valid, upright transform.
        let below = try XCTUnwrap(PlaceMath.transform(.rose, hit: hit, normal: SIMD3(0, 1, 0), camera: hit + SIMD3(0, 1, 0)))
        XCTAssertEqual(simd_determinant(below), 1, accuracy: 1e-4)
    }
}

final class TableLayoutTests: XCTestCase {
    private func lead(_ name: String, _ stage: String, _ value: Double = 0, hot: Bool = false) -> TableLayout.Lead {
        TableLayout.Lead(name: name, stage: stage, value: value, hot: hot)
    }

    func testStagesBecomeRingsWithWonClosest() {
        XCTAssertEqual(TableLayout.ring("won"), 0)
        XCTAssertEqual(TableLayout.ring("researched"), TableLayout.ring("new"))
        XCTAssertNil(TableLayout.ring("lost"))
        XCTAssertNil(TableLayout.ring("not_fit"))
        XCTAssertLessThan(TableLayout.ringRadius(0), TableLayout.ringRadius(5))
        XCTAssertLessThan(TableLayout.ringRadius(5), TableLayout.rimRadius)
        XCTAssertEqual(TableLayout.rings.count, TableLayout.ringLabels.count)
    }

    func testPlanetsSitOnTheirRingsHotFirstAndCapped() {
        var leads = (0..<15).map { lead("New \($0)", "new", Double($0) * 100) }
        leads.append(lead("Oak Street Tire", "proposal_sent", 1648, hot: true))
        leads.append(lead("Gone", "lost", 5000))
        let p = TableLayout.planets(leads)
        XCTAssertEqual(p.count, TableLayout.maxPerRing + 1)
        XCTAssertFalse(p.contains { $0.lead.name == "Gone" })
        let oak = p.first { $0.lead.name == "Oak Street Tire" }
        XCTAssertEqual(oak?.ring, 1)
        let r = simd_length(SIMD2<Float>(oak?.position.x ?? 0, oak?.position.z ?? 0))
        XCTAssertEqual(r, TableLayout.ringRadius(1), accuracy: 1e-5)
        let new = p.filter { $0.ring == 5 }
        XCTAssertEqual(new.first?.lead.name, "New 14")                        // the biggest new lead first
        for i in new.indices {
            for j in new.indices where j > i {
                XCTAssertGreaterThan(simd_distance(new[i].position, new[j].position), 0.05)   // spread out
            }
        }
        let hot = TableLayout.planets([lead("Small hot", "demo", 10, hot: true), lead("Big", "demo", 9000)])
        XCTAssertEqual(hot.first?.lead.name, "Small hot")
    }

    func testPlanetSizesGrowWithTheDealWithinLimits() {
        XCTAssertEqual(TableLayout.planetSize(0), 0.006)
        XCTAssertEqual(TableLayout.planetSize(.nan), 0.006)
        XCTAssertGreaterThan(TableLayout.planetSize(1648), TableLayout.planetSize(100))
        XCTAssertEqual(TableLayout.planetSize(1e12), 0.016)
    }

    func testMoneyTowersRunOldestLeftOnTheFarRim() throws {
        let t = TableLayout.towers([5, 0, 700, 79], days: 14)
        XCTAssertEqual(t.count, 4)
        let first = try XCTUnwrap(t.first)
        let last = try XCTUnwrap(t.last)
        XCTAssertLessThan(first.position.x, 0)                               // oldest on the viewer's left
        XCTAssertGreaterThan(last.position.x, 0)
        XCTAssertTrue(t.allSatisfy { $0.position.z < 0 })                    // behind the sun, seen from the viewer
        XCTAssertEqual(t[2].height, 0.114, accuracy: 1e-5)                   // the best day is the tallest
        XCTAssertEqual(t[1].height, 0.004, accuracy: 1e-6)
        XCTAssertEqual(TableLayout.towers(Array(repeating: 1, count: 30)).count, 14)
        XCTAssertTrue(TableLayout.towers([]).isEmpty)
        XCTAssertTrue(TableLayout.towers([0, .nan]).allSatisfy { $0.height == 0.004 })
    }

    func testMissionsAndSpinning() {
        XCTAssertEqual(TableLayout.satellites(3).count, 3)
        XCTAssertEqual(TableLayout.satellites(40).count, 12)
        XCTAssertTrue(TableLayout.satellites(-1).isEmpty)
        XCTAssertTrue(TableLayout.satellites(5).allSatisfy { $0.y > 0.08 })
        XCTAssertEqual(TableLayout.coast(2, dt: 1), 2 * exp(-1.8), accuracy: 1e-5)
        XCTAssertEqual(TableLayout.coast(0.01, dt: 0.016), 0)
        XCTAssertEqual(TableLayout.coast(.nan, dt: 0.016), 0)
    }

    func testGrabbingTheTableFollowsTheFingerAroundIt() throws {
        let hit = try XCTUnwrap(TableLayout.hitLevel(origin: SIMD3(0, 1, 0), direction: SIMD3(0, -1, 0), y: 0.05))
        XCTAssertEqual(hit.y, 0.05, accuracy: 1e-6)
        XCTAssertNil(TableLayout.hitLevel(origin: SIMD3(0, 1, 0), direction: SIMD3(1, 0, 0), y: 0))    // parallel
        XCTAssertNil(TableLayout.hitLevel(origin: SIMD3(0, 1, 0), direction: SIMD3(0, 1, 0), y: 0))    // behind
        XCTAssertEqual(TableLayout.angle(SIMD3(0, 0, 1)), 0, accuracy: 1e-6)
        XCTAssertEqual(TableLayout.angle(SIMD3(1, 0, 0)), .pi / 2, accuracy: 1e-6)
        XCTAssertEqual(TableLayout.turn(from: 0, to: 1), 1, accuracy: 1e-6)
        XCTAssertEqual(TableLayout.turn(from: 3, to: -3), 2 * .pi - 6, accuracy: 1e-5)               // across +-pi
        XCTAssertEqual(TableLayout.turn(from: -3, to: 3), 6 - 2 * .pi, accuracy: 1e-5)
    }
}

final class ListenerMathTests: XCTestCase {
    func testYawOfACamera() throws {
        XCTAssertEqual(try XCTUnwrap(ListenerMath.yaw(matrix_identity_float4x4)), 0, accuracy: 1e-5)   // looking -Z
        let left = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)))
        XCTAssertEqual(try XCTUnwrap(ListenerMath.yaw(left)), .pi / 2, accuracy: 1e-5)
        let down = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))                  // straight down
        XCTAssertNil(ListenerMath.yaw(down))
    }

    func testTurningTheHeadRightTurnsTheListenerRight() {
        XCTAssertEqual(ListenerMath.headYaw(cameraYawAtStart: 0, headingAtStart: 10, heading: 10), 0, accuracy: 1e-6)
        XCTAssertEqual(ListenerMath.headYaw(cameraYawAtStart: 0.5, headingAtStart: 0, heading: 90), 0.5 - .pi / 2,
                       accuracy: 1e-5)
    }
}
