import Foundation

// ORBIT 3.0 phase 2 (ears): head gestures from AirPods head tracking. Pure Swift, unit-tested on the CI Mac
// (`swift test`, target EarsCore); the app feeds it CMHeadphoneMotionManager attitude samples (EarsShared.swift).

/// A deliberate head gesture: a nod (yes) or a head shake (no).
enum HeadGesture: String, Equatable {
    case nod, shake
}

/// The turning points of one noisy angle signal: a zigzag that ignores wiggles smaller than `jitter`.
/// Each confirmed point carries the LAST time the head was still near it, so a long pause before a gesture
/// never stretches the gesture's measured duration.
struct HeadZigZag {
    struct Point: Equatable {
        var t: Double
        var v: Double
    }

    let jitter: Double
    private(set) var points: [Point] = []       // confirmed turning points (the first is where tracking started)
    private(set) var extreme: Point?            // the furthest point of the move in progress (not yet confirmed)
    private var dir = 0                         // +1 rising, -1 falling, 0 not moving yet

    init(jitter: Double) {
        self.jitter = jitter
    }

    mutating func reset() {
        points.removeAll()
        extreme = nil
        dir = 0
    }

    mutating func add(t: Double, v: Double) {
        guard var e = extreme else {
            extreme = Point(t: t, v: v)
            points = [Point(t: t, v: v)]
            return
        }
        switch dir {
        case 0:
            if v > e.v + jitter {
                dir = 1
                extreme = Point(t: t, v: v)
            } else if v < e.v - jitter {
                dir = -1
                extreme = Point(t: t, v: v)
            } else {
                e.t = t                                     // still holding: the start moves forward with time
                extreme = e
                points[points.count - 1].t = t
            }
        case 1:
            if v >= e.v {
                extreme = Point(t: t, v: v)
            } else if v < e.v - jitter {
                append(e)
                dir = -1
                extreme = Point(t: t, v: v)
            } else if v > e.v - jitter * 0.5 {
                e.t = t                                     // resting near the top
                extreme = e
            }
        default:
            if v <= e.v {
                extreme = Point(t: t, v: v)
            } else if v > e.v + jitter {
                append(e)
                dir = 1
                extreme = Point(t: t, v: v)
            } else if v < e.v + jitter * 0.5 {
                e.t = t                                     // resting near the bottom
                extreme = e
            }
        }
    }

    private mutating func append(_ p: Point) {
        points.append(p)
        if points.count > 12 { points.removeFirst(points.count - 12) }
    }
}

/// Turns AirPods attitude samples into nods and shakes.
/// - nod: the head tips (pitch) by at least `nodSwing` and comes most of the way back within `nodWindow`,
///   while the yaw stays still. Direction doesn't matter (down-up or up-down).
/// - shake: the yaw swings at least three times, alternating, each at least `shakeSwing`, within `shakeWindow`,
///   while the pitch stays still. Looking left and then right (two swings) is not a shake.
/// After a gesture nothing fires for `cooldown` seconds, so one nod is one yes.
struct HeadGestureDetector {
    struct Config {
        var nodSwing = 0.14             // ~8 degrees
        var nodReturn = 0.6             // share of the swing that has to come back
        var nodWindow = 1.1             // seconds
        var nodMinDuration = 0.12
        var shakeSwing = 0.12           // ~7 degrees
        var shakeWindow = 1.6
        var shakeSwingTime = 0.55       // each swing of a shake is quick; slowly looking around is not a shake
        var crossLimit = 0.14           // how far the other axis may move during a gesture (~8 degrees)
        var jitter = 0.035              // ~2 degrees: smaller wiggles are noise
        var cooldown = 0.9
    }

    struct Sample {
        let t: Double
        let pitch: Double
        let yaw: Double
    }

    var config: Config
    private var pitch: HeadZigZag
    private var yaw: HeadZigZag
    private var recent: [Sample] = []
    private var lastYaw: Double?
    private var yawUnwrap = 0.0
    private var quietUntil = -Double.infinity
    private var freshAfterQuiet = false          // forget the motion made during the cooldown once it ends

