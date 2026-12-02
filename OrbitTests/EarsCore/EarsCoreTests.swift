import Foundation
import XCTest
@testable import EarsCore

// ORBIT 3.0 phase 2 (ears): the pure-Swift parts, run on the CI Mac with `swift test`.

final class HeadGestureTests: XCTestCase {
    /// Runs a head motion (pitch, yaw in radians as functions of time) through the detector at 25 Hz.
    private func run(_ seconds: Double, _ f: (Double) -> (Double, Double)) -> [(HeadGesture, Double)] {
        var d = HeadGestureDetector()
        var out: [(HeadGesture, Double)] = []
        for i in 0...Int(seconds * 25) {
            let t = Double(i) / 25
            let (p, y) = f(t)
            if let g = d.add(t: t, pitch: p, yaw: y) { out.append((g, t)) }
        }
        return out
    }

    private func dip(_ t: Double, _ t0: Double, _ dur: Double, _ amp: Double) -> Double {
        t >= t0 && t <= t0 + dur ? -amp * sin(.pi * (t - t0) / dur) : 0
    }

    private func shake(_ t: Double, _ t0: Double, cycles: Double, hz: Double, amp: Double) -> Double {
        t >= t0 && t <= t0 + cycles / hz ? amp * sin(2 * .pi * hz * (t - t0)) : 0
    }

    private func ramp(_ t: Double, _ t0: Double, _ t1: Double, _ a0: Double, _ a1: Double) -> Double {
        if t <= t0 { return a0 }
        if t >= t1 { return a1 }
        return a0 + (a1 - a0) * (t - t0) / (t1 - t0)
    }

    func testANodIsOneNod() {
        let g = run(2.5) { (self.dip($0, 0.5, 0.5, 0.26), 0) }
        XCTAssertEqual(g.map { $0.0 }, [.nod])
        XCTAssertEqual(g.first?.1 ?? 0, 0.96, accuracy: 0.05, "fires as the head comes back up, not later")
    }

    func testANodThatStartsUpwardCounts() {
        XCTAssertEqual(run(2.5) { (-self.dip($0, 0.5, 0.5, 0.22), 0) }.map { $0.0 }, [.nod])
    }

    func testAShakeIsOneShake() {
        XCTAssertEqual(run(3) { (0, self.shake($0, 0.5, cycles: 2, hz: 1.6, amp: 0.3)) }.map { $0.0 }, [.shake])
    }

    func testShakeAcrossTheYawSeamStillCounts() {
        let g = run(3) { t in (0, (3.05 + self.shake(t, 0.5, cycles: 2, hz: 1.6, amp: 0.3)).remainder(dividingBy: 2 * .pi)) }
        XCTAssertEqual(g.map { $0.0 }, [.shake])
    }

    func testLookingAroundIsNotAGesture() {
        XCTAssertTrue(run(5) { (self.dip($0, 0.5, 4, 0.4), 0) }.isEmpty, "slowly looking down and back")
        let browse = run(5) { t -> (Double, Double) in
            let y = t < 1.9 ? self.ramp(t, 0.5, 0.9, 0, 0.5)
                : (t < 3.5 ? self.ramp(t, 1.9, 2.5, 0.5, -0.5) : self.ramp(t, 3.5, 3.9, -0.5, 0))
            return (0, y)
        }
        XCTAssertTrue(browse.isEmpty, "looking left, then right, then back (browsing Halo) is not a shake")
        XCTAssertTrue(run(6) { (0.04 * sin(2 * .pi * 2 * $0), 0.03 * sin(2 * .pi * $0)) }.isEmpty, "walking")
        XCTAssertTrue(run(2.5) { (self.dip($0, 0.5, 0.5, 0.26), self.ramp($0, 0.5, 1, 0, 0.4)) }.isEmpty, "diagonal")
        XCTAssertTrue(run(2.5) { (self.dip($0, 0.5, 0.5, 0.10), 0) }.isEmpty, "a twitch under 8 degrees")
    }

    func testOneGestureAtATime() {
        let two = run(3) { (self.dip($0, 0.5, 0.5, 0.26) + self.dip($0, 1.1, 0.5, 0.26), 0) }
        XCTAssertEqual(two.map { $0.0 }, [.nod], "a double nod is one yes")
        let apart = run(4.5) { (self.dip($0, 0.5, 0.5, 0.26) + self.dip($0, 3, 0.5, 0.26), 0) }
        XCTAssertEqual(apart.map { $0.0 }, [.nod, .nod], "two nods seconds apart are two")
    }

