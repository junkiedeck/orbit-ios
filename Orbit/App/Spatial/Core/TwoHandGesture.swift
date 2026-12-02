import Foundation
import simd

// Two-hand spread / rotate. Both hands must have been pinching for `armAfter` seconds before anything happens, so
// one hand pinching while the other passes by never triggers it. Outputs are relative to the moment it armed:
// scale = current pinch-to-pinch distance / armed distance, rotation = signed angle change (degrees).

enum TwoHandEvent: Equatable {
    case began
    case changed(scale: Float, rotationDegrees: Float)
    case ended(scale: Float, rotationDegrees: Float)
    case cancelled
}

struct TwoHandGesture {
    var armAfter: Double = 0.3
    /// Below this pinch-to-pinch distance (pixels) the hands are too close for a stable ratio.
    var minSeparation: Float = 60
    var maxScale: Float = 4
    var minScale: Float = 0.25

    private(set) var active = false
    private var bothSince: Double? = nil
    private var startVector: SIMD2<Float> = .zero
    private(set) var scale: Float = 1
    private(set) var rotationDegrees: Float = 0

    init() {}

    /// `a` and `b` are the two pinch points (nil when that hand isn't pinching).
    mutating func update(_ a: SIMD2<Float>?, _ b: SIMD2<Float>?, t: Double) -> [TwoHandEvent] {
        guard let a, let b else {
            bothSince = nil
            if active {
                active = false
                return [.ended(scale: scale, rotationDegrees: rotationDegrees)]
            }
            return []
        }
        let v: SIMD2<Float> = b - a
        let len: Float = simd_length(v)
        if !active {
            if bothSince == nil { bothSince = t }
            guard t - (bothSince ?? t) >= armAfter, len >= minSeparation else { return [] }
            active = true
            startVector = v
            scale = 1
            rotationDegrees = 0
            return [.began]
        }
        guard len >= minSeparation * 0.5 else { return [] }        // hands crossing: hold the last value
        scale = min(maxScale, max(minScale, len / simd_length(startVector)))
        let a0: Float = atan2(startVector.y, startVector.x)
        let a1: Float = atan2(v.y, v.x)
        var d: Float = (a1 - a0) * 180 / .pi
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        rotationDegrees = d
        return [.changed(scale: scale, rotationDegrees: rotationDegrees)]
    }

    /// A hand was lost (not released): undo, don't commit.
    mutating func cancel() -> [TwoHandEvent] {
        bothSince = nil
        guard active else { return [] }
        active = false
        return [.cancelled]
    }
}
