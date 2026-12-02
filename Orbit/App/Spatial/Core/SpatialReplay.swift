import Foundation
import simd

// ORBIT SPATIAL REPLAY. Feeds recorded hand results back through the same smoothing + gesture logic the rig runs
// live, so gesture behaviour can be measured and tuned on the PC (CI) from real recordings, without the phone.
//
// orbitrec/2 adds one "h" line per hand pass (every Vision result, not the 10 Hz pose sampling) carrying the raw
// samples and the gesture events the phone fired. Replaying those samples must reproduce those events: that's
// the check that the replay still matches the live code. Keep `HandReplay.step` in sync with
// `SpatialRig.handleHands` (key assignment, smoothing, update, missing + reset after `lossReset`).

/// One hand pass as recorded: the raw samples Vision returned and the gesture events the phone fired for them.
struct SpatialHandRecord: Codable, Equatable {
    var k: String = "h"
    var t: Double
    var hands: [HandSample]
    var events: [String]
}

/// One lock after a lock pass (orbitrec/2 "l" lines): for identity-switch and occlusion analysis (S3).
struct SpatialLockRecord: Codable, Equatable {
    var k: String = "l"
    var t: Double
    var name: String
    var state: String
    /// World position (filtered), metres.
    var position: [Float]
    var speed: Float
}

extension GestureEvent {
    /// Stable text form for recordings and replay comparisons (positions left out: they're floats).
    var code: String {
        switch self {
        case .pinchBegan: return "pinchBegan"
        case .pinchMoved: return "pinchMoved"
        case .pinchHeld: return "pinchHeld"
        case .pinchEnded: return "pinchEnded"
        case .pinchCancelled: return "pinchCancelled"
        case .poseChanged(let p): return "pose:" + p.rawValue
        }
    }
}

extension Handedness {
    var tag: String { self == .left ? "L" : self == .right ? "R" : "?" }
}

enum OrbitRec {
    /// The "h" lines of a session.jsonl (other line kinds are skipped; malformed lines are counted, not fatal).
    static func handRecords(jsonl: String) -> (records: [SpatialHandRecord], malformed: Int) {
        let decoder = JSONDecoder()
        var out: [SpatialHandRecord] = []
        var bad = 0
        for line in jsonl.split(whereSeparator: \.isNewline) where line.contains("\"k\":\"h\"") {
            if let r = try? decoder.decode(SpatialHandRecord.self, from: Data(line.utf8)) {
                out.append(r)
            } else {
                bad += 1
            }
        }
        return (out.sorted { $0.t < $1.t }, bad)
    }
}

/// The live hand step, without SceneKit: key assignment, 1€ smoothing, gesture update, loss handling.
struct HandReplay {
    struct Track {
        var smoother = HandSmoother()
        var engine: GestureEngine
        var lastSeen: Double = 0
    }

    var config: GestureConfig
    var lossReset: Double = 0.25
    private(set) var tracks: [Handedness: Track] = [:]

    init(config: GestureConfig = GestureConfig()) {
        self.config = config
    }

    /// One pass. Returns events as "R:pinchBegan"-style codes, in the order the rig would handle them.
    mutating func step(_ samples: [HandSample], t: Double) -> [String] {
        var codes: [String] = []
        var used = Set<Handedness>()
        var assigned: [(Handedness, HandSample)] = []
        for s in samples {
            var key: Handedness = s.handedness
            if used.contains(key) { key = .unknown }
            guard !used.contains(key) else { continue }
            used.insert(key)
            assigned.append((key, s))
        }
        for (key, sample) in assigned {
            var track: Track = tracks[key] ?? Track(engine: GestureEngine(config: config))
            let smooth: HandSample = track.smoother.smooth(sample)
            track.lastSeen = t
            codes += track.engine.update(smooth).map { key.tag + ":" + $0.code }
            tracks[key] = track
        }
        for key in Array(tracks.keys) where !used.contains(key) {
            guard var track = tracks[key] else { continue }
            codes += track.engine.missing(at: t).map { key.tag + ":" + $0.code }
            if t - track.lastSeen > lossReset { track.smoother.reset() }
            tracks[key] = track
        }
        return codes
    }