    func testAPauseBeforeTheNodDoesNotStretchIt() {
        XCTAssertEqual(run(12) { (self.dip($0, 10, 0.5, 0.26), 0) }.map { $0.0 }, [.nod])
        XCTAssertEqual(run(3) { (-0.5 + self.dip($0, 1, 0.5, 0.24), 0) }.map { $0.0 }, [.nod], "head already down")
    }
}

final class HaloRingTests: XCTestCase {
    private let entries: [(id: String, title: String)] = [("a", "A"), ("b", "B"), ("c", "C"), ("d", "D"), ("e", "E")]

    func testLayoutSpreadsItemsLeftToRight() {
        let items = HaloRing.layout(entries, spread: 160)
        XCTAssertEqual(items.map { $0.azimuth }, [-80, -40, 0, 40, 80])
        XCTAssertEqual(HaloRing.layout([("x", "X")]).first?.azimuth, 0)
    }

    func testWrap() {
        XCTAssertEqual(HaloRing.wrap(190), -170)
        XCTAssertEqual(HaloRing.wrap(-190), 170)
        XCTAssertEqual(HaloRing.wrap(540), 180)
        XCTAssertEqual(HaloRing.wrap(-180), 180)
    }

    func testFocusWaitsForTheDwellAndIsRelativeToForward() {
        var ring = HaloRing(items: HaloRing.layout(entries, spread: 160))
        ring.recenter(heading: 30)
        XCTAssertNil(ring.update(heading: 70, t: 0))
        XCTAssertNil(ring.update(heading: 70, t: 0.2))
        XCTAssertEqual(ring.update(heading: 70, t: 0.35), "d")
        XCTAssertNil(ring.update(heading: 70, t: 0.6), "speaks once, not again")
    }

    func testHysteresisThenMoveOn() {
        var ring = HaloRing(items: HaloRing.layout(entries, spread: 160))
        _ = ring.update(heading: 40, t: 0)
        XCTAssertEqual(ring.update(heading: 40, t: 0.4), "d")
        XCTAssertNil(ring.update(heading: 65, t: 0.5), "still within the edge allowance")
        XCTAssertEqual(ring.focused, "d")
        XCTAssertNil(ring.update(heading: 70, t: 0.6))
        XCTAssertEqual(ring.update(heading: 70, t: 1.0), "e")
    }

    func testAGapClearsTheFocus() {
        var ring = HaloRing(items: HaloRing.layout(Array(entries.prefix(4)), spread: 240))   // -120 -40 40 120
        _ = ring.update(heading: 40, t: 0)
        XCTAssertEqual(ring.update(heading: 40, t: 0.4), "c")
        XCTAssertNil(ring.update(heading: 0, t: 0.5))
        XCTAssertNil(ring.focused, "halfway between two items is no item")
    }
}

final class TalkMeterTests: XCTestCase {
    /// Feeds `seconds` of one level at 20 readings a second, starting at `t`. Returns the end time and alerts.
    @discardableResult
    private func feed(_ m: inout TalkMeter, _ db: Double, from t: Double, seconds: Double) -> (Double, [TalkMeter.Alert]) {
        var alerts: [TalkMeter.Alert] = []
        let n = Int((seconds * 20).rounded())
        var now = t
        for i in 0..<n {
            now = t + Double(i) * 0.05
            if let a = m.level(db, t: now) { alerts.append(a) }
        }
        return (now + 0.05, alerts)
    }

    func testCalibratedSplitCountsEachSide() {
        var m = TalkMeter(mode: .wearer)
        m.calibrate(myLevel: -20)
        var t = 0.0
        t = feed(&m, -60, from: t, seconds: 2).0
        t = feed(&m, -20, from: t, seconds: 10).0
        t = feed(&m, -36, from: t, seconds: 10).0
        feed(&m, -60, from: t, seconds: 2)
        XCTAssertEqual(m.summary.mine, 10, accuracy: 0.15)
        XCTAssertEqual(m.summary.theirs, 10, accuracy: 0.15)
        XCTAssertEqual(m.summary.share, 0.5, accuracy: 0.02)
        XCTAssertEqual(m.speaker(-22), .me)
        XCTAssertEqual(m.speaker(-35), .them)
    }

