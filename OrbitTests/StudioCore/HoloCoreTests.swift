import Foundation
import simd
import XCTest
@testable import StudioCore

// ORBIT 3.0 phase 5 (Holo): 3D Capture's frame picking, projection and files, the Listing Kit's room names.

private func camPose(x: Float = 0, y: Float = 0, z: Float = 0, yaw: Float = 0) -> simd_float4x4 {
    var m = simd_float4x4(simd_quatf(angle: yaw * .pi / 180, axis: SIMD3<Float>(0, 1, 0)))
    m.columns.3 = SIMD4<Float>(x, y, z, 1)
    return m
}

private func matches(_ pattern: String, _ s: String) -> Bool {
    let re = try! NSRegularExpression(pattern: "^" + pattern + "$")
    return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
}

final class HoloMathTests: XCTestCase {
    func testKeepsAFrameEveryTenCentimetresOrTenDegrees() {
        XCTAssertTrue(HoloMath.keep(last: nil, now: camPose()))
        XCTAssertFalse(HoloMath.keep(last: camPose(), now: camPose(x: 0.05)))
        XCTAssertTrue(HoloMath.keep(last: camPose(), now: camPose(x: 0.11)))
        XCTAssertTrue(HoloMath.keep(last: camPose(), now: camPose(y: -0.08, z: 0.08)))      // 11 cm on a slant
        XCTAssertFalse(HoloMath.keep(last: camPose(), now: camPose(yaw: 5)))
        XCTAssertTrue(HoloMath.keep(last: camPose(), now: camPose(yaw: 12)))
        var broken = camPose()
        broken.columns.3.x = .nan
        XCTAssertFalse(HoloMath.keep(last: camPose(), now: broken))
        XCTAssertFalse(HoloMath.keep(last: nil, now: broken))
    }

    func testTurnIsInDegreesTheShortWay() {
        XCTAssertEqual(HoloMath.turn(camPose(), camPose(yaw: 30)), 30, accuracy: 0.05)
        XCTAssertEqual(HoloMath.turn(camPose(yaw: 170), camPose(yaw: -170)), 20, accuracy: 0.05)
        XCTAssertEqual(HoloMath.turn(camPose(x: 3), camPose(x: -2)), 0, accuracy: 0.05)    // moving isn't turning
    }

    func testTooFastToBeSharp() {
        XCTAssertFalse(HoloMath.tooFast(camPose(), camPose(x: 0.01), dt: 1.0 / 30))       // 0.3 m/s
        XCTAssertTrue(HoloMath.tooFast(camPose(), camPose(x: 0.03), dt: 1.0 / 30))        // 0.9 m/s
        XCTAssertTrue(HoloMath.tooFast(camPose(), camPose(yaw: 3), dt: 1.0 / 30))         // 90 degrees a second
        XCTAssertFalse(HoloMath.tooFast(camPose(), camPose(yaw: 1), dt: 1.0 / 30))        // 30 degrees a second
        XCTAssertFalse(HoloMath.tooFast(camPose(), camPose(x: 1), dt: 0))                 // no time between: no verdict
    }

    func testHeadingSweepsEverySliceInOneCircle() {
        XCTAssertNotEqual(HoloMath.heading(camPose()), HoloMath.heading(camPose(yaw: 180)))
        let seen = Set((0..<36).compactMap { HoloMath.heading(camPose(yaw: Float($0) * 10)) })
        XCTAssertEqual(seen, Set(0..<HoloMath.slices))
        let down = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        XCTAssertNil(HoloMath.heading(down))                                         // looking at the floor
    }

