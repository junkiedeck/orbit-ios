import CoreVideo
import Foundation
import ImageIO
import QuartzCore
import Vision
import simd

// ORBIT SPATIAL hands: Apple Vision's 21-joint hand pose on ARKit's own camera frames (no second camera session).
// One request in flight at a time on a private queue; results come back in captured-image pixels (the space
// ARKit's intrinsics use), so they can be lifted into the world with the camera that took the frame.

final class SpatialHandPipeline {
    /// Joints under this Vision confidence are dropped rather than guessed.
    static let minConfidence: Float = 0.3

    private let queue = DispatchQueue(label: "orbit.spatial.hands", qos: .userInitiated)
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()

    private static let joints: [(VNHumanHandPoseObservation.JointName, HandJoint)] = [
        (.wrist, .wrist),
        (.thumbCMC, .thumbCMC), (.thumbMP, .thumbMP), (.thumbIP, .thumbIP), (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexDIP, .indexDIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleDIP, .middleDIP), (.middleTip, .middleTip),
        (.ringMCP, .ringMCP), (.ringPIP, .ringPIP), (.ringDIP, .ringDIP), (.ringTip, .ringTip),
        (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleDIP, .littleDIP), (.littleTip, .littleTip),
    ]

    /// Runs hand pose on `buffer` (ARFrame.capturedImage, phone held in portrait) and calls back on the main queue
    /// with the hands found and the seconds Vision took.
    func detect(_ buffer: CVPixelBuffer, timestamp: Double, imageSize: SIMD2<Float>,
                completion: @escaping ([HandSample], Double) -> Void) {
        queue.async { [request] in
            let started: CFTimeInterval = CACurrentMediaTime()
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
            var hands: [HandSample] = []
            do {
                try handler.perform([request])
                for obs in request.results ?? [] {
                    if let hand = SpatialHandPipeline.sample(obs, timestamp: timestamp, imageSize: imageSize) {
                        hands.append(hand)
                    }
                }
            } catch {
                hands = []
            }
            let seconds: Double = CACurrentMediaTime() - started
            DispatchQueue.main.async { completion(hands, seconds) }
        }
    }

    private static func sample(_ obs: VNHumanHandPoseObservation, timestamp: Double,
                               imageSize: SIMD2<Float>) -> HandSample? {
        guard let found = try? obs.recognizedPoints(.all) else { return nil }
        var points: [HandJoint: SIMD2<Float>] = [:]
        var confidence: [HandJoint: Float] = [:]
        for (name, joint) in joints {
            guard let p = found[name], p.confidence >= minConfidence else { continue }
            let v = SIMD2<Float>(Float(p.location.x), Float(p.location.y))
            points[joint] = SpatialImageMap.rawPixel(fromVisionPortrait: v, imageSize: imageSize)
            confidence[joint] = p.confidence
        }
        guard points[.wrist] != nil, points.count >= 8 else { return nil }
        let side: Handedness
        switch obs.chirality {
        case .left: side = .left
        case .right: side = .right
        default: side = .unknown
        }
        return HandSample(timestamp: timestamp, handedness: side, points: points, confidence: confidence)
    }
}