    /// Replays a whole session. Returns (t, code) for every event.
    static func run(_ records: [SpatialHandRecord], config: GestureConfig = GestureConfig()) -> [(t: Double, code: String)] {
        var r = HandReplay(config: config)
        var out: [(Double, String)] = []
        for rec in records {
            for c in r.step(rec.hands, t: rec.t) { out.append((rec.t, c)) }
        }
        return out
    }

    /// Events the phone recorded vs events the replay produced, ignoring pinchMoved (it fires every frame).
    static func mismatches(_ records: [SpatialHandRecord], config: GestureConfig = GestureConfig()) -> [String] {
        var r = HandReplay(config: config)
        var out: [String] = []
        for rec in records {
            let got: [String] = r.step(rec.hands, t: rec.t).filter { !$0.hasSuffix("pinchMoved") }
            let want: [String] = rec.events.filter { !$0.hasSuffix("pinchMoved") }
            if got != want { out.append(String(format: "t=%.3f want %@ got %@", rec.t, want.description, got.description)) }
        }
        return out
    }
}

// MARK: - Labels and scoring

/// A labelled time span in a recording. label: "pinch" (a deliberate short pinch), "hold" (a pinch held to lock),
/// "none" (normal hand movement where nothing should fire), "away" (hand out of view).
struct GestureLabel: Codable, Equatable {
    var from: Double
    var to: Double
    var label: String
}

struct GestureScore: Equatable {
    /// Deliberate pinch/hold spans that got a pinchBegan inside them.
    var hits: Int
    var spans: Int
    /// pinchBegan events inside labelled spans: on target / anywhere labelled.
    var truePositives: Int
    var activations: Int
    /// pinchBegan inside "none" spans, and how long those spans are.
    var falseActivations: Int
    var noneSeconds: Double
    /// Seconds from span start to its first pinchBegan, one per hit span.
    var onsets: [Double]

    var recall: Double { spans == 0 ? 0 : Double(hits) / Double(spans) }
    var precision: Double { activations == 0 ? 0 : Double(truePositives) / Double(activations) }
    var falsePerMinute: Double { noneSeconds <= 0 ? 0 : Double(falseActivations) / (noneSeconds / 60) }

    static func score(events: [(t: Double, code: String)], labels: [GestureLabel], slack: Double = 0.15) -> GestureScore {
        let begins: [Double] = events.filter { $0.code.hasSuffix(":pinchBegan") }.map { $0.t }
        var s = GestureScore(hits: 0, spans: 0, truePositives: 0, activations: 0, falseActivations: 0,
                             noneSeconds: 0, onsets: [])
        for l in labels {
            let inSpan: [Double] = begins.filter { $0 >= l.from - slack && $0 <= l.to + slack }
            switch l.label {
            case "pinch", "hold":
                s.spans += 1
                s.activations += inSpan.count
                if let first = inSpan.min() {
                    s.hits += 1
                    s.truePositives += 1                    // the first begin is the intended one
                    s.onsets.append(max(0, first - l.from))
                }
            case "none":
                let strict: [Double] = begins.filter { $0 >= l.from && $0 <= l.to }
                s.falseActivations += strict.count
                s.activations += strict.count
                s.noneSeconds += max(0, l.to - l.from)
            default:
                break
            }
        }
        return s
    }

    /// 95% Wilson lower bound of k/n.
    static func wilsonLower(_ k: Int, _ n: Int, z: Double = 1.96) -> Double {
        guard n > 0 else { return 0 }
        let p: Double = Double(k) / Double(n)
        let nn: Double = Double(n)
        let d: Double = 1 + z * z / nn
        let c: Double = p + z * z / (2 * nn)
        let r: Double = z * ((p * (1 - p) / nn + z * z / (4 * nn * nn)).squareRoot())
        return (c - r) / d
    }
}
