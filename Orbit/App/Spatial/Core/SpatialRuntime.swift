import Foundation
import simd

// Measurement and scheduling for Spatial: rate and latency meters for the HUD, the thermal load ladder, and the
// world model of things the user has pinned.

/// Rate (Hz) over a sliding window of event times, and an exponential average of a duration (ms).
struct RateMeter {
    var window: Double = 1.0
    private var times: [Double] = []

    init(window: Double = 1.0) {
        self.window = window
    }

    mutating func tick(_ t: Double) {
        times.append(t)
        let cutoff: Double = t - window
        if let firstKeep = times.firstIndex(where: { $0 >= cutoff }), firstKeep > 0 {
            times.removeFirst(firstKeep)
        }
    }

    /// Events per second over the window ending at `now`.
    func rate(now: Double) -> Double {
        let recent: Int = times.filter { $0 >= now - window }.count
        return Double(recent) / window
    }
}

struct LatencyMeter {
    private(set) var averageMs: Double = 0
    private(set) var lastMs: Double = 0
    private(set) var samples = 0
    /// The most recent `capacity` values, for percentiles (averages hide the spikes people feel).
    private var window: [Double] = []
    private var next = 0
    var capacity = 240

    init() {}

    mutating func add(seconds: Double) {
        add(ms: seconds * 1000)
    }

    mutating func add(ms: Double) {
        guard ms.isFinite, ms >= 0 else { return }
        lastMs = ms
        averageMs = samples == 0 ? lastMs : averageMs * 0.9 + lastMs * 0.1
        samples += 1
        if window.count < capacity {
            window.append(ms)
        } else {
            window[next] = ms
            next = (next + 1) % capacity
        }
    }

    /// Nearest-rank percentile (0...1) over the window; nil with no samples.
    func percentile(_ q: Double) -> Double? {
        guard !window.isEmpty else { return nil }
        let s: [Double] = window.sorted()
        let rank: Int = max(1, Int((q * Double(s.count)).rounded(.up)))
        return s[min(rank, s.count) - 1]
    }

    var p50: Double? { percentile(0.5) }
    var p95: Double? { percentile(0.95) }
    var windowCount: Int { window.count }

    /// "p50 12 / p95 31 ms", or "—" before any sample.
    var label: String {
        guard let a = p50, let b = p95 else { return "—" }
        return String(format: "p50 %.0f / p95 %.0f ms", a, b)
    }
}

/// What Spatial runs at each thermal state (ProcessInfo.ThermalState raw values: 0 nominal ... 3 critical).
enum SpatialLoad: Int, Codable {
    case full, reduced, minimal, survival

    static func forThermal(_ raw: Int) -> SpatialLoad {
        switch raw {
        case ..<1: return .full
        case 1: return .reduced
        case 2: return .minimal
        default: return .survival
        }
    }

    /// Seconds between hand-pose passes (nil = hands paused).
    var handInterval: Double? {
        switch self {
        case .full: return 1.0 / 30.0
        case .reduced: return 1.0 / 24.0
        case .minimal: return 1.0 / 15.0
        case .survival: return nil
        }
    }

    /// Feature-point overlay refresh interval in frames.
    /// Seconds between depth-network passes (Neural Engine); off once the phone is hot.
    var depthInterval: Double? {
        switch self {
        case .full: return 0.25
        case .reduced: return 0.5
        case .minimal, .survival: return nil
        }
    }

    var pointCloudEvery: Int {
        switch self {
        case .full: return 6
        case .reduced: return 12
        case .minimal, .survival: return 0
        }
    }

    var label: String {
        switch self {
        case .full: return "full"
        case .reduced: return "reduced"
        case .minimal: return "minimal"
        case .survival: return "survival"
        }
    }
}

// MARK: - World model

/// Something pinned into the world. Its position comes from the ARKit anchor that holds it.
struct SpatialPin: Identifiable, Equatable {
    let id: UUID
    var name: String
    var position: SIMD3<Float>
    var provenance: Provenance
    var created: Double
}

struct SpatialWorld {
    private(set) var pins: [SpatialPin] = []
    private var counter = 0

    init() {}

    mutating func nextName() -> String {
        counter += 1
        return "Pin \(counter)"
    }

    /// Keeps numbering past restored pins ("Pin 4" restored → the next new pin is "Pin 5").
    mutating func noteName(_ name: String) {
        guard name.hasPrefix("Pin "), let k = Int(name.dropFirst(4)) else { return }
        counter = max(counter, k)
    }

    mutating func add(_ pin: SpatialPin) {
        pins.removeAll { $0.id == pin.id }
        pins.append(pin)
    }

    mutating func move(_ id: UUID, to p: SIMD3<Float>, provenance: Provenance) {
        guard let i = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[i].position = p
        pins[i].provenance = provenance
    }

    /// Replaces a pin's id (when its ARKit anchor is re-created after a drag) keeping name and creation time.
    mutating func rekey(_ old: UUID, to new: UUID) {
        guard let i = pins.firstIndex(where: { $0.id == old }) else { return }
        let p = pins[i]
        pins[i] = SpatialPin(id: new, name: p.name, position: p.position, provenance: p.provenance, created: p.created)
    }

    @discardableResult
    mutating func remove(_ id: UUID) -> SpatialPin? {
        guard let i = pins.firstIndex(where: { $0.id == id }) else { return nil }
        return pins.remove(at: i)
    }

    mutating func removeAll() {
        pins.removeAll()
    }

    /// The pin whose projection is nearest `pixel`, within `radius` pixels.
    func nearest(to pixel: SIMD2<Float>, camera: PinholeCamera, radius: Float) -> SpatialPin? {
        var best: (SpatialPin, Float)? = nil
        for pin in pins {
            guard let proj = camera.project(pin.position) else { continue }
            let d: Float = simd_distance(proj.pixel, pixel)
            guard d <= radius else { continue }
            if best == nil || d < best!.1 { best = (pin, d) }
        }
        return best?.0
    }
}