    func testLongTalkNudgesAtFortyFiveSecondsThenEveryThirty() {
        var m = TalkMeter(mode: .wearer)
        m.calibrate(myLevel: -20)
        let t0 = feed(&m, -60, from: 0, seconds: 1).0                  // the room first: it sets the noise floor
        let (t, alerts) = feed(&m, -20, from: t0, seconds: 80)
        XCTAssertEqual(alerts.count, 2, "at 45 s and 75 s")
        if case .longTalk(let s)? = alerts.first { XCTAssertTrue((44...46).contains(s)) } else { XCTFail("no nudge") }
        let (t2, _) = feed(&m, -60, from: t, seconds: 3)
        XCTAssertEqual(m.run, 0, "a pause ends the stretch")
        let (_, again) = feed(&m, -20, from: t2, seconds: 46)
        XCTAssertEqual(again.count, 1, "a fresh stretch starts counting from zero")
        XCTAssertEqual(m.summary.longest, 80, accuracy: 0.2)
    }

    func testAutoSplitWithoutCalibration() {
        var m = TalkMeter(mode: .wearer)
        var t = feed(&m, -60, from: 0, seconds: 1).0
        for _ in 0..<3 {
            t = feed(&m, -18, from: t, seconds: 5).0
            t = feed(&m, -60, from: t, seconds: 0.5).0
            t = feed(&m, -38, from: t, seconds: 5).0
            t = feed(&m, -60, from: t, seconds: 0.5).0
        }
        let th = m.threshold
        XCTAssertNotNil(th)
        XCTAssertTrue((-31.0 ... -25.0).contains(th ?? 0))
        XCTAssertEqual(m.speaker(-18), .me)
        XCTAssertEqual(m.speaker(-38), .them)
        XCTAssertEqual(TalkMeter.autoSplit(Array(repeating: -18, count: 50) + Array(repeating: -40, count: 50)) ?? 0,
                       -29, accuracy: 0.01)
        XCTAssertNil(TalkMeter.autoSplit(Array(repeating: -20, count: 50) + Array(repeating: -23, count: 50)),
                     "too close to tell apart")
    }

    func testSentencesCountOnlyTheWearersWords() {
        var m = TalkMeter(mode: .wearer)
        m.calibrate(myLevel: -20)
        let t0 = feed(&m, -60, from: 0, seconds: 1).0
        let (t, _) = feed(&m, -36, from: t0, seconds: 5)
        XCTAssertNil(m.sentence("we already have a guy for that", t: t))
        XCTAssertEqual(m.summary.words, 0, "the other side's words are dropped")
        var solo = TalkMeter(mode: .solo)
        _ = solo.sentence("Um, so what does your shop do? I build websites, you know.", t: 1)
        XCTAssertEqual(solo.summary.words, 12)
        XCTAssertEqual(solo.summary.fillers, ["um": 1, "you know": 1])
        XCTAssertEqual(solo.summary.questions, 1)
    }

    func testFastPaceNudge() {
        var m = TalkMeter(mode: .solo)
        let t0 = feed(&m, -60, from: 0, seconds: 1).0
        let (t, _) = feed(&m, -20, from: t0, seconds: 20)
        let words = Array(repeating: "word", count: 80).joined(separator: " ") + "."
        guard case .fast(let wpm)? = m.sentence(words, t: t) else { return XCTFail("no pace nudge") }
        XCTAssertTrue((230...250).contains(wpm))
        XCTAssertNil(m.sentence(words, t: t + 1), "not again within 30 s")
    }

    func testSoloPracticeCountsTheOwnerSeparately() {
        var m = TalkMeter(mode: .solo)
        let t0 = feed(&m, -60, from: 0, seconds: 1).0
        feed(&m, -20, from: t0, seconds: 10)
        m.theyTalked(30)
        XCTAssertEqual(m.summary.share, 0.25, accuracy: 0.02)
    }

    func testHelpers() {
        XCTAssertEqual(TalkMeter.fillers("I mean, it's kind of like, um, basically done"),
                       ["i mean": 1, "kind of": 1, "um": 1, "basically": 1])
        XCTAssertEqual(TalkMeter.questions("how is business going"), 1)
        XCTAssertEqual(TalkMeter.questions("That's great."), 0)
        XCTAssertEqual(TalkMeter.questions("Is that right? And who builds it?"), 2)
        XCTAssertEqual(TalkMeter.words("Don't stop, OK?"), ["don't", "stop", "ok"])
    }