    func testProjectionIsAPinholeCameraLookingDownMinusZ() {
        let id = matrix_identity_float4x4
        func at(_ p: SIMD3<Float>, _ m: simd_float4x4) -> SIMD2<Float>? {
            HoloMath.project(p, cameraToWorld: m, fx: 1000, fy: 1000, cx: 960, cy: 720, width: 1920, height: 1440)
        }
        let p = at(SIMD3(0.5, 0.25, -2), id)                                         // 2 m ahead, right and up
        XCTAssertEqual(p?.x ?? 0, 1210, accuracy: 0.01)                              // right is +u
        XCTAssertEqual(p?.y ?? 0, 595, accuracy: 0.01)                               // up is -v: rows count down
        XCTAssertNil(at(SIMD3(0, 0, 2), id))                                         // behind the camera
        XCTAssertNil(at(SIMD3(5, 0, -2), id))                                        // off the side
        let moved = camPose(x: 1, y: 2, z: 3)
        let q = at(SIMD3(1.5, 2.25, 1), moved)                                       // the same point, relative
        XCTAssertEqual(q?.x ?? 0, 1210, accuracy: 0.01)
        XCTAssertEqual(q?.y ?? 0, 595, accuracy: 0.01)
        let turned = camPose(yaw: 90)                                                   // now looking down -X
        let c = at(SIMD3(-2, 0, 0), turned)
        XCTAssertEqual(c?.x ?? 0, 960, accuracy: 0.01)
        XCTAssertEqual(c?.y ?? 0, 720, accuracy: 0.01)
    }

    func testCameraPixelColour() {
        XCTAssertEqual(HoloMath.rgb(y: 128, cb: 128, cr: 128), SIMD3<UInt8>(128, 128, 128))
        let red = HoloMath.rgb(y: 76, cb: 85, cr: 255)                               // BT.601 full-range red
        XCTAssertGreaterThan(red.x, 245)
        XCTAssertLessThan(red.y, 8)
        XCTAssertLessThan(red.z, 8)
        XCTAssertEqual(HoloMath.rgb(y: 255, cb: 0, cr: 255).x, 255)                  // clamped, not wrapped
    }
}

final class HoloFilesTests: XCTestCase {
    func testFrameNamesAreOnesThePCTakes() {
        XCTAssertEqual(HoloFiles.frameName(7), "images/frame_0007.jpg")
        XCTAssertEqual(HoloFiles.frameName(200), "images/frame_0200.jpg")
        for n in [1, 99, 200, 12345] {
            XCTAssertTrue(matches("images/[a-z0-9_-]{1,40}\\.(jpg|jpeg|png)", HoloFiles.frameName(n)))
        }
    }

