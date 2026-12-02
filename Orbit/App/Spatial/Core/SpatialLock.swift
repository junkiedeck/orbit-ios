import Foundation
import simd

// ORBIT SPATIAL LOCK: multi-target tracking logic. Pure and deterministic. Each lock has a constant-velocity Kalman
// filter in **world** space (so the phone's own motion is already removed by ARKit), a state machine, an
// appearance baseline for re-identification, and a motion trail. Predictions are bounded and labelled; a lock is
// never handed to a different object: if nothing matches well enough, it goes to `lost`, visibly.

/// One axis of a constant-velocity Kalman filter: state (position, velocity), 2x2 covariance.
struct AxisKalman {
    var x: Float
    var v: Float = 0
    var p00: Float
    var p01: Float = 0
    var p11: Float

    init(x: Float, positionVariance: Float = 0.01, velocityVariance: Float = 1.0) {
        self.x = x
        p00 = positionVariance
        p11 = velocityVariance
    }

    /// White-acceleration process noise with spectral density `q` (m²/s³).
    mutating func predict(dt: Float, q: Float) {
        guard dt > 0 else { return }
        x += v * dt
        let dt2: Float = dt * dt
        let n00: Float = p00 + dt * (2 * p01 + dt * p11) + q * dt2 * dt / 3
        let n01: Float = p01 + dt * p11 + q * dt2 / 2
        let n11: Float = p11 + q * dt
        p00 = n00
        p01 = n01
        p11 = n11
    }

    /// Normalised innovation squared for measurement `z` with variance `r`.
    func nis(_ z: Float, r: Float) -> Float {
        let y: Float = z - x
        return y * y / (p00 + r)
    }

    mutating func update(_ z: Float, r: Float) {
        let s: Float = p00 + r
        let k0: Float = p00 / s
        let k1: Float = p01 / s
        let y: Float = z - x
        x += k0 * y
        v += k1 * y
        let n00: Float = (1 - k0) * p00
        let n01: Float = (1 - k0) * p01
        let n11: Float = p11 - k1 * p01
        p00 = n00
        p01 = n01
        p11 = n11
    }
}

struct KalmanCV3 {
    private(set) var axes: [AxisKalman]
    var q: Float

    init(position p: SIMD3<Float>, q: Float = 0.5) {
        axes = [AxisKalman(x: p.x), AxisKalman(x: p.y), AxisKalman(x: p.z)]
        self.q = q
    }

    var position: SIMD3<Float> { SIMD3<Float>(axes[0].x, axes[1].x, axes[2].x) }
    var velocity: SIMD3<Float> { SIMD3<Float>(axes[0].v, axes[1].v, axes[2].v) }
    /// 1-sigma position uncertainty (metres), the largest axis.
    var sigma: Float { sqrt(max(axes[0].p00, max(axes[1].p00, axes[2].p00))) }

    mutating func predict(dt: Float) {
        for i in 0..<3 { axes[i].predict(dt: dt, q: q) }
    }

    /// Mahalanobis distance² of a measurement (sum over axes; χ² with 3 dof: 11.3 ≈ 99%).
    func gate(_ z: SIMD3<Float>, r: Float) -> Float {
        axes[0].nis(z.x, r: r) + axes[1].nis(z.y, r: r) + axes[2].nis(z.z, r: r)
    }

    mutating func update(_ z: SIMD3<Float>, r: Float) {
        axes[0].update(z.x, r: r)
        axes[1].update(z.y, r: r)
        axes[2].update(z.z, r: r)
    }

    /// Where the filter expects the target `dt` seconds after its last update, without changing it.
    func extrapolate(_ dt: Float) -> SIMD3<Float> {
        position + velocity * dt
    }
}

enum LockState: String, Codable {
    case detected, tracked, locked, moving, occluded, predicting, reacquiring, lost

    /// States where the shown position is a live observation (not a prediction).
    var isObserved: Bool { self == .detected || self == .tracked || self == .locked || self == .moving }
}

/// Re-identification by appearance. The scale of feature-print distances depends on the Vision revision, so the
/// lock learns its own: the spread of distances between views of the *same* object while it's tracked. A
/// candidate matches only if it's within `factor` × that spread (with a floor and a ceiling).
struct AppearanceGate {
    private(set) var selfDistances: [Float] = []
    var factor: Float = 2.2
    var minimumSamples = 2

    init() {}

    mutating func learn(_ d: Float) {
        guard d.isFinite, d >= 0 else { return }
        selfDistances.append(d)
        if selfDistances.count > 12 { selfDistances.removeFirst() }
    }