    func testNotes() {
        var s = TalkSummary()
        s.mine = 70
        s.theirs = 30
        s.words = 200
        s.wpm = 190
        s.fillers = ["um": 4]
        s.longest = 50
        let n = s.notes().joined(separator: " | ")
        XCTAssertTrue(n.contains("70%"), n)
        XCTAssertTrue(n.contains("slow down"), n)
        XCTAssertTrue(n.contains("50 seconds"), n)
        XCTAssertTrue(n.contains("didn't ask a question"), n)
        XCTAssertTrue(n.contains("Filler words: 4"), n)
    }
}

final class TurnsTests: XCTestCase {
    func testEndOfTurnDelay() {
        XCTAssertEqual(TurnTiming.endDelay("What time do you close?"), 0.7)
        XCTAssertEqual(TurnTiming.endDelay("I was thinking about the"), 1.7)
        XCTAssertEqual(TurnTiming.endDelay("hello there"), 1.1)
        XCTAssertEqual(TurnTiming.endDelay("we should build a new site"), 0.95)
    }

    func testChunkerSpeaksSentencesAsTheyFinish() {
        var c = SentenceChunker()
        XCTAssertEqual(c.append("Hello there. How are"), ["Hello there."])
        XCTAssertEqual(c.append(" you? Fine"), ["How are you?"])
        XCTAssertEqual(c.finish(), ["Fine"])
    }

    func testChunkerKeepsDecimalsAndTitles() {
        var c = SentenceChunker()
        XCTAssertEqual(c.append("It costs 3.5 dollars. Ok"), ["It costs 3.5 dollars."])
        var d = SentenceChunker()
        XCTAssertEqual(d.append("Call Dr. Smith today. Then"), ["Call Dr. Smith today."])
    }

    func testChunkerStartsALongFirstSentenceAtAComma() {
        var c = SentenceChunker()
        let first = c.append("If you want the site to bring in more calls from people searching on their phones, we should add a menu.")
        XCTAssertEqual(first, ["If you want the site to bring in more calls from people searching on their phones,"])
        XCTAssertEqual(c.finish(), ["we should add a menu."])
    }

    func testChunkerTakesTheWholeAnswerSoFar() {
        var c = SentenceChunker()
        XCTAssertEqual(c.feed(full: "Sure."), [], "might still be 'Sure.5' or more: wait for the next word")
        XCTAssertEqual(c.feed(full: "Sure. I can"), ["Sure."])
        XCTAssertEqual(c.feed(full: "Sure. I can help."), [])
        XCTAssertEqual(c.finish(), ["I can help."])
    }

    func testSpeakable() {
        XCTAssertEqual(SentenceChunker.speakable("**Bold** move, see https://x.com/a."), "Bold move, see the link")
        XCTAssertEqual(SentenceChunker.speakable("- first point"), "first point")
    }

    func testBargeIn() {
        var b = BargeIn()
        var t = 0.0
        for _ in 0..<50 { _ = b.level(-55, t: t, speaking: false); t += 0.02 }
        for _ in 0..<25 { XCTAssertFalse(b.level(-55, t: t, speaking: true)); t += 0.02 }
        var cut = false
        var frames = 0
        while !cut && frames < 40 {
            cut = b.level(-30, t: t, speaking: true)
            t += 0.02
            frames += 1
        }
        XCTAssertTrue(cut)
        XCTAssertTrue((14...16).contains(frames), "about 0.28 s of voice (\(frames) frames)")
        XCTAssertTrue(BargeIn.heard("ok wait"))
        XCTAssertFalse(BargeIn.heard("I"))
        XCTAssertFalse(BargeIn.heard("uh a"))
    }

    func testGeoBearing() {
        XCTAssertEqual(GeoBearing.bearing(lat1: 0, lon1: 0, lat2: 0, lon2: 1), 90, accuracy: 0.01)
        XCTAssertEqual(GeoBearing.bearing(lat1: 0, lon1: 0, lat2: 1, lon2: 0), 0, accuracy: 0.01)
        XCTAssertEqual(GeoBearing.distance(lat1: 0, lon1: 0, lat2: 0, lon2: 1), 111_195, accuracy: 5)
        XCTAssertEqual(GeoBearing.relative(bearing: 350, heading: 10), -20, accuracy: 1e-9)
        XCTAssertEqual(GeoBearing.words(-20), "straight ahead")
        XCTAssertEqual(GeoBearing.words(90), "on your right")
        XCTAssertEqual(GeoBearing.words(-50), "ahead on your left")
        XCTAssertEqual(GeoBearing.words(170), "behind you")
    }
}