    func testTransformsAreNerfstudioRowsWithOneAveragedLens() throws {
        let frames = [
            HoloFiles.Frame(file: "images/frame_0001.jpg", pose: camPose(x: 1, y: 2, z: 3), fx: 1000, fy: 1002, cx: 640, cy: 480),
            HoloFiles.Frame(file: "images/frame_0002.jpg", pose: camPose(yaw: 90), fx: 1002, fy: 1004, cx: 642, cy: 482),
        ]
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: HoloFiles.transforms(frames, width: 1280, height: 960))
                              as? [String: Any])
        XCTAssertEqual(o["fl_x"] as? Double, 1001)
        XCTAssertEqual(o["fl_y"] as? Double, 1003)
        XCTAssertEqual(o["cx"] as? Double, 641)
        XCTAssertEqual(o["w"] as? Int, 1280)
        XCTAssertEqual(o["h"] as? Int, 960)
        let list = try XCTUnwrap(o["frames"] as? [[String: Any]])
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0]["file_path"] as? String, "images/frame_0001.jpg")
        let rows = try XCTUnwrap(list[0]["transform_matrix"] as? [[Double]])
        XCTAssertEqual(rows, [[1, 0, 0, 1], [0, 1, 0, 2], [0, 0, 1, 3], [0, 0, 0, 1]])  // translation in the last column
        let turned = try XCTUnwrap(list[1]["transform_matrix"] as? [[Double]])
        XCTAssertEqual(turned[0][2], 1, accuracy: 1e-6)                              // yaw 90: camera z is world x
        XCTAssertEqual(turned[2][0], -1, accuracy: 1e-6)
    }

    func testBrokenPosesAreLeftOutNotWritten() throws {
        var broken = camPose()
        broken.columns.0.x = .infinity
        let frames = [HoloFiles.Frame(file: "images/frame_0001.jpg", pose: broken, fx: 1000, fy: 1000, cx: 640, cy: 480),
                      HoloFiles.Frame(file: "images/frame_0002.jpg", pose: camPose(), fx: 1000, fy: 1000, cx: 640, cy: 480)]
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: HoloFiles.transforms(frames, width: 1280, height: 960))
                              as? [String: Any])
        XCTAssertEqual((o["frames"] as? [[String: Any]])?.count, 1)
        XCTAssertTrue(HoloFiles.transforms([frames[0]], width: 1280, height: 960).isEmpty)
    }

    func testPLYIsBinaryLittleEndianXYZRGB() throws {
        let d = HoloFiles.ply([HoloFiles.Point(xyz: SIMD3(1, -2.5, 3), rgb: SIMD3(10, 20, 30)),
                               HoloFiles.Point(xyz: SIMD3(.nan, 0, 0), rgb: SIMD3(0, 0, 0))])
        let end = try XCTUnwrap(d.range(of: Data("end_header\n".utf8))).upperBound
        let header = String(decoding: d[..<end], as: UTF8.self)
        XCTAssertTrue(header.hasPrefix("ply\nformat binary_little_endian 1.0\n"))
        XCTAssertTrue(header.contains("element vertex 1\n"))                         // the NaN point was dropped
        XCTAssertTrue(header.contains("property uchar red\nproperty uchar green\nproperty uchar blue\n"))
        let body = Data(d[end...])
        XCTAssertEqual(body.count, 15)
        let floats: [Float] = (0..<3).map { i in
            Float(bitPattern: UInt32(littleEndian: body.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) }))
        }
        XCTAssertEqual(floats, [1, -2.5, 3])
        XCTAssertEqual(Array(body.suffix(3)), [10, 20, 30])
    }

    func testSeedsKeepTheLatestPositionAndStopAtTheCap() {
        var s = HoloSeeds()
        s.add(id: 7, xyz: SIMD3(0, 0, 0), rgb: SIMD3(1, 1, 1))
        s.add(id: 7, xyz: SIMD3(0, 1, 0), rgb: SIMD3(2, 2, 2))                       // ARKit refined it
        s.add(id: 3, xyz: SIMD3(5, 5, 5), rgb: SIMD3(3, 3, 3))
        s.add(id: 9, xyz: SIMD3(.nan, 0, 0), rgb: SIMD3(3, 3, 3))
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s.all.map(\.xyz), [SIMD3(5, 5, 5), SIMD3(0, 1, 0)])           // in id order
        for i in 100..<(100 + HoloMath.maxSeeds) {
            s.add(id: UInt64(i), xyz: SIMD3(1, 1, 1), rgb: SIMD3(0, 0, 0))
        }
        XCTAssertEqual(s.count, HoloMath.maxSeeds)
        s.add(id: 7, xyz: SIMD3(0, 2, 0), rgb: SIMD3(4, 4, 4))                       // a kept one still updates
        XCTAssertEqual(s.points[7]?.xyz, SIMD3(0, 2, 0))
        s.clear()
        XCTAssertEqual(s.count, 0)
    }
}

final class ListingRoomsTests: XCTestCase {
    func testStepNamesAreOnesThePCGroups() {
        XCTAssertEqual(ListingRooms.step(0), "r01-exterior")
        XCTAssertEqual(ListingRooms.step(6), "r07-bedroom_2")
        // jarvisx/orbit_holo.py ROOM_FILE, on the file name the phone gives the first photo of each room
        for i in ListingRooms.all.indices {
            XCTAssertTrue(matches("r(\\d{2})-([a-z0-9_]{1,30})-(\\d{1,2})", ListingRooms.step(i) + "-1"), ListingRooms.step(i))
        }
        XCTAssertEqual(Set(ListingRooms.all.map(\.key)).count, ListingRooms.all.count)
        // the room names the PC knows (a trailing _2 is a second one)
        let known: Set<String> = ["exterior", "front", "back", "living", "kitchen", "dining", "primary", "bedroom", "bath",
                                  "laundry", "garage", "yard", "view", "office", "basement", "other"]
        for r in ListingRooms.all {
            XCTAssertTrue(known.contains(String(r.key.split(separator: "_")[0])), r.key)
        }
        XCTAssertTrue(ListingRooms.all[0].required)
    }

    func testHexColour() {
        XCTAssertEqual(HoloColor.hex(r: 1, g: 0.5, b: 0), "#ff8000")
        XCTAssertEqual(HoloColor.hex(r: 0, g: 0, b: 0), "#000000")
        XCTAssertEqual(HoloColor.hex(r: 2, g: -1, b: .nan), "#ff0000")              // clamped
    }
}
