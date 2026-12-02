import XCTest
import simd
@testable import SpatialCore

final class SpatialReplayTests: XCTestCase {
    /// 30 Hz: open hand 1 s, pinch 0.5 s, open hand 1 s, hand away 0.5 s.
    private func session() -> [SpatialHandRecord] {
        var raw: [(Double, [HandSample])] = []
        var t = 0.0
        while t < 3.0 {
            let pinching: Bool = t >= 1.0 && t < 1.5
            let hands: [HandSample] = t < 2.5 ? [SyntheticHand.make(t: t, pinch: pinching)] : []
            raw.append((t, hands))
            t += 1.0 / 30
        }
        // What the phone would have recorded: the events its (identical) live step fired.
        var live = HandReplay()
        return raw.map { SpatialHandRecord(t: $0.0, hands: $0.1, events: live.step($0.1, t: $0.0)) }
    }

    func testEventCodes() {
        XCTAssertEqual(GestureEvent.pinchBegan(.zero).code, "pinchBegan")
        XCTAssertEqual(GestureEvent.poseChanged(.fist).code, "pose:fist")
        XCTAssertEqual(Handedness.left.tag, "L")
    }

    func testRoundTripAndDeterministicReplay() throws {
        let recs = session()
        let enc = JSONEncoder()
        var jsonl = "{\"t\":0,\"note\":\"a 10 Hz pose line, skipped\"}\n"
        for r in recs { jsonl += String(decoding: try enc.encode(r), as: UTF8.self) + "\n" }
        jsonl += "{\"k\":\"h\",\"t\":\"broken\"}\n"
        let parsed = OrbitRec.handRecords(jsonl: jsonl)
        XCTAssertEqual(parsed.records.count, recs.count)
        XCTAssertEqual(parsed.malformed, 1)
        XCTAssertEqual(HandReplay.mismatches(parsed.records), [], "replay must reproduce the recorded events exactly")
        let events = HandReplay.run(parsed.records)
        XCTAssertEqual(events.filter { $0.code == "R:pinchBegan" }.count, 1)
        XCTAssertEqual(events.filter { $0.code == "R:pinchEnded" }.count, 1)
    }

    func testMismatchIsReported() {
        var recs = session()
        let i = recs.firstIndex { $0.events.contains("R:pinchBegan") }!
        recs[i].events.removeAll { $0 == "R:pinchBegan" }
        XCTAssertEqual(HandReplay.mismatches(recs).count, 1)
    }

    func testDuplicateChiralityGetsItsOwnTrack() {
        var r = HandReplay()
        let a = SyntheticHand.make(t: 0)
        let b = SyntheticHand.make(t: 0, offset: SIMD2(400, 0))
        _ = r.step([a, b], t: 0)
        XCTAssertNotNil(r.tracks[.right])
        XCTAssertNotNil(r.tracks[.unknown])
    }

    func testScoring() {
        let events = HandReplay.run(session())
        let labels = [GestureLabel(from: 0, to: 0.9, label: "none"),
                      GestureLabel(from: 1.0, to: 1.5, label: "pinch"),
                      GestureLabel(from: 1.6, to: 2.4, label: "none")]
        let s = GestureScore.score(events: events, labels: labels)
        XCTAssertEqual(s.spans, 1)
        XCTAssertEqual(s.hits, 1)
        XCTAssertEqual(s.recall, 1)
        XCTAssertEqual(s.falseActivations, 0)
        XCTAssertEqual(s.precision, 1)
        XCTAssertEqual(s.noneSeconds, 1.7, accuracy: 1e-9)
        XCTAssertEqual(s.onsets.count, 1)
        XCTAssertLessThan(s.onsets[0], 0.25, "pinch onset within dwell + hysteresis")
    }

    func testFalseActivationCounted() {
        let events: [(t: Double, code: String)] = [(0.5, "R:pinchBegan"), (2.0, "L:pinchBegan")]
        let s = GestureScore.score(events: events, labels: [GestureLabel(from: 0, to: 60, label: "none")])
        XCTAssertEqual(s.falseActivations, 2)
        XCTAssertEqual(s.falsePerMinute, 2, accuracy: 1e-9)
        XCTAssertEqual(s.precision, 0)
    }

    func testWilsonLowerBound() {
        XCTAssertEqual(GestureScore.wilsonLower(5, 5), 0.566, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(GestureScore.wilsonLower(35, 35), 0.90)
        XCTAssertLessThan(GestureScore.wilsonLower(29, 29), 0.90)
        XCTAssertEqual(GestureScore.wilsonLower(0, 0), 0)
    }

    // MARK: real recordings (OrbitTests/SpatialCore/Fixtures/<name>.jsonl + <name>.labels.json)

    /// Every committed fixture must replay to exactly the events the phone fired, and its score is printed for
    /// SPATIAL-BENCHMARKS.md. No fixtures yet = nothing to check (the count is printed, not hidden).
    func testRecordedFixtures() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let sessions = files.filter { $0.pathExtension == "jsonl" }.sorted { $0.path < $1.path }
        print("FIXTURES \(sessions.count) recorded session(s)")
        for url in sessions {
            let parsed = OrbitRec.handRecords(jsonl: try String(contentsOf: url, encoding: .utf8))
            let name = url.deletingPathExtension().lastPathComponent
            XCTAssertEqual(parsed.malformed, 0, name)
            XCTAssertEqual(HandReplay.mismatches(parsed.records), [], "\(name): replay drifted from the live code")
            let labelsURL = dir.appendingPathComponent(name + ".labels.json")
            guard let data = try? Data(contentsOf: labelsURL),
                  let labels = try? JSONDecoder().decode([GestureLabel].self, from: data) else {
                print("FIXTURE \(name): \(parsed.records.count) passes, unlabelled")
                continue
            }
            let s = GestureScore.score(events: HandReplay.run(parsed.records), labels: labels)
            print(String(format: "FIXTURE %@: recall %ld/%ld (LB %.2f) precision %.2f false %.2f/min over %.0f s onset p50 %.0f ms",
                         name, s.hits, s.spans, GestureScore.wilsonLower(s.hits, s.spans), s.precision,
                         s.falsePerMinute, s.noneSeconds, (s.onsets.sorted().dropFirst(s.onsets.count / 2).first ?? 0) * 1000))
        }
    }
}