    init(config: Config = Config()) {
        self.config = config
        pitch = HeadZigZag(jitter: config.jitter)
        yaw = HeadZigZag(jitter: config.jitter)
    }

    mutating func reset() {
        pitch.reset()
        yaw.reset()
        recent.removeAll()
        lastYaw = nil
        yawUnwrap = 0
    }

    /// One attitude sample (radians, any reference frame). Returns a gesture the moment it completes.
    mutating func add(t: Double, pitch p: Double, yaw rawYaw: Double) -> HeadGesture? {
        // yaw jumps from +pi to -pi when the head passes behind; unwrap it into one continuous angle
        if let last = lastYaw {
            let d = rawYaw - last
            if d > .pi { yawUnwrap -= 2 * .pi } else if d < -.pi { yawUnwrap += 2 * .pi }
        }
        lastYaw = rawYaw
        let y = rawYaw + yawUnwrap
        recent.append(Sample(t: t, pitch: p, yaw: y))
        let keep = t - max(config.nodWindow, config.shakeWindow) - 0.5
        if let i = recent.firstIndex(where: { $0.t >= keep }), i > 0 { recent.removeFirst(i) }
        pitch.add(t: t, v: p)
        yaw.add(t: t, v: y)
        guard t >= quietUntil else { return nil }
        if freshAfterQuiet {
            // the tail of the last gesture (a second nod, the rest of a shake) is not a new gesture
            freshAfterQuiet = false
            pitch.reset()
            yaw.reset()
            pitch.add(t: t, v: p)
            yaw.add(t: t, v: y)
            return nil
        }
        let g: HeadGesture? = isShake(t: t, y: y) ? .shake : (isNod(t: t, p: p) ? .nod : nil)
        if let g {
            quietUntil = t + config.cooldown
            freshAfterQuiet = true
            pitch.reset()
            yaw.reset()
            pitch.add(t: t, v: p)
            yaw.add(t: t, v: y)
            return g
        }
        return nil
    }

    private func isNod(t: Double, p: Double) -> Bool {
        let pts = pitch.points
        guard pts.count >= 2 else { return false }
        let a = pts[pts.count - 2]
        let b = pts[pts.count - 1]
        let swing = b.v - a.v
        guard abs(swing) >= config.nodSwing else { return false }
        let back = p - b.v
        guard back * swing < 0, abs(back) >= config.nodReturn * abs(swing) else { return false }
        let duration = t - a.t
        guard duration >= config.nodMinDuration, duration <= config.nodWindow else { return false }
        return range(\.yaw, from: a.t, to: t) <= config.crossLimit
    }

    private func isShake(t: Double, y: Double) -> Bool {
        let pts = yaw.points
        guard pts.count >= 3 else { return false }
        let a = pts[pts.count - 3]
        let b = pts[pts.count - 2]
        let c = pts[pts.count - 1]
        let s1 = b.v - a.v
        let s2 = c.v - b.v
        let s3 = y - c.v
        guard abs(s1) >= config.shakeSwing, abs(s2) >= config.shakeSwing, abs(s3) >= config.shakeSwing else { return false }
        guard s1 * s2 < 0, s2 * s3 < 0 else { return false }
        guard t - a.t <= config.shakeWindow else { return false }
        let quick = config.shakeSwingTime
        guard b.t - a.t <= quick, c.t - b.t <= quick, t - c.t <= quick else { return false }
        return range(\.pitch, from: a.t, to: t) <= config.crossLimit * 1.4
    }

    private func range(_ key: KeyPath<Sample, Double>, from t0: Double, to t1: Double) -> Double {
        var lo = Double.infinity
        var hi = -Double.infinity
        for s in recent where s.t >= t0 - 0.02 && s.t <= t1 + 0.02 {
            let v = s[keyPath: key]
            lo = min(lo, v)
            hi = max(hi, v)
        }
        return hi >= lo ? hi - lo : 0
    }
}
