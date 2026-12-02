import XCTest
@testable import BioCore

final class BioCoreTests: XCTestCase {
    /// SplitMix64: the same noise on every machine (the expected numbers were worked out with it).
    struct Noise {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &+ 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func uniform() -> Double { Double(next() >> 11) / 9_007_199_254_740_992.0 }

        mutating func gauss() -> Double {
            let u1: Double = max(uniform(), 1e-12)
            let u2: Double = uniform()
            return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
        }
    }

    /// A face on camera: skin colour with a pulse (green moves most), light drifting slowly, sensor noise, and a
    /// camera that doesn't keep perfect time.
    func face(bpm: Double, seconds: Double = 21, amp: Double = 0.004, noise: Double = 0.0005,
              seed: UInt64 = 7) -> [BioSample] {
        var rng = Noise(state: seed)
        var out: [BioSample] = []
        var t = 0.0
        while t < seconds {
            let beat: Double = sin(2 * Double.pi * bpm / 60 * t)
            let light: Double = 1 + 0.02 * sin(2 * Double.pi * 0.15 * t) + 0.01 * t / seconds
            let nr = rng.gauss()
            let ng = rng.gauss()
            let nb = rng.gauss()
            let r: Double = 180 * light * (1 + amp * 0.33 * beat) + noise * 180 * nr
            let g: Double = 120 * light * (1 + amp * 0.77 * beat) + noise * 120 * ng
            let b: Double = 100 * light * (1 + amp * 0.53 * beat) + noise * 100 * nb
            out.append(BioSample(t: t, r: r, g: g, b: b))
            t += 1.0 / 30.0 + rng.uniform() * 0.004 - 0.002
        }
        return out
    }

    func testReadsThePulseItWasGiven() {
        for bpm in [52.0, 72.0, 96.0, 130.0] {
            guard let r = BioPulse.reading(face(bpm: bpm)) else { return XCTFail("no reading at \(bpm)") }
            XCTAssertEqual(r.bpm, bpm, accuracy: 1, "at \(bpm)")
            XCTAssertGreaterThan(r.confidence, 0.8, "at \(bpm)")
            XCTAssertTrue(r.sure, "at \(bpm)")
            XCTAssertEqual(r.seconds, BioPulse.window, accuracy: 0.1)
        }
    }

    func testNoiseAloneIsNeverAPulse() {
        for seed: UInt64 in 1...5 {
            let r = BioPulse.reading(face(bpm: 72, amp: 0, seed: seed))
            XCTAssertNotNil(r, "seed \(seed)")
            XCTAssertLessThan(r?.confidence ?? 1, 0.3, "seed \(seed)")
            XCTAssertFalse(r?.sure ?? true, "seed \(seed)")
        }
    }

    func testNeedsTenSecondsThenReadsEarly() {
        XCTAssertNil(BioPulse.reading(face(bpm: 72, seconds: 8)))
        XCTAssertNil(BioPulse.reading([]))
        let early = BioPulse.reading(face(bpm: 72, seconds: 12))
        XCTAssertEqual(early?.bpm ?? 0, 72, accuracy: 1)
        XCTAssertGreaterThan(early?.confidence ?? 0, 0.6)
    }

    func testSamplesKeepTheLastStretchAndStartOverAfterAGap() {
        var s = BioSamples()
        for i in 0..<900 { s.add(BioSample(t: Double(i) / 30, r: 1, g: 1, b: 1)) }      // 30 s of frames
        XCTAssertEqual(s.seconds, BioPulse.keep, accuracy: 0.05)
        s.add(BioSample(t: 31.5, r: 1, g: 1, b: 1))                                     // the face was gone 1.5 s
        XCTAssertEqual(s.items.count, 1)
        s.add(BioSample(t: 31.0, r: 1, g: 1, b: 1))                                     // time went backwards
        XCTAssertEqual(s.items.count, 1)
        s.clear()
        XCTAssertEqual(s.seconds, 0)
        XCTAssertNil(s.reading)
    }

    func testStressIsAgainstYourOwnCalm() {
        XCTAssertEqual(BioStress.level(75, calm: 70), .calm)
        XCTAssertEqual(BioStress.level(80, calm: 70), .up)
        XCTAssertEqual(BioStress.level(88, calm: 70), .high)
        XCTAssertEqual(BioStress.words(84, calm: 70), "A bit up: 14 over your calm 70.")
        XCTAssertEqual(BioStress.words(64, calm: 70), "Calm: 6 under your calm 70.")
        XCTAssertEqual(BioStress.words(72, calm: 70), "Calm: about your calm 70.")
        XCTAssertEqual(BioStress.words(95, calm: 70), "Wound up: 25 over your calm 70. The 60 s breathing helps.")
        XCTAssertTrue(BioStress.words(84, calm: nil).hasPrefix("Tap"))
    }

    func testBreathingIsInForFourOutForSixSixTimes() {
        let start = BioBreath.phase(at: 0)
        XCTAssertTrue(start.inhaling)
        XCTAssertEqual(start.scale, 0.55, accuracy: 1e-9)
        XCTAssertEqual(start.secondsLeft, 60)
        XCTAssertEqual(BioBreath.phase(at: 2).scale, 0.775, accuracy: 1e-9)
        let full = BioBreath.phase(at: 4)
        XCTAssertFalse(full.inhaling)
        XCTAssertEqual(full.scale, 1, accuracy: 1e-9)
        XCTAssertEqual(BioBreath.phase(at: 7).progress, 0.5, accuracy: 1e-9)
        XCTAssertTrue(BioBreath.phase(at: 10).inhaling)
        let last = BioBreath.phase(at: 59.5)
        XCTAssertFalse(last.inhaling)
        XCTAssertEqual(last.secondsLeft, 1)
        XCTAssertFalse(last.done)
        XCTAssertTrue(BioBreath.phase(at: 60).done)
    }
}
