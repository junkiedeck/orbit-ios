import Foundation
import simd

// Camera geometry for Spatial. ARKit's camera: intrinsics in captured-image pixels (landscape sensor image, origin
// top-left, y down); camera space x right, y up, looking down -z; `transform` maps camera space to world space.

struct PinholeCamera {
    var fx: Float
    var fy: Float
    var cx: Float
    var cy: Float
    /// Camera-to-world.
    var transform: simd_float4x4
    /// Captured-image size in pixels (width, height).
    var imageSize: SIMD2<Float>

    init(fx: Float, fy: Float, cx: Float, cy: Float, transform: simd_float4x4, imageSize: SIMD2<Float>) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.transform = transform
        self.imageSize = imageSize
    }

    /// From ARKit's 3x3 intrinsics (column-major: fx = [0][0], fy = [1][1], cx = [2][0], cy = [2][1]).
    init(intrinsics k: simd_float3x3, transform: simd_float4x4, imageSize: SIMD2<Float>) {
        self.init(fx: k[0][0], fy: k[1][1], cx: k[2][0], cy: k[2][1], transform: transform, imageSize: imageSize)
    }

    var position: SIMD3<Float> {
        SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
    }

    /// The camera-space point at depth `depth` metres (along -z) that images onto `pixel`.
    func cameraPoint(pixel p: SIMD2<Float>, depth: Float) -> SIMD3<Float> {
        let x: Float = (p.x - cx) / fx * depth
        let y: Float = -(p.y - cy) / fy * depth
        return SIMD3<Float>(x, y, -depth)
    }

    /// The world point at depth `depth` metres that images onto `pixel`.
    func worldPoint(pixel p: SIMD2<Float>, depth: Float) -> SIMD3<Float> {
        let c: SIMD3<Float> = cameraPoint(pixel: p, depth: depth)
        let w: SIMD4<Float> = transform * SIMD4<Float>(c.x, c.y, c.z, 1)
        return SIMD3<Float>(w.x, w.y, w.z)
    }

    /// The world-space ray (origin, unit direction) through `pixel`.
    func ray(pixel p: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let far: SIMD3<Float> = worldPoint(pixel: p, depth: 1)
        let o: SIMD3<Float> = position
        return (o, simd_normalize(far - o))
    }

    /// Projects a world point into captured-image pixels, with its depth in front of the camera. Nil if it's
    /// behind the camera.
    func project(_ world: SIMD3<Float>) -> (pixel: SIMD2<Float>, depth: Float)? {
        let c4: SIMD4<Float> = transform.inverse * SIMD4<Float>(world.x, world.y, world.z, 1)
        let depth: Float = -c4.z
        guard depth > 1e-4 else { return nil }
        let px: Float = fx * (c4.x / depth) + cx
        let py: Float = -fy * (c4.y / depth) + cy
        return (SIMD2<Float>(px, py), depth)
    }

    func contains(_ pixel: SIMD2<Float>, margin: Float = 0) -> Bool {
        pixel.x >= -margin && pixel.y >= -margin && pixel.x <= imageSize.x + margin && pixel.y <= imageSize.y + margin
    }
}

// MARK: - Image orientation

enum SpatialImageMap {
    /// Vision results for a portrait-held phone (request orientation `.right`) are normalised to the upright
    /// image with the origin bottom-left. Converts one to captured-image pixels (landscape sensor image, origin
    /// top-left). Upright (x', y') top-left = (1 - b, a) for raw (a, b), so a = 1 - vy, b = 1 - vx.
    static func rawPixel(fromVisionPortrait v: SIMD2<Float>, imageSize: SIMD2<Float>) -> SIMD2<Float> {
        let a: Float = 1 - v.y
        let b: Float = 1 - v.x
        return SIMD2<Float>(a * imageSize.x, b * imageSize.y)
    }

    /// The inverse: captured-image pixels to Vision's normalised upright-portrait coordinates (origin bottom-left).
    static func visionPortrait(fromRawPixel p: SIMD2<Float>, imageSize: SIMD2<Float>) -> SIMD2<Float> {
        let a: Float = p.x / imageSize.x
        let b: Float = p.y / imageSize.y
        return SIMD2<Float>(1 - b, 1 - a)
    }
}

// MARK: - Hand distance

enum HandDepth {
    /// Typical adult lengths (metres) of segments that stay rigid as the fingers move. Used as a prior: a hand
    /// tilted away foreshortens every segment, which can only overestimate the distance, so the smallest
    /// estimate across segments is the least foreshortened one.
    static let rigidSegments: [(HandJoint, HandJoint, Float)] = [
        (.wrist, .indexMCP, 0.085),
        (.wrist, .middleMCP, 0.083),
        (.wrist, .littleMCP, 0.072),
        (.indexMCP, .littleMCP, 0.062),
    ]

    /// Distance of the hand from the camera along its view axis, from apparent palm size. `scale` calibrates for
    /// hand size (1 = typical adult). Nil when no rigid segment is visible or the result is implausible.
    static func estimate(_ hand: HandSample, focal: Float, scale: Float = 1) -> Float? {
        var best: Float? = nil
        for (a, b, metres) in rigidSegments {
            guard let pa = hand.points[a], let pb = hand.points[b] else { continue }
            let pixels: Float = simd_distance(pa, pb)
            guard pixels > 8 else { continue }
            let d: Float = focal * metres * scale / pixels
            if best == nil || d < best! { best = d }
        }
        guard let d = best, d > 0.08, d < 3.0 else { return nil }
        return d
    }
}

// MARK: - Plane intersection

enum SpatialGeometry {
    /// Where a ray meets a plane (point + normal), if in front of the origin.
    static func intersect(rayOrigin o: SIMD3<Float>, direction d: SIMD3<Float>,
                          planePoint p: SIMD3<Float>, normal n: SIMD3<Float>) -> SIMD3<Float>? {
        let denom: Float = simd_dot(n, d)
        guard abs(denom) > 1e-5 else { return nil }
        let t: Float = simd_dot(p - o, n) / denom
        guard t > 0 else { return nil }
        return o + d * t
    }
}
