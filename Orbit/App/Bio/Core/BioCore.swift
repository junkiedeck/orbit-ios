import Foundation

// ORBIT 3.0 #17 Bio Mode: a rough pulse from the front camera, how wound up that pulse is against your own calm one,
// and a 60 s breathing reset. Pure Swift (Foundation only) so CI's `swift test` checks it.
//
// Rough, not medical. Each heartbeat changes the skin's colour very slightly; the camera averages the cheeks and nose
// every frame, and the CHROM method (de Haan & Jeanne, 2013) turns those colours into a pulse wave that ignores most
// of the skin's shine. Light changes, moving and talking all spoil it, so a reading only counts when one beat rate
// clearly stands out from the rest of the spectrum (`BioReading.sure`).

/// One frame's average skin colour (0-255 a channel) at a time in seconds.
struct BioSample: Equatable {
    var t: Double
    var r: Double
    var g: Double
    var b: Double
}

/// A pulse: beats a minute (in 0.5 steps), the share of the spectrum's power within 3 bpm of it (0-1), and how many
/// seconds of camera it came from.
struct BioReading: Equatable {
    var bpm: Double
    var confidence: Double
    var seconds: Double

    var sure: Bool { confidence >= BioPulse.sure }
}

enum BioPulse {
    static let rate: Double = 30        // samples a second after resampling
    static let low: Double = 45         // the beats a minute searched
    static let high: Double = 180
    static let step: Double = 0.5
    static let window: Double = 20      // seconds read at once
    static let minimum: Double = 10     // seconds before a first reading
    static let sure: Double = 0.45      // camera noise alone stays around 0.1-0.35
    static let keep: Double = 25        // seconds of frames kept

    /// The pulse in the last `window` seconds of frames; nil until there are `minimum` seconds.
    static func reading(_ samples: [BioSample]) -> BioReading? {
        guard let last = samples.last else { return nil }
        let recent: [BioSample] = samples.filter { $0.t >= last.t - window }
        guard let first = recent.first, last.t - first.t >= minimum,
              let p = peak(chrom(resample(recent))) else { return nil }
        return BioReading(bpm: p.bpm, confidence: p.share, seconds: last.t - first.t)
    }

    /// Frames evenly spaced at `rate` (cameras jitter and drop frames), joined by straight lines.
    static func resample(_ s: [BioSample]) -> [BioSample] {
        guard s.count >= 2, let t0 = s.first?.t, let t1 = s.last?.t, t1 > t0 else { return [] }
        let n: Int = Int((t1 - t0) * rate) + 1
        var out: [BioSample] = []
        out.reserveCapacity(n)
        var j = 0
        for i in 0..<n {
            let t: Double = t0 + Double(i) / rate
            while j < s.count - 2 && s[j + 1].t < t { j += 1 }
            let a = s[j]
            let b = s[j + 1]
            let span: Double = b.t - a.t
            let w: Double = span > 0 ? min(1, max(0, (t - a.t) / span)) : 0
            out.append(BioSample(t: t, r: a.r + (b.r - a.r) * w, g: a.g + (b.g - a.g) * w, b: a.b + (b.b - a.b) * w))
        }
        return out
    }

    /// The pulse wave (CHROM): two colour differences that cancel the skin's shine, mixed per 1.6 s window, the
    /// windows overlapped by half.
    static func chrom(_ s: [BioSample]) -> [Double] {
        let n = s.count
        let w: Int = max(8, Int(1.6 * rate))
        let hop: Int = w / 2
        guard n >= w else { return [] }
        let hann: [Double] = (0..<w).map { (k: Int) -> Double in
            0.5 - 0.5 * cos(2 * Double.pi * Double(k) / Double(w - 1))
        }
        let count = Double(w)
        var out = [Double](repeating: 0, count: n)
        var start = 0
        var end = 0
        while start + w <= n {
            let win: ArraySlice<BioSample> = s[start..<(start + w)]
            let mr: Double = win.reduce(0.0) { $0 + $1.r } / count
            let mg: Double = win.reduce(0.0) { $0 + $1.g } / count
            let mb: Double = win.reduce(0.0) { $0 + $1.b } / count
            if mr > 0 && mg > 0 && mb > 0 {
                var x: [Double] = win.map { (p: BioSample) -> Double in 3 * p.r / mr - 2 * p.g / mg }
                var y: [Double] = win.map { (p: BioSample) -> Double in 1.5 * p.r / mr + p.g / mg - 1.5 * p.b / mb }
                let xm: Double = x.reduce(0, +) / count
                let ym: Double = y.reduce(0, +) / count
                x = x.map { $0 - xm }
                y = y.map { $0 - ym }
                let sx: Double = (x.reduce(0.0) { $0 + $1 * $1 } / count).squareRoot()
                let sy: Double = (y.reduce(0.0) { $0 + $1 * $1 } / count).squareRoot()
                let alpha: Double = sy > 1e-12 ? sx / sy : 0
                for k in 0..<w { out[start + k] += (x[k] - alpha * y[k]) * hann[k] }
            }
            end = start + w
            start += hop
        }
        return Array(out[0..<end])
    }

