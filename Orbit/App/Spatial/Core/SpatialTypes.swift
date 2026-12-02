import Foundation
import simd

// ORBIT SPATIAL: the shared vocabulary. Pure Swift (Foundation + simd only), so it compiles both into the app and
// into the `SpatialCore` Swift package that CI unit-tests on the Mac runner (Package.swift at the repo root).
// Nothing in Spatial/Core may import ARKit, Vision, UIKit or SwiftUI.

/// Where a number came from. Every value Spatial shows or records carries one, and the UI draws each kind
/// differently (solid = tracked, dimmed = estimated, dashed = predicted, warm = unavailable).
enum Provenance: Equatable, Codable {
    /// ARKit's visual-inertial tracking or a raycast onto plane geometry ARKit has already built.
    case arkitTracked
    /// Triangulated from ARKit's sparse feature points (an estimated-plane raycast).
    case triangulated
    /// Inferred by a model or a prior (e.g. hand distance from typical palm size). Relative, not measured.
    case modelEstimated
    /// Extrapolated forward in time by a motion model. Never written back as an observation.
    case predicted(horizon: Double)
    case unavailable

    var shortLabel: String {
        switch self {
        case .arkitTracked: return "tracked"
        case .triangulated: return "triangulated"
        case .modelEstimated: return "estimated"
        case .predicted(let h): return String(format: "predicted +%.0f ms", h * 1000)
        case .unavailable: return "unavailable"
        }
    }

    /// True for values that come from geometry ARKit measured, not from priors or prediction.
    var isMeasured: Bool {
        switch self {
        case .arkitTracked, .triangulated: return true
        default: return false
        }
    }
}

/// A value with its provenance, confidence (0...1) and capture time (seconds, ARKit/media clock).
struct Estimate<Value> {
    var value: Value
    var provenance: Provenance
    var confidence: Float
    var timestamp: Double
}

extension Estimate: Equatable where Value: Equatable {}
extension Estimate: Codable where Value: Codable {}

// MARK: - Hands

/// The 21 hand joints, named as Vision names them. Raw values are stable (they go into recordings).
enum HandJoint: String, CaseIterable, Codable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip

    static let tips: [HandJoint] = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]

    /// Skeleton bones (parent, child) for drawing.
    static let bones: [(HandJoint, HandJoint)] = [
        (.wrist, .thumbCMC), (.thumbCMC, .thumbMP), (.thumbMP, .thumbIP), (.thumbIP, .thumbTip),
        (.wrist, .indexMCP), (.indexMCP, .indexPIP), (.indexPIP, .indexDIP), (.indexDIP, .indexTip),
        (.wrist, .middleMCP), (.middleMCP, .middlePIP), (.middlePIP, .middleDIP), (.middleDIP, .middleTip),
        (.wrist, .ringMCP), (.ringMCP, .ringPIP), (.ringPIP, .ringDIP), (.ringDIP, .ringTip),
        (.wrist, .littleMCP), (.littleMCP, .littlePIP), (.littlePIP, .littleDIP), (.littleDIP, .littleTip),
        (.indexMCP, .middleMCP), (.middleMCP, .ringMCP), (.ringMCP, .littleMCP),
    ]
}

/// Encode `[HandJoint: …]` as a JSON object ({"wrist": …}) instead of a flat key/value array.
extension HandJoint: CodingKeyRepresentable {}

enum Handedness: String, Codable {
    case left, right, unknown
}

/// One hand in one camera frame. Points are in captured-image pixels (ARKit's landscape sensor image, origin
/// top-left, the same space as ARCamera.intrinsics). Joints below the confidence floor are left out.
struct HandSample: Codable, Equatable {
    var timestamp: Double
    var handedness: Handedness
    var points: [HandJoint: SIMD2<Float>]
    var confidence: [HandJoint: Float]

    func point(_ j: HandJoint) -> SIMD2<Float>? { points[j] }
}

// MARK: - Recording

/// One line of a `.orbitrec` session log (JSON Lines). Enough to replay the pure logic (gestures, filters,
/// projection) in tests without any images.
struct SpatialFrameRecord: Codable, Equatable {
    var t: Double
    /// Camera-to-world, column-major (16 floats).
    var camera: [Float]
    /// fx, fy, cx, cy in captured-image pixels.
    var intrinsics: [Float]
    var imageSize: [Float]
    var tracking: String
    var mapping: String
    var featurePoints: Int
    var hands: [HandSample]
    var gestures: [String]
    var frame: String?
}
