import Foundation
import simd

// ORBIT SPATIAL DEPTH, the pure half. A monocular network (Depth Anything V2) gives *relative* depth: right up to an
// unknown scale and shift, and often as inverse depth. ARKit gives a few hundred *metric* 3D feature points per
// frame. Fitting one to the other every frame turns the network's dense map into metric depth, with an honest,
// cross-validated error. If the fit is poor, nothing downstream uses it.

/// A dense map from the network, row-major, origin top-left, in the orientation it was computed in.
struct DepthMap {
    let width: Int
    let height: Int
    let values: [Float]
    /// How the network saw the image: `.raw` = the landscape sensor image, `.portrait` = rotated upright.
    let orientation: DepthOrientation

    init(width: Int, height: Int, values: [Float], orientation: DepthOrientation) {
        self.width = width
        self.height = height
        self.values = values
        self.orientation = orientation
    }

    /// Bilinear sample at normalised map coordinates (0...1, origin top-left).
    func sample(u: Float, v: Float) -> Float? {
        guard width > 1, height > 1, u >= 0, v >= 0, u <= 1, v <= 1 else { return nil }
        let x: Float = u * Float(width - 1)
        let y: Float = v * Float(height - 1)
        let x0 = Int(x)
        let y0 = Int(y)
        let x1: Int = min(x0 + 1, width - 1)
        let y1: Int = min(y0 + 1, height - 1)
        let fx: Float = x - Float(x0)
        let fy: Float = y - Float(y0)
        let a: Float = values[y0 * width + x0]
        let b: Float = values[y0 * width + x1]
        let c: Float = values[y1 * width + x0]
        let d: Float = values[y1 * width + x1]
        let top: Float = a + (b - a) * fx
        let bottom: Float = c + (d - c) * fx
        let out: Float = top + (bottom - top) * fy
        return out.isFinite ? out : nil
    }

    /// Samples at a captured-image pixel (landscape sensor image, origin top-left).
    func sample(rawPixel p: SIMD2<Float>, imageSize: SIMD2<Float>) -> Float? {
        let uv: SIMD2<Float> = orientation.mapUV(rawPixel: p, imageSize: imageSize)
        return sample(u: uv.x, v: uv.y)
    }
}

enum DepthOrientation: String, Codable, CaseIterable {
    case raw, portrait

    /// Captured-image pixel → normalised coordinates in the image as the network saw it (origin top-left).
    func mapUV(rawPixel p: SIMD2<Float>, imageSize: SIMD2<Float>) -> SIMD2<Float> {
        let a: Float = p.x / imageSize.x
        let b: Float = p.y / imageSize.y
        switch self {
        case .raw: return SIMD2<Float>(a, b)
        case .portrait: return SIMD2<Float>(1 - b, a)            // raw rotated 90° clockwise to upright
        }
    }
}

/// One correspondence: the network's value at a feature point, and the point's true camera depth (metres).
struct DepthCorrespondence: Equatable {
    var value: Float
    var depth: Float
}

enum DepthModelKind: String, Codable {
    /// 1/z = s·value + t (what relative-depth networks usually output: disparity-like, larger = nearer).
    case inverse
    /// z = s·value + t.
    case direct
}

struct DepthFit: Equatable {
    var kind: DepthModelKind
    var s: Float
    var t: Float
    /// Median relative error on held-out points (2-fold cross-validation), e.g. 0.07 = 7%.
    var heldOutError: Float
    /// Fraction of held-out points within 15%.
    var inlierRate: Float
    var count: Int

    /// Metric depth for a network value; nil where the fit is invalid (behind the camera or absurdly far).
    func depth(_ value: Float) -> Float? {
        let z: Float
        switch kind {
        case .inverse:
            let inv: Float = s * value + t
            guard inv > 1e-3 else { return nil }
            z = 1 / inv
        case .direct:
            z = s * value + t
        }
        guard z.isFinite, z > 0.05, z < 20 else { return nil }
        return z
    }

    /// Good enough to act on (the directive's bar: median error under 15%).
    var usable: Bool { heldOutError < 0.15 && count >= DepthFitter.minimumPoints }
}

enum DepthFitter {
    static let minimumPoints = 16

    /// Robust (Huber IRLS) line fit y = s·x + t.
    static func robustLine(_ xs: [Float], _ ys: [Float], iterations: Int = 8) -> (s: Float, t: Float)? {
        let n: Int = xs.count
        guard n >= 2, ys.count == n else { return nil }
        var w = [Float](repeating: 1, count: n)
        var s: Float = 0
        var t: Float = 0
        for _ in 0..<iterations {
            var sw: Float = 0, sx: Float = 0, sy: Float = 0, sxx: Float = 0, sxy: Float = 0
            for i in 0..<n {
                sw += w[i]
                sx += w[i] * xs[i]
                sy += w[i] * ys[i]
                sxx += w[i] * xs[i] * xs[i]
                sxy += w[i] * xs[i] * ys[i]
            }
            let det: Float = sw * sxx - sx * sx
            guard abs(det) > 1e-12 else { return nil }
            s = (sw * sxy - sx * sy) / det
            t = (sy - s * sx) / sw
            let residuals: [Float] = (0..<n).map { abs(ys[$0] - (s * xs[$0] + t)) }
            let mad: Float = median(residuals)
            let delta: Float = max(1.345 * 1.4826 * mad, 1e-6)
            for i in 0..<n { w[i] = residuals[i] <= delta ? 1 : delta / residuals[i] }
        }
        return (s, t)
    }

