import Foundation
import simd

// ORBIT's gesture engine. Classifies hand poses from joint geometry, then decides gestures over time: thresholds
// with hysteresis, minimum dwell, cancel on tracking loss, and an interaction lock (while a pinch is active it owns
// the hand; pose changes are ignored until release). Pure and deterministic, so recorded sessions replay in tests.

enum HandPose: String, Codable {
    case none, openPalm, fist, point, other
}

enum GestureEvent: Equatable {
    case pinchBegan(SIMD2<Float>)
    case pinchMoved(SIMD2<Float>)
    /// The pinch has been held past `holdAfter` without releasing.
    case pinchHeld(SIMD2<Float>)
    case pinchEnded(SIMD2<Float>)
    /// The hand was lost mid-pinch: whatever the pinch was doing should be undone, not committed.
    case pinchCancelled
    case poseChanged(HandPose)
}

struct GestureConfig {
    /// Thumb-to-index distance over palm length. Enter below `pinchEnter`, leave above `pinchExit`.
    var pinchEnter: Float = 0.28
    var pinchExit: Float = 0.42
    /// Consecutive samples needed to enter / leave a pinch.
    var enterSamples: Int = 2
    var exitSamples: Int = 2
    var holdAfter: Double = 0.35
    /// Without a sample for this long the hand counts as lost.
    var lostAfter: Double = 0.25
    /// A pose must persist this long before it becomes the hand's pose.
    var poseDwell: Double = 0.12
    /// Finger extension (wrist-to-tip over wrist-to-PIP): above = extended, below `curled` = curled.
    var extended: Float = 1.15
    var curled: Float = 1.0
}

/// Geometry of one hand sample, scale-free.
struct HandFeatures: Equatable {
    /// Palm length in pixels (wrist to middle knuckle).
    var scale: Float
    /// Thumb tip to index tip over palm length (nil if either tip is missing).
    var pinchRatio: Float?
    /// Index, middle, ring, little: wrist-to-tip over wrist-to-PIP (nil if a joint is missing).
    var fingerExtension: [Float?]
    /// Angle of the palm axis (wrist to middle knuckle) in image space, degrees.
    var palmAngle: Float
    /// Midpoint of thumb and index tips.
    var pinchPoint: SIMD2<Float>?

    static let fingers: [(HandJoint, HandJoint)] = [
        (.indexPIP, .indexTip), (.middlePIP, .middleTip), (.ringPIP, .ringTip), (.littlePIP, .littleTip),
    ]

    init?(_ s: HandSample) {
        guard let wrist = s.points[.wrist], let mid = s.points[.middleMCP] else { return nil }
        let scale: Float = simd_distance(wrist, mid)
        guard scale > 12 else { return nil }
        self.scale = scale
        let axis: SIMD2<Float> = mid - wrist
        palmAngle = atan2(axis.y, axis.x) * 180 / Float.pi
        if let t = s.points[.thumbTip], let i = s.points[.indexTip] {
            pinchRatio = simd_distance(t, i) / scale
            pinchPoint = (t + i) * 0.5
        } else {
            pinchRatio = nil
            pinchPoint = nil
        }
        fingerExtension = HandFeatures.fingers.map { pip, tip -> Float? in
            guard let p = s.points[pip], let q = s.points[tip] else { return nil }
            let toPip: Float = simd_distance(wrist, p)
            guard toPip > 1 else { return nil }
            return simd_distance(wrist, q) / toPip
        }
    }

    func pose(_ c: GestureConfig) -> HandPose {
        let ext: [Bool?] = fingerExtension.map { e -> Bool? in
            guard let e else { return nil }
            if e >= c.extended { return true }
            if e <= c.curled { return false }
            return nil
        }
        if ext.allSatisfy({ $0 == true }), (pinchRatio ?? 1) > 0.55 { return .openPalm }
        if ext.allSatisfy({ $0 == false }) { return .fist }
        if ext[0] == true, ext[1] == false, ext[2] == false, ext[3] == false { return .point }
        return .other
    }
}

struct GestureEngine {
    var config: GestureConfig

    private(set) var pinching = false
    private(set) var pinchHeld = false
    private(set) var pose: HandPose = .none
    private(set) var pinchPoint: SIMD2<Float>? = nil
    /// Wrist roll since the pinch began, degrees (positive = clockwise in the image, whose y axis points down).
    private(set) var roll: Float = 0
    private(set) var lastFeatures: HandFeatures? = nil

    private var enterCount = 0
    private var exitCount = 0
    private var pinchStart: Double = 0
    private var rollBase: Float = 0
    private var candidate: HandPose = .none
    private var candidateSince: Double = 0
    private var lastSeen: Double? = nil

    init(config: GestureConfig = GestureConfig()) {
        self.config = config
    }

    /// A short label for the HUD.
    var stateLabel: String {
        if pinching { return pinchHeld ? "pinch-hold" : "pinch" }
        return pose == .none ? "—" : pose.rawValue
    }

    mutating func update(_ s: HandSample) -> [GestureEvent] {
        lastSeen = s.timestamp
        guard let f = HandFeatures(s) else { return [] }
        lastFeatures = f
        var events: [GestureEvent] = []

        // Pinch, with hysteresis and a sample count each way. A missing tip mid-pinch is not a release.
        if let ratio = f.pinchRatio, let point = f.pinchPoint {
            if !pinching {
                enterCount = ratio < config.pinchEnter ? enterCount + 1 : 0
                if enterCount >= config.enterSamples {
                    pinching = true
                    pinchHeld = false
                    pinchStart = s.timestamp
                    rollBase = f.palmAngle
                    roll = 0
                    exitCount = 0
                    pinchPoint = point
                    events.append(.pinchBegan(point))
                }
            } else {
                exitCount = ratio > config.pinchExit ? exitCount + 1 : 0
                pinchPoint = point
                roll = GestureEngine.wrap(f.palmAngle - rollBase)
                if exitCount >= config.exitSamples {
                    pinching = false
                    pinchHeld = false
                    enterCount = 0
                    events.append(.pinchEnded(point))
                } else {
                    events.append(.pinchMoved(point))
                    if !pinchHeld, s.timestamp - pinchStart >= config.holdAfter {
                        pinchHeld = true
                        events.append(.pinchHeld(point))
                    }
                }
            }
        }

        // Pose, only when no pinch owns the hand, and only once it has held for the dwell time.
        if !pinching {
            let p: HandPose = f.pose(config)
            if p != candidate {
                candidate = p
                candidateSince = s.timestamp
            }
            if candidate != pose, s.timestamp - candidateSince >= config.poseDwell {
                pose = candidate
                events.append(.poseChanged(pose))
            }
        }
        return events
    }

    /// Call when a frame was processed and this hand wasn't in it.
    mutating func missing(at t: Double) -> [GestureEvent] {
        guard let seen = lastSeen, t - seen >= config.lostAfter else { return [] }
        var events: [GestureEvent] = []
        if pinching { events.append(.pinchCancelled) }
        if pose != .none { events.append(.poseChanged(.none)) }
        pinching = false
        pinchHeld = false
        pinchPoint = nil
        pose = .none
        candidate = .none
        enterCount = 0
        exitCount = 0
        roll = 0
        lastSeen = nil
        lastFeatures = nil
        return events
    }

    /// Wraps degrees into -180...180.
    static func wrap(_ d: Float) -> Float {
        var x: Float = d.truncatingRemainder(dividingBy: 360)
        if x > 180 { x -= 360 }
        if x < -180 { x += 360 }
        return x
    }
}
