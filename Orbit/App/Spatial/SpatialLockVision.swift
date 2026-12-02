import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore
import Vision

// ORBIT SPATIAL LOCK, the Vision half: Apple's object tracker per lock on ARKit's camera frames, a salient-object
// search to frame what you pointed at and to find candidates when a lock is lost, and image feature prints to
// tell whether a candidate is the same object. All Vision work runs on one private queue; boxes are Vision's
// normalised upright-portrait rects (origin bottom-left), exactly what VNTrackObjectRequest takes and returns.

final class SpatialLockVision: @unchecked Sendable {
    struct Observation {
        let id: UUID
        let box: CGRect
        let confidence: Float
    }

    struct Candidate {
        let box: CGRect
        let distance: Float
    }

    struct PassResult {
        var observations: [Observation] = []
        /// Feature-print distance between the lock's reference view and its current view (same object).
        var selfDistances: [UUID: Float] = [:]
        /// The best-looking candidate for each lock being re-acquired.
        var candidates: [UUID: Candidate] = [:]
        var seconds: Double = 0
    }

    /// Below this, Vision's tracker is following something it isn't sure of: treated as a miss.
    static let minConfidence: Float = 0.3

    private let queue = DispatchQueue(label: "orbit.spatial.lock", qos: .userInitiated)
    private var sequence = VNSequenceRequestHandler()
    private var trackers: [UUID: VNTrackObjectRequest] = [:]
    private var references: [UUID: VNFeaturePrintObservation] = [:]

    /// Frames what's at `point` (Vision normalised), starts tracking it and stores its reference appearance.
    /// Calls back on the main queue with the box, or nil if nothing could be framed.
    func start(id: UUID, at point: CGPoint, buffer: CVPixelBuffer, completion: @escaping (CGRect?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let box: CGRect = self.frame(point, in: buffer)
            self.references[id] = self.featurePrint(buffer, box: box)
            self.trackers[id] = SpatialLockVision.tracker(box)
            DispatchQueue.main.async { completion(box) }
        }
    }

    /// Restarts a lock's tracker on a re-acquired box (keeps its reference appearance).
    func restart(id: UUID, box: CGRect) {
        queue.async { [weak self] in
            self?.trackers[id] = SpatialLockVision.tracker(box)
        }
    }

    /// Stops following a lock but keeps its appearance so it can be re-acquired.
    func suspend(id: UUID) {
        queue.async { [weak self] in
            self?.trackers[id] = nil
        }
    }

    func remove(id: UUID) {
        queue.async { [weak self] in
            self?.trackers[id] = nil
            self?.references[id] = nil
        }
    }

    func removeAll() {
        queue.async { [weak self] in
            self?.trackers.removeAll()
            self?.references.removeAll()
            self?.sequence = VNSequenceRequestHandler()
        }
    }

    /// One pass: track every active lock, sample appearance for `printFor`, and search for `reacquire` (lock id →
    /// predicted box centre, if any). Calls back on the main queue.
    func pass(_ buffer: CVPixelBuffer, printFor: Set<UUID>, reacquire: [UUID: CGPoint?],
              completion: @escaping (PassResult) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let started: CFTimeInterval = CACurrentMediaTime()
            var result = PassResult()
            for (id, request) in self.trackers {
                do {
                    try self.sequence.perform([request], on: buffer, orientation: .right)
                } catch {
                    result.observations.append(Observation(id: id, box: .zero, confidence: 0))
                    continue
                }
                guard let obs = request.results?.first as? VNDetectedObjectObservation else {
                    result.observations.append(Observation(id: id, box: .zero, confidence: 0))
                    continue
                }
                if obs.confidence >= SpatialLockVision.minConfidence {
                    request.inputObservation = obs
                }
                result.observations.append(Observation(id: id, box: obs.boundingBox, confidence: obs.confidence))
                if printFor.contains(id), obs.confidence >= 0.5, let ref = self.references[id],
                   let now = self.featurePrint(buffer, box: obs.boundingBox) {
                    var d: Float = 0
                    if (try? ref.computeDistance(&d, to: now)) != nil { result.selfDistances[id] = d }
                }
            }
            if !reacquire.isEmpty {
                let boxes: [CGRect] = self.salientBoxes(buffer)
                var printsLeft = 6
                for (id, near) in reacquire {
                    guard let ref = self.references[id] else { continue }
                    let ordered: [CGRect] = boxes.sorted { a, b in
                        guard let c = near else { return a.width * a.height < b.width * b.height }
                        return hypot(a.midX - c.x, a.midY - c.y) < hypot(b.midX - c.x, b.midY - c.y)
                    }
                    var best: Candidate? = nil
                    for box in ordered.prefix(3) {
                        guard printsLeft > 0 else { break }
                        printsLeft -= 1
                        guard let fp = self.featurePrint(buffer, box: box) else { continue }
                        var d: Float = 0
                        guard (try? ref.computeDistance(&d, to: fp)) != nil else { continue }
                        if best == nil || d < best!.distance { best = Candidate(box: box, distance: d) }
                    }
                    if let best { result.candidates[id] = best }
                }
            }
            result.seconds = CACurrentMediaTime() - started
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: helpers (queue only)

    private static func tracker(_ box: CGRect) -> VNTrackObjectRequest {
        let r = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: box))
        r.trackingLevel = .accurate
        return r
    }

    /// The smallest salient object containing `point`, else a box around it sized for a hand-held object.
    private func frame(_ point: CGPoint, in buffer: CVPixelBuffer) -> CGRect {
        let hits: [CGRect] = salientBoxes(buffer).filter { $0.insetBy(dx: -0.02, dy: -0.02).contains(point) }
        if let smallest = hits.min(by: { $0.width * $0.height < $1.width * $1.height }),
           smallest.width * smallest.height < 0.45 {
            return smallest
        }
        let w: CGFloat = 0.22
        let h: CGFloat = 0.16
        var box = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
        box.origin.x = min(max(box.origin.x, 0), 1 - w)
        box.origin.y = min(max(box.origin.y, 0), 1 - h)
        return box
    }

    private func salientBoxes(_ buffer: CVPixelBuffer) -> [CGRect] {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        guard (try? handler.perform([request])) != nil,
              let obs = request.results?.first as? VNSaliencyImageObservation else { return [] }
        return (obs.salientObjects ?? []).map { $0.boundingBox }.filter { $0.width > 0.02 && $0.height > 0.02 }
    }

    private func featurePrint(_ buffer: CVPixelBuffer, box: CGRect) -> VNFeaturePrintObservation? {
        let clamped: CGRect = box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull, clamped.width > 0.01, clamped.height > 0.01 else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.regionOfInterest = clamped
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .right, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        return request.results?.first as? VNFeaturePrintObservation
    }
}
