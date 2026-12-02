import XCTest
@testable import HuntCore

final class HuntCoreTests: XCTestCase {
    func testCCBNumbers() {
        XCTAssertEqual(HuntText.ccbNumbers(in: ["OR CCB #123456", "ACME ROOFING"]), ["123456"])
        XCTAssertEqual(HuntText.ccbNumbers(in: ["ccb 98765", "CCB# 98765"]), ["98765"])
        XCTAssertEqual(HuntText.ccbNumbers(in: ["CCB NO. 2045123"]), ["2045123"])
        XCTAssertEqual(HuntText.ccbNumbers(in: ["ABC 1234", "Lic 123456"]), [])
    }

    func testBannersAndPhones() {
        XCTAssertEqual(HuntText.banner(in: ["GRAND", "OPENING SOON"]), "Grand Opening")
        XCTAssertEqual(HuntText.banner(in: ["Under New Management"]), "Under New Management")
        XCTAssertNil(HuntText.banner(in: ["Open 9-5"]))
        XCTAssertEqual(HuntText.phones(in: "Call (555) 555-0123 or 555.555.0199"), ["555-555-0123", "555-555-0199"])
        XCTAssertEqual(HuntText.phones(in: "Lic 1234567890123"), [])
    }

    func testPlatesAreDropped() {
        XCTAssertTrue(HuntText.looksLikePlate("ABC 123"))
        XCTAssertTrue(HuntText.looksLikePlate("7XYZ123"))
        XCTAssertFalse(HuntText.looksLikePlate("PIZZA"))
        XCTAssertFalse(HuntText.looksLikePlate("555-555-0123"))
        XCTAssertFalse(HuntText.looksLikePlate("Joe's Pizza"))
        XCTAssertEqual(HuntText.clean(["  Joe's   Pizza ", "ABC 123", "Joe's Pizza", "ok"]), ["Joe's Pizza"])
    }

    func testWorthSending() {
        XCTAssertTrue(HuntText.worthSending(["Joe's Pizza"]))
        XCTAssertTrue(HuntText.worthSending(["Grand Opening"]))
        XCTAssertTrue(HuntText.worthSending(["Call 555-555-0123"]))
        XCTAssertTrue(HuntText.worthSending(["Valley Tire"]))
        XCTAssertFalse(HuntText.worthSending(["STOP"]))
        XCTAssertFalse(HuntText.worthSending([]))
    }

    func testSightGate() {
        var g = SightGate(minGap: 3, forget: 90)
        XCTAssertTrue(g.allow(["Joe's Pizza"], at: 0))
        XCTAssertFalse(g.allow(["Valley Tire"], at: 1))
        XCTAssertTrue(g.allow(["Valley Tire"], at: 4))
        XCTAssertFalse(g.allow(["Joe's Pizza"], at: 10))
        XCTAssertTrue(g.allow(["Joe's Pizza"], at: 100))
        XCTAssertFalse(g.allow([], at: 200))
    }

    func testOnceEvery() {
        var o = OnceEvery(600)
        XCTAssertTrue(o.first("123456", at: 0))
        XCTAssertFalse(o.first("123456", at: 30))
        XCTAssertTrue(o.first("654321", at: 30))
        XCTAssertTrue(o.first("123456", at: 700))
    }

    func testTextVote() {
        var v = TextVote()
        v.add([("JOE'S PIZZA", 0.6), ("555-555-0123", 0.5), ("blur", 0.3)])
        v.add([("Joe's Pizza", 0.7), ("555 555 0123", 0.6), ("Joe's Pizza", 0.2)])
        v.add([("SPECIALS", 0.9)])
        XCTAssertEqual(v.result(), ["Joe's Pizza", "555 555 0123", "SPECIALS"])
    }
}