    /// The strongest beat rate between `low` and `high`, and its share of the power (everything within 3 bpm of it).
    static func peak(_ x: [Double]) -> (bpm: Double, share: Double)? {
        let n = x.count
        guard n >= 4 * Int(rate) else { return nil }        // reading() asks for `minimum` seconds; this guards the maths
        let tm: Double = Double(n - 1) / 2
        let xm: Double = x.reduce(0, +) / Double(n)
        var num = 0.0
        var den = 0.0
        for i in 0..<n {
            let d: Double = Double(i) - tm
            num += d * (x[i] - xm)
            den += d * d
        }
        let slope: Double = den > 0 ? num / den : 0
        var v = [Double](repeating: 0, count: n)
        for i in 0..<n {                                   // the light's slow drift out, then a taper at both ends
            let taper: Double = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            v[i] = (x[i] - xm - slope * (Double(i) - tm)) * taper
        }
        var rates: [Double] = []
        var powers: [Double] = []
        var k = 0
        while low + Double(k) * step <= high + 1e-9 {
            let bpm: Double = low + Double(k) * step
            let w: Double = 2 * Double.pi * bpm / 60 / rate
            var re = 0.0
            var im = 0.0
            for i in 0..<n {
                let a: Double = w * Double(i)
                re += v[i] * cos(a)
                im += v[i] * sin(a)
            }
            rates.append(bpm)
            powers.append(re * re + im * im)
            k += 1
        }
        let total: Double = powers.reduce(0, +)
        guard total > 0, let best = powers.indices.max(by: { powers[$0] < powers[$1] }) else { return nil }
        var near = 0.0
        for i in powers.indices where abs(rates[i] - rates[best]) <= 3 { near += powers[i] }
        return (rates[best], near / total)
    }
}

/// The last `BioPulse.keep` seconds of frames. A gap (the face was lost, the app paused) starts over.
struct BioSamples {
    static let gap: Double = 1
    private(set) var items: [BioSample] = []

    var seconds: Double {
        guard let a = items.first, let b = items.last else { return 0 }
        return b.t - a.t
    }

    var reading: BioReading? { BioPulse.reading(items) }

    mutating func add(_ s: BioSample) {
        if let last = items.last, s.t <= last.t || s.t - last.t > BioSamples.gap { items.removeAll() }
        items.append(s)
        let cut: Double = s.t - BioPulse.keep
        if let first = items.first, first.t < cut { items.removeAll { $0.t < cut } }
    }

    mutating func clear() { items.removeAll() }
}

/// How wound up a pulse is against your own calm pulse (taken on a relaxed day). Rough: coffee, stairs and a warm
/// room raise it too.
enum BioStress: Equatable {
    case calm, up, high

    static func level(_ bpm: Double, calm: Double) -> BioStress {
        let over: Double = bpm - calm
        if over < 8 { return .calm }
        if over < 18 { return .up }
        return .high
    }

    /// One plain line for the screen.
    static func words(_ bpm: Double, calm: Double?) -> String {
        guard let calm, calm > 0 else {
            return "Tap “This is my calm” after a reading on a relaxed day, and Bio Mode will compare to it."
        }
        let over = Int((bpm - calm).rounded())
        let base = Int(calm.rounded())
        switch level(bpm, calm: calm) {
        case .calm: return over <= -3 ? "Calm: \(-over) under your calm \(base)." : "Calm: about your calm \(base)."
        case .up: return "A bit up: \(over) over your calm \(base)."
        case .high: return "Wound up: \(over) over your calm \(base). The 60 s breathing helps."
        }
    }
}

/// The 60 s reset: in for 4 s, out for 6 s, six times. About 6 breaths a minute with the longer breath out, the pace
/// that slows the heart quickest.
enum BioBreath {
    static let inhale: Double = 4
    static let exhale: Double = 6
    static let total: Double = 60

    struct Phase: Equatable {
        var inhaling: Bool
        var progress: Double      // 0-1 through this breath in or out
        var scale: Double         // the circle: 0.55 empty, 1 full
        var secondsLeft: Int
        var done: Bool
    }

    static func phase(at seconds: Double) -> Phase {
        guard seconds < total else {
            return Phase(inhaling: false, progress: 1, scale: 0.55, secondsLeft: 0, done: true)
        }
        let t: Double = max(0, seconds)
        let into: Double = t.truncatingRemainder(dividingBy: inhale + exhale)
        let inhaling = into < inhale
        let p: Double = inhaling ? into / inhale : (into - inhale) / exhale
        let eased: Double = 0.5 - 0.5 * cos(Double.pi * p)
        let scale: Double = 0.55 + 0.45 * (inhaling ? eased : 1 - eased)
        return Phase(inhaling: inhaling, progress: p, scale: scale, secondsLeft: Int((total - t).rounded(.up)), done: false)
    }
}
