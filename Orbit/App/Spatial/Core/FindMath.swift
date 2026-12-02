import Foundation
import simd

// ORBIT 3.0 #4 Find Anything, the pure parts on the phone (unit tested on CI). While "Remember things" is on in a
// saved Space, the phone sends Rose's PC an upright photo every couple of seconds; the PC's detector answers with
// boxes in that photo. The phone turns each box's centre into a pixel of the camera's own (landscape) picture, which
// ARKit's pose and intrinsics are for, raycasts it into the room, and the PC remembers the place. Later an arrow on
// screen points the way to it.

enum FindMath {
    static let interval: Double = 2.0         // seconds between photos
    static let photoSide: Float = 640         // the detector works at 640 pixels

    /// A point in the upright portrait photo (0...1 from its top left) as a pixel in the camera's landscape picture.
    /// The photo is that picture turned 90 degrees clockwise (orientation .right), so the picture's top edge is the
    /// photo's right edge.
    static func nativePixel(portrait p: SIMD2<Float>, imageSize s: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(p.y * s.x, (1 - p.x) * s.y)
    }

    /// The centre of a box [x0, y0, x1, y1] in 0...1, or nil when it isn't one.
    static func centre(_ box: [Double]) -> SIMD2<Float>? {
        guard box.count == 4, box.allSatisfy({ $0.isFinite }), box[2] >= box[0], box[3] >= box[1] else { return nil }
        let x = (box[0] + box[2]) / 2
        let y = (box[1] + box[3]) / 2
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        return SIMD2(Float(x), Float(y))
    }

    struct Pointer: Equatable {
        var point: SIMD2<Float>               // where to draw it, in view points from the top left
        var angle: Float                      // radians in screen terms: 0 points right, pi/2 points down
        var onScreen: Bool                    // the thing is in view: a marker on it rather than an arrow
        var metres: Float
    }

    /// `projected` is SceneKit's projectPoint of the thing: x and y in view points, z between 0 and 1 when it is in
    /// front of the camera. In view, a marker sits on it; otherwise an arrow at the screen's edge points the way to
    /// turn. Behind the camera the projection comes out mirrored through the centre, so the way is flipped back.
    static func pointer(projected p: SIMD3<Float>, viewSize s: SIMD2<Float>, margin m: Float, metres: Float) -> Pointer? {
        guard s.x > 2 * m, s.y > 2 * m, p.x.isFinite, p.y.isFinite, p.z.isFinite else { return nil }
        let front = p.z > 0 && p.z < 1
        let inside = p.x >= m && p.x <= s.x - m && p.y >= m && p.y <= s.y - m
        if front && inside {
            return Pointer(point: SIMD2(p.x, p.y), angle: .pi / 2, onScreen: true, metres: metres)
        }
        let c = s / 2
        var d = SIMD2(p.x, p.y) - c
        if !front { d = -d }
        if simd_length(d) < 1e-3 { d = SIMD2(0, 1) }          // dead behind: point down, turn around
        let half = c - SIMD2(m, m)
        let k = min(half.x / max(abs(d.x), 1e-6), half.y / max(abs(d.y), 1e-6))
        return Pointer(point: c + d * k, angle: atan2(d.y, d.x), onScreen: false, metres: metres)
    }

    /// "60 cm", "2.4 m"
    static func distance(_ metres: Float) -> String {
        guard metres.isFinite, metres >= 0 else { return "" }
        if metres < 1 { return "\(Int((metres * 100).rounded())) cm" }
        return String(format: "%.1f m", Double(metres))
    }
}