    var ready: Bool { selfDistances.count >= minimumSamples }

    /// The largest distance still accepted as the same object (nil until the baseline is learnt).
    var threshold: Float? {
        guard ready else { return nil }
        let sorted: [Float] = selfDistances.sorted()
        let p80: Float = sorted[min(sorted.count - 1, Int(Float(sorted.count - 1) * 0.8))]
        return max(p80 * factor, 1e-3)
    }

    func accepts(_ d: Float) -> Bool {
        guard let t = threshold else { return false }
        return d <= t
    }
}

struct LockConfig {
    /// Measurement noise of a raycast position (m²): ~3 cm.
    var measurementVariance: Float = 0.0009
    /// Above this speed (m/s, filtered) the target counts as moving.
    var movingSpeed: Float = 0.08
    var occludedAfter: Double = 0.15
    /// Predictions are shown at most this long after the last observation.
    var predictionHorizon: Double = 1.0
    var lostAfter: Double = 8.0
    /// χ² gate (3 dof, 99%) for accepting a position measurement.
    var gate: Float = 11.3
    var trailLength = 45
}

struct SpatialLockTrack: Identifiable {
    let id: UUID
    let name: String
    let created: Double
    private(set) var state: LockState = .detected
    private(set) var filter: KalmanCV3
    private(set) var lastObserved: Double
    private(set) var lastUpdate: Double
    private(set) var observations = 0
    private(set) var trail: [SIMD3<Float>] = []
    var appearance = AppearanceGate()
    let config: LockConfig

    init(id: UUID = UUID(), name: String, position: SIMD3<Float>, t: Double, config: LockConfig = LockConfig()) {
        self.id = id
        self.name = name
        created = t
        filter = KalmanCV3(position: position)
        lastObserved = t
        lastUpdate = t
        self.config = config
        trail = [position]
        observations = 1
    }

    var speed: Float { simd_length(filter.velocity) }

    /// A 2D-tracked observation without a 3D fix (no surface behind it): still evidence the target is there.
    mutating func observe2D(t: Double) {
        lastObserved = t
        if !state.isObserved { state = .tracked }
    }

    /// A 3D observation. Returns false (and ignores it) if it fails the gate: a jump that big is another object.
    @discardableResult
    mutating func observe(_ p: SIMD3<Float>, t: Double) -> Bool {
        let dt: Float = Float(max(t - lastUpdate, 0))
        var f: KalmanCV3 = filter
        f.predict(dt: dt)
        // After a long gap the filter's uncertainty has grown, so the gate opens on its own.
        guard observations < 3 || f.gate(p, r: config.measurementVariance) <= config.gate else { return false }
        f.update(p, r: config.measurementVariance)
        filter = f
        lastUpdate = t
        lastObserved = t
        observations += 1
        trail.append(f.position)
        if trail.count > config.trailLength { trail.removeFirst(trail.count - config.trailLength) }
        if observations < 3 {
            state = .tracked
        } else {
            state = speed > config.movingSpeed ? .moving : .locked
        }
        return true
    }

    /// Call each tick the target wasn't observed.
    mutating func miss(t: Double) {
        guard state != .lost else { return }
        let gap: Double = t - lastObserved
        if gap >= config.lostAfter {
            state = .lost
        } else if gap >= config.predictionHorizon {
            state = .reacquiring
        } else if gap >= config.occludedAfter {
            state = speed > config.movingSpeed ? .predicting : .occluded
        }
    }

    /// Re-acquired by appearance after a gap: resets velocity trust a little but keeps identity.
    mutating func reacquire(_ p: SIMD3<Float>, t: Double) {
        let keep: Int = observations
        filter = KalmanCV3(position: p)
        lastUpdate = t
        lastObserved = t
        observations = max(keep, 3)
        trail.append(p)
        state = .locked
    }

    /// The position to draw now, with honest provenance. Nil once the prediction horizon has passed.
    func estimate(at t: Double) -> Estimate<SIMD3<Float>>? {
        let since: Double = t - lastUpdate
        if state.isObserved || since < 0.05 {
            return Estimate(value: filter.position, provenance: .arkitTracked, confidence: 0.9, timestamp: lastUpdate)
        }
        guard state != .lost, since <= config.predictionHorizon else { return nil }
        let p: SIMD3<Float> = filter.extrapolate(Float(since))
        let conf: Float = Float(max(0, 1 - since / config.predictionHorizon)) * 0.6
        return Estimate(value: p, provenance: .predicted(horizon: since), confidence: conf, timestamp: t)
    }
}
