import Foundation
import XCTest
@testable import StudioCore

// ORBIT 3.0 phase 3 (Studio): the pure-Swift parts, run on the CI Mac with `swift test`.

final class VINTests: XCTestCase {
    func testCheckDigit() {
        XCTAssertTrue(VIN.isValid("1HGCM82633A004352"))
        XCTAssertTrue(VIN.isValid("11111111111111111"))
        XCTAssertTrue(VIN.isValid("1hgcm82633a004352"))                  // case doesn't matter
        XCTAssertFalse(VIN.isValid("1HGCM82633A004353"))                 // one character off
        XCTAssertFalse(VIN.isValid("1HGCM82633A00435"))                  // too short
        XCTAssertFalse(VIN.isValid("1HGCM8263IA004352"))                 // I is never in a VIN
    }

    func testBestFindsTheVINInNoisyText() {
        XCTAssertEqual(VIN.best(in: ["VEHICLE", "VIN: 1HGCM82633A004352 MADE IN USA"]), "1HGCM82633A004352")
        XCTAssertEqual(VIN.best(in: ["1HGCM8Z633AOO4352"]), nil)          // Z for 2: the check digit says no
        XCTAssertEqual(VIN.best(in: ["1HGCM82633AOO4352"]), "1HGCM82633A004352")   // O read for 0
        XCTAssertEqual(VIN.best(in: ["1HG CM826 33A 004352"]), "1HGCM82633A004352") // spaces between groups
        XCTAssertNil(VIN.best(in: ["NO VIN HERE", "12345"]))
    }
}

final class ShotQualityTests: XCTestCase {
    private func image(_ w: Int, _ h: Int, _ f: (Int, Int) -> UInt8) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { px[y * w + x] = f(x, y) } }
        return px
    }

    func testBrightnessAndDark() {
        let dark = image(40, 30) { _, _ in 20 }
        XCTAssertEqual(ShotQuality.brightness(dark), 20, accuracy: 0.001)
        XCTAssertEqual(ShotQuality.problems(brightness: 20, sharpness: 500, shake: 0.2), [.dark])
        XCTAssertEqual(ShotQuality.say([.dark]), "Too dark. Find more light, then again.")
    }

    func testSharpEdgesBeatABlur() {
        let checker = image(64, 48) { x, y in ((x / 4 + y / 4) % 2 == 0) ? 230 : 30 }
        let smooth = image(64, 48) { x, _ in UInt8(60 + x * 2) }       // a gentle gradient: no edges at all
        let sharp = ShotQuality.sharpness(checker, width: 64, height: 48)
        let soft = ShotQuality.sharpness(smooth, width: 64, height: 48)
        XCTAssertGreaterThan(sharp, 1000)
        XCTAssertLessThan(soft, 1)
        XCTAssertEqual(ShotQuality.problems(brightness: 120, sharpness: soft, shake: nil), [.blurry])
        XCTAssertEqual(ShotQuality.problems(brightness: 120, sharpness: sharp, shake: nil), [])
        XCTAssertEqual(ShotQuality.sharpness([1, 2], width: 1, height: 2), 0)
    }

    func testShakeUsesTheNinetiethPercentile() {
        var rates = Array(repeating: 0.2, count: 95)
        rates += [3, 3, 3, 3, 3]                                     // one bump at the end: still fine
        XCTAssertEqual(ShotQuality.shake(rates), 0.2, accuracy: 0.001)
        XCTAssertEqual(ShotQuality.problems(brightness: 120, sharpness: 400, shake: ShotQuality.shake(rates)), [])
        let wobble = Array(repeating: 1.6, count: 50) + Array(repeating: 0.2, count: 50)
        XCTAssertEqual(ShotQuality.problems(brightness: 120, sharpness: 400, shake: ShotQuality.shake(wobble)), [.shaky])
        XCTAssertEqual(ShotQuality.say([]), "Got it.")
        XCTAssertEqual(ShotQuality.shake([]), 0)
    }
}

final class PromptTimelineTests: XCTestCase {
    func testMarksAndJSON() {
        var t = PromptTimeline()
        t.begin("We fix tires", at: 1.004)
        t.end(at: 2.5)
        t.end(at: 9)                                                  // no open prompt: ignored
        t.begin("Call us", at: 6)
        t.end(at: 7.25)
        XCTAssertEqual(t.marks, [PromptTimeline.Mark(start: 1.004, end: 2.5, text: "We fix tires"),
                                 PromptTimeline.Mark(start: 6, end: 7.25, text: "Call us")])
        let j = t.json
        XCTAssertEqual(j.count, 2)
        XCTAssertEqual(j[0]["start"] as? Double, 1.0)
        XCTAssertEqual(j[1]["end"] as? Double, 7.25)
        XCTAssertEqual(j[1]["text"] as? String, "Call us")
    }

    func testListenTimeGrowsWithTheLine() {
        XCTAssertEqual(PromptTimeline.listenTime(for: "Hi"), 3)
        let long = PromptTimeline.listenTime(for: "We have been fixing tires in Hillside since nineteen eighty eight")
        XCTAssertGreaterThan(long, 6)
        XCTAssertLessThanOrEqual(long, 9)
    }
}

final class ShotPlanTests: XCTestCase {
    func testWalksTheShotsAndNamesTheFiles() {
        var p = ShotPlan([ShotPlan.Shot(name: "Hands working!", say: "Close on the hands", seconds: 5),
                          ShotPlan.Shot(name: "storefront", say: "Wide", seconds: 6)])
        XCTAssertEqual(p.progress, "1 of 2")
        XCTAssertEqual(p.accept(ext: "mov"), "shot-hands-working-01.mov")
        XCTAssertEqual(p.current?.name, "storefront")
        p.skip()
        XCTAssertTrue(p.done)
        XCTAssertNil(p.accept(ext: "mov"))
        XCTAssertEqual(ShotPlan.fileName(ShotPlan.Shot(name: "  ", say: "", seconds: 1), take: 3, ext: "mov"),
                       "shot-take-03.mov")
        XCTAssertEqual(ShotPlan.slugify("Front 3/4 -- driver's side"), "front-3-4-driver-s-side")
    }

    func testLotAnglesMatchWhatThePCOrders() {
        let names = ShotPlan.lot.map(\.name)
        XCTAssertEqual(names.first, "vin")
        XCTAssertEqual(Array(names.dropFirst()), ["front", "side", "rear", "interior", "dash", "engine", "wheel"])
    }
}
