import XCTest
@testable import SpatialCore

final class SpatialMemoryTests: XCTestCase {
    func testNotRecognisedUntilSustainedNormal() {
        var j = RelocalizationJudge()
        j.begin(at: 0)
        j.update(.initializing, at: 0.1)
        j.update(.relocalizing, at: 1.0)
        j.update(.normal, at: 2.0)
        XCTAssertFalse(j.isRecognized, "one normal frame is not a match")
        j.update(.normal, at: 2.3)
        XCTAssertFalse(j.isRecognized)
        j.update(.normal, at: 2.7)
        XCTAssertTrue(j.isRecognized)
    }

    func testFlickerResetsTheClock() {
        var j = RelocalizationJudge()
        j.begin(at: 0)
        j.update(.normal, at: 1.0)
        j.update(.relocalizing, at: 1.4)
        j.update(.normal, at: 1.5)
        j.update(.normal, at: 1.9)
        XCTAssertFalse(j.isRecognized)
        j.update(.normal, at: 2.2)
        XCTAssertTrue(j.isRecognized)
    }

    func testRelocalizingAgainWithdrawsRecognition() {
        var j = RelocalizationJudge()
        j.begin(at: 0)
        j.update(.normal, at: 0.1)
        j.update(.normal, at: 1.0)
        XCTAssertTrue(j.isRecognized)
        j.update(.limited, at: 2.0)
        XCTAssertTrue(j.isRecognized, "a brief limited state keeps the alignment")
        j.update(.relocalizing, at: 3.0)
        XCTAssertFalse(j.isRecognized)
    }

    func testIdleIgnoresSignalsAndHintTiming() {
        var j = RelocalizationJudge()
        j.update(.normal, at: 5)
        XCTAssertEqual(j.state, .idle)
        j.begin(at: 10)
        XCTAssertFalse(j.needsHint(at: 15))
        XCTAssertTrue(j.needsHint(at: 23))
    }

    func testMetaRoundTrips() throws {
        let m = SpatialSpaceMeta(id: UUID(), name: "Space 1 · Dec 1", created: Date(timeIntervalSince1970: 1_800_000_000),
                                 pins: [UUID().uuidString: "Pin 1"], featurePoints: 3200, mapBytes: 1_200_000)
        let data = try JSONEncoder().encode(m)
        XCTAssertEqual(try JSONDecoder().decode(SpatialSpaceMeta.self, from: data), m)
    }

    func testPinNumberingContinuesAfterRestore() {
        var w = SpatialWorld()
        w.noteName("Pin 4")
        w.noteName("Kitchen")
        w.noteName("Pin 2")
        XCTAssertEqual(w.nextName(), "Pin 5")
    }

    func testNaming() {
        let d = Date(timeIntervalSince1970: 1_796_083_200)      // 2026-12-01 UTC
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(SpatialSpaceNaming.nextName(existing: [], date: d, calendar: cal), "Space 1 · Dec 1")
        XCTAssertEqual(SpatialSpaceNaming.nextName(existing: ["Space 2 · Nov 30", "Kitchen", "Space 7 · Nov 2"],
                                                   date: d, calendar: cal), "Space 8 · Dec 1")
    }
}
