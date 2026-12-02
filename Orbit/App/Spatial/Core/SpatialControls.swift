import Foundation
import simd

// ORBIT SPATIAL CONTROLS, the pure half: the radial menu that floats beside a locked object (layout in world space,
// hover/selection from a fingertip's projection), the wrist-roll dial, and proximity zones.

enum SpatialControlItem: String, CaseIterable {
    case pin, trail, zone, release

    var title: String {
        switch self {
        case .pin: return "Pin"
        case .trail: return "Trail"
        case .zone: return "Zone"
        case .release: return "Release"
        }
    }
}

enum RadialLayout {
    /// World positions of `count` items on an arc above `center`, spread across the camera's right vector.
    /// `right` and `up` are unit vectors (camera right, world up).
    static func positions(count: Int, center: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>,
                          radius: Float = 0.11, lift: Float = 0.05) -> [SIMD3<Float>] {
        guard count > 0 else { return [] }
        let spread: Float = Float.pi * 0.75                  // 135° arc, centred straight up
        return (0..<count).map { i -> SIMD3<Float> in
            let f: Float = count == 1 ? 0.5 : Float(i) / Float(count - 1)
            let a: Float = Float.pi / 2 + spread / 2 - spread * f
            return center + up * lift + right * (cos(a) * radius) + up * (sin(a) * radius)
        }
    }

    /// Index of the item whose projection is nearest `pixel`, within `radius` pixels.
    static func hover(pixel: SIMD2<Float>, items: [SIMD3<Float>], camera: PinholeCamera, radius: Float) -> Int? {
        var best: (Int, Float)? = nil
        for (i, p) in items.enumerated() {
            guard let proj = camera.project(p) else { continue }
            let d: Float = simd_distance(proj.pixel, pixel)
            guard d <= radius else { continue }
            if best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }
}

/// Wrist roll → a value, with detents. Turning the wrist clockwise grows the value.
struct RollDial {
    var minValue: Float
    var maxValue: Float
    /// Value change per degree of roll.
    var perDegree: Float
    var detent: Float
    private(set) var base: Float
    private(set) var value: Float

    init(value: Float, min: Float, max: Float, perDegree: Float, detent: Float) {
        minValue = min
        maxValue = max
        self.perDegree = perDegree
        self.detent = detent
        base = value
        self.value = value
    }

    /// Updates from the roll since the pinch began. Returns true when the value crossed into a new detent.
    mutating func update(roll degrees: Float) -> Bool {
        let raw: Float = base + degrees * perDegree
        let snapped: Float = (raw / detent).rounded() * detent
        let clamped: Float = Swift.min(Swift.max(snapped, minValue), maxValue)
        defer { value = clamped }
        return clamped != value
    }
}

/// Which tracked things are inside a lock's zone. Hands use the estimated pinch point, so their membership is
/// flagged as estimated.
struct ZoneCheck {
    struct Member: Equatable {
        let id: String
        let estimated: Bool
    }

    static func members(center: SIMD3<Float>, radius: Float, locks: [(String, SIMD3<Float>)],
                        hands: [(String, SIMD3<Float>)]) -> [Member] {
        var out: [Member] = []
        for (id, p) in locks where horizontalDistance(center, p) <= radius {
            out.append(Member(id: id, estimated: false))
        }
        for (id, p) in hands where simd_distance(center, p) <= radius {
            out.append(Member(id: id, estimated: true))
        }
        return out
    }

    /// Distance in the floor plane (y is up in ARKit's world): a zone is a ring on the surface.
    static func horizontalDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        simd_distance(SIMD2<Float>(a.x, a.z), SIMD2<Float>(b.x, b.z))
    }
}