    static func fit(_ pts: [DepthCorrespondence], kind: DepthModelKind) -> (s: Float, t: Float)? {
        let usable: [DepthCorrespondence] = pts.filter { $0.depth > 0.05 && $0.value.isFinite }
        guard usable.count >= 2 else { return nil }
        let xs: [Float] = usable.map { $0.value }
        let ys: [Float] = usable.map { kind == .inverse ? 1 / $0.depth : $0.depth }
        return robustLine(xs, ys)
    }

    /// Fits both model kinds, scores each on held-out points, returns the better one.
    static func best(_ pts: [DepthCorrespondence]) -> DepthFit? {
        guard pts.count >= minimumPoints else { return nil }
        var results: [DepthFit] = []
        for kind in [DepthModelKind.inverse, .direct] {
            guard let all = fit(pts, kind: kind) else { continue }
            // 2-fold cross-validation: the error is measured only on points the fit didn't see.
            let even: [DepthCorrespondence] = stride(from: 0, to: pts.count, by: 2).map { pts[$0] }
            let odd: [DepthCorrespondence] = stride(from: 1, to: pts.count, by: 2).map { pts[$0] }
            var errors: [Float] = []
            for (train, test) in [(even, odd), (odd, even)] {
                guard let f = fit(train, kind: kind) else { continue }
                let model = DepthFit(kind: kind, s: f.s, t: f.t, heldOutError: 0, inlierRate: 0, count: train.count)
                for p in test {
                    guard let z = model.depth(p.value) else {
                        errors.append(1)
                        continue
                    }
                    errors.append(abs(z - p.depth) / p.depth)
                }
            }
            guard !errors.isEmpty else { continue }
            let inliers: Float = Float(errors.filter { $0 < 0.15 }.count) / Float(errors.count)
            results.append(DepthFit(kind: kind, s: all.s, t: all.t, heldOutError: median(errors),
                                    inlierRate: inliers, count: pts.count))
        }
        return results.min { $0.heldOutError < $1.heldOutError }
    }

    static func median(_ xs: [Float]) -> Float {
        guard !xs.isEmpty else { return 0 }
        let s: [Float] = xs.sorted()
        let m: Int = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}

/// Picks the network input orientation by measurement: alternates both for a while, then keeps the one whose
/// fits have the lower median held-out error. The research loop, running on the phone.
struct OrientationTrial {
    var trialsEach = 8
    private(set) var errors: [DepthOrientation: [Float]] = [.raw: [], .portrait: []]
    private(set) var chosen: DepthOrientation? = nil

    init() {}

    /// The orientation to use for the next pass.
    var next: DepthOrientation {
        if let chosen { return chosen }
        return (errors[.raw]?.count ?? 0) <= (errors[.portrait]?.count ?? 0) ? .raw : .portrait
    }

    mutating func record(_ o: DepthOrientation, error: Float) {
        guard chosen == nil else { return }
        errors[o, default: []].append(error)
        let r: [Float] = errors[.raw] ?? []
        let p: [Float] = errors[.portrait] ?? []
        if r.count >= trialsEach, p.count >= trialsEach {
            chosen = DepthFitter.median(r) <= DepthFitter.median(p) ? .raw : .portrait
        }
    }

    func summary() -> String {
        let r: [Float] = errors[.raw] ?? []
        let p: [Float] = errors[.portrait] ?? []
        let rs: String = r.isEmpty ? "–" : String(format: "%.0f%%", DepthFitter.median(r) * 100)
        let ps: String = p.isEmpty ? "–" : String(format: "%.0f%%", DepthFitter.median(p) * 100)
        if let chosen { return "\(chosen.rawValue) (raw \(rs) / portrait \(ps))" }
        return "testing raw \(rs) / portrait \(ps)"
    }
}

/// Rolling comparison of fitted depth against ARKit's own plane hits: a benchmark that runs all the time.
struct DepthBenchmark {
    private(set) var errors: [Float] = []
    var capacity = 120

    init() {}

    mutating func add(estimated: Float, reference: Float) {
        guard reference > 0.05 else { return }
        errors.append(abs(estimated - reference) / reference)
        if errors.count > capacity { errors.removeFirst(errors.count - capacity) }
    }

    var median: Float? { errors.isEmpty ? nil : DepthFitter.median(errors) }

    var p90: Float? {
        guard !errors.isEmpty else { return nil }
        let s: [Float] = errors.sorted()
        return s[min(s.count - 1, Int(Float(s.count - 1) * 0.9))]
    }
}

/// Where a world-space ray meets the fitted depth surface, seen from the camera the map was computed for.
/// Marches the ray and finds where the point's own depth crosses the map's metric depth, so it stays right even
/// after the phone has moved a little since the map was made.
enum DepthRay {
    static func intersect(origin: SIMD3<Float>, direction: SIMD3<Float>, camera: PinholeCamera, map: DepthMap,
                          fit: DepthFit, near: Float = 0.1, far: Float = 5, steps: Int = 80) -> SIMD3<Float>? {
        let d: SIMD3<Float> = simd_normalize(direction)
        var prevS: Float? = nil
        var prevGap: Float = 0
        for i in 0...steps {
            let s: Float = near + (far - near) * Float(i) / Float(steps)
            let p: SIMD3<Float> = origin + d * s
            guard let proj = camera.project(p), camera.contains(proj.pixel),
                  let v = map.sample(rawPixel: proj.pixel, imageSize: camera.imageSize),
                  let surface = fit.depth(v) else {
                prevS = nil
                continue
            }
            let gap: Float = surface - proj.depth             // > 0 while the ray is still in front of the surface
            if let ps = prevS, prevGap > 0, gap <= 0 {
                let f: Float = prevGap / (prevGap - gap)
                return origin + d * (ps + (s - ps) * f)
            }
            prevS = s
            prevGap = gap
        }
        return nil
    }
}
