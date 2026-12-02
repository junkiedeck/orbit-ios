import Combine
import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import QuartzCore
import SwiftUI
import Vision

// ORBIT LENS on-device analysis. All Vision work runs on ONE serial queue, one job at a time, time-throttled per
// tool (objects ~10 Hz, hands ~15 Hz, body+face ~10 Hz; halved when the phone is hot). Frames that arrive while a
// job runs are dropped. Results are kept on the analysis queue and published as ONE value, `frame`, at most about
// 15 times a second. Only the overlay observes this object.

/// What the analyzer runs.
enum LensAIMode: Equatable {
    case off, objects, hands, body
}

// MARK: - Geometry

enum LensGeo {
    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }

    /// Ease-out: quick start, soft landing.
    static func ease(_ p: Double) -> Double {
        let q = clamp01(p)
        return q * (2 - q)
    }

    static func mix(_ a: CGFloat, _ b: CGFloat, _ k: Double) -> CGFloat { a + (b - a) * CGFloat(k) }

    static func mixPoint(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint {
        CGPoint(x: mix(a.x, b.x, k), y: mix(a.y, b.y, k))
    }

    static func mixRect(_ a: CGRect, _ b: CGRect, _ k: Double) -> CGRect {
        CGRect(x: mix(a.minX, b.minX, k), y: mix(a.minY, b.minY, k),
               width: mix(a.width, b.width, k), height: mix(a.height, b.height, k))
    }

    /// Where a box is `dt` seconds after it started gliding from `a` to `b` over `d` seconds.
    static func glide(_ a: CGRect, _ b: CGRect, since dt: Double, over d: Double) -> CGRect {
        guard d > 0 else { return b }
        return mixRect(a, b, ease(dt / d))
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull, !i.isEmpty else { return 0 }
        let inter: Double = Double(i.width * i.height)
        let areaA: Double = Double(a.width * a.height)
        let areaB: Double = Double(b.width * b.height)
        let total: Double = areaA + areaB - inter
        return total > 0 ? inter / total : 0
    }

    static func dist(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx: Double = Double(a.x - b.x)
        let dy: Double = Double(a.y - b.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Grow a box by `k` of its size on every side.
    static func expand(_ r: CGRect, by k: CGFloat) -> CGRect { r.insetBy(dx: -r.width * k, dy: -r.height * k) }

    /// Keep a normalized box inside the frame (the whole frame when nothing is left of it).
    static func clampUnit(_ r: CGRect) -> CGRect {
        let c = r.intersection(unit)
        if c.isNull || c.width <= 0 || c.height <= 0 { return unit }
        return c
    }
}

/// Vision's normalized coordinates (origin bottom-left, portrait buffer) to view points for an aspect-fill preview.
/// Buffers are already mirrored for the front camera; `flipX` is only set when the camera couldn't mirror them.
struct LensMapper {
    var view: CGSize
    var image: CGSize
    var flipX: Bool

    private var scale: CGFloat {
        guard image.width > 0, image.height > 0 else { return 1 }
        let sx: CGFloat = view.width / image.width
        let sy: CGFloat = view.height / image.height
        return max(sx, sy)
    }

    private var shown: CGSize {
        let s: CGFloat = scale
        return CGSize(width: image.width * s, height: image.height * s)
    }

    private var origin: CGPoint {
        let d = shown
        let ox: CGFloat = (view.width - d.width) / 2
        let oy: CGFloat = (view.height - d.height) / 2
        return CGPoint(x: ox, y: oy)
    }

    func rect(_ n: CGRect) -> CGRect {
        let d = shown
        let o = origin
        let nx: CGFloat = flipX ? (1 - n.maxX) : n.minX
        let ny: CGFloat = 1 - n.maxY
        let x: CGFloat = o.x + nx * d.width
        let y: CGFloat = o.y + ny * d.height
        return CGRect(x: x, y: y, width: n.width * d.width, height: n.height * d.height)
    }

    func point(_ n: CGPoint) -> CGPoint {
        let d = shown
        let o = origin
        let nx: CGFloat = flipX ? (1 - n.x) : n.x
        let ny: CGFloat = 1 - n.y
        return CGPoint(x: o.x + nx * d.width, y: o.y + ny * d.height)
    }
}

// MARK: - Results

/// One object followed across passes. Rects are normalized Vision coordinates; `from` -> `to` glides on screen.
struct LensBox: Identifiable {
    let id: Int
    var label: String
    var conf: Double
    var from: CGRect
    var to: CGRect
    var updated: Double
    var hits: Int
    var lastSeen: Double

    func rect(at t: Double) -> CGRect { LensGeo.glide(from, to, since: t - updated, over: 0.11) }
}

/// The locked object, followed by VNTrackObjectRequest.
struct LensLock {
    let token: Int
    let boxID: Int
    let label: String
    let started: Double
    var from: CGRect
    var to: CGRect
    var updated: Double
    var conf: Double
    var lowSince: Double?
    var lostAt: Double?

    func rect(at t: Double) -> CGRect { LensGeo.glide(from, to, since: t - updated, over: 0.11) }

    var shaky: Bool { lowSince != nil }
}

/// Everything the overlay draws, published as one value.
struct LensFrame {
    var boxes: [LensBox] = []
    var lock: LensLock?
    var hand: [CGPoint?] = []           // LensSkeleton.handOrder, normalized
    var body: [CGPoint?] = []           // LensSkeleton.bodyOrder, normalized
    var face: [[CGPoint]] = []          // landmark polylines, normalized image coordinates
    var imageSize = CGSize(width: 720, height: 1280)
    var flipX = false
    var basic = false                   // the YOLO model didn't load: saliency boxes
    var stamp: Double = 0

    var isEmpty: Bool { boxes.isEmpty && lock == nil && hand.isEmpty && body.isEmpty && face.isEmpty }
}

/// What one hand-pose pass saw (for the AIR state machine).
struct LensHandSample {
    var t: Double
    var seen = false
    var tip = CGPoint.zero              // index fingertip, normalized Vision coordinates
    var tipConf: Double = 0
    var pinch: Double = 1               // thumb tip to index tip / hand size
    var palm = false
    var fist = false

    init(t: Double) {
        self.t = t
    }
}

// MARK: - Skeletons

enum LensSkeleton {
    typealias HandJoint = VNHumanHandPoseObservation.JointName
    typealias BodyJoint = VNHumanBodyPoseObservation.JointName

    static let handOrder: [HandJoint] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip
    ]

    static let handBones: [(Int, Int)] = [
        (0, 1), (1, 2), (2, 3), (3, 4),
        (0, 5), (5, 6), (6, 7), (7, 8),
        (0, 9), (9, 10), (10, 11), (11, 12),
        (0, 13), (13, 14), (14, 15), (15, 16),
        (0, 17), (17, 18), (18, 19), (19, 20),
        (1, 5), (5, 9), (9, 13), (13, 17)
    ]

    static let tips: [Int] = [4, 8, 12, 16, 20]

    static let bodyOrder: [BodyJoint] = [
        .nose, .leftEye, .rightEye, .leftEar, .rightEar,
        .neck, .leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist,
        .root, .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle
    ]

    static let bodyBones: [(Int, Int)] = [
        (0, 1), (0, 2), (1, 3), (2, 4), (0, 5),
        (5, 6), (5, 7), (6, 8), (8, 10), (7, 9), (9, 11),
        (5, 12), (12, 13), (12, 14), (6, 13), (7, 14),
        (13, 15), (15, 17), (14, 16), (16, 18)
    ]
}

// MARK: - One Euro filter

/// One Euro filter (Casiez, Roussel, Vogel 2012): steady when the hand is still, quick when it moves.
struct LensOneEuro {
    var minCutoff: Double
    var beta: Double
    var dCutoff: Double
    private var x: Double?
    private var dx: Double = 0
    private var t: Double = 0

    init(minCutoff: Double = 1.0, beta: Double = 0.02, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    private static func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        let tau: Double = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    mutating func filter(_ value: Double, at time: Double) -> Double {
        guard let prev = x else {
            x = value
            t = time
            dx = 0
            return value
        }
        let dt: Double = max(time - t, 1.0 / 240.0)
        t = time
        let rawD: Double = (value - prev) / dt
        dx += LensOneEuro.alpha(dCutoff, dt) * (rawD - dx)
        let cutoff: Double = minCutoff + beta * abs(dx)
        let out: Double = prev + LensOneEuro.alpha(cutoff, dt) * (value - prev)
        x = out
        return out
    }

    mutating func reset() {
        x = nil
        dx = 0
    }
}

// MARK: - Hand rules

enum LensHandMath {
    typealias Joint = VNHumanHandPoseObservation.JointName

    /// Vision's joints to a sample. Distances are in pixels so the portrait aspect doesn't skew them.
    static func read(_ p: [Joint: VNRecognizedPoint], width w: Double, height h: Double, t: Double) -> LensHandSample {
        var s = LensHandSample(t: t)
        func px(_ j: Joint, _ minConf: Float) -> CGPoint? {
            guard let q = p[j], q.confidence >= minConf else { return nil }
            return CGPoint(x: Double(q.location.x) * w, y: Double(q.location.y) * h)
        }
        guard let wrist = px(.wrist, 0.3), let knuckle = px(.middleMCP, 0.3) else { return s }
        let size: Double = LensGeo.dist(wrist, knuckle)
        guard size > 6 else { return s }
        s.seen = true
        if let tip = p[.indexTip] {
            s.tip = tip.location
            s.tipConf = Double(tip.confidence)
        }
        if let a = px(.thumbTip, 0.3), let b = px(.indexTip, 0.3) {
            s.pinch = LensGeo.dist(a, b) / size
        }
        let fingers: [(Joint, Joint)] = [(.indexTip, .indexPIP), (.middleTip, .middlePIP), (.ringTip, .ringPIP),
                                         (.littleTip, .littlePIP)]
        var extended = 0
        var curled = 0
        for f in fingers {
            guard let tp = px(f.0, 0.2), let pp = px(f.1, 0.2) else { continue }
            let dTip: Double = LensGeo.dist(wrist, tp)
            let dJoint: Double = LensGeo.dist(wrist, pp)
            if dTip > dJoint * 1.12 && dTip > size * 1.3 {
                extended += 1
            } else if dTip < dJoint * 1.02 || dTip < size * 1.05 {
                curled += 1
            }
        }
        s.palm = extended == 4 && s.pinch > 0.6
        s.fist = curled >= 4 || (curled >= 3 && extended == 0)
        return s
    }
}

// MARK: - Analyzer

final class LensAnalyzer: ObservableObject {
    @Published private(set) var frame = LensFrame()

    /// Main thread: an object was confirmed in two passes.
    var onNewObject: (() -> Void)?
    /// Main thread: true when a lock holds, false when there's none or it was lost.
    var onLockChanged: ((Bool) -> Void)?
    /// Main thread: every hand-pose pass (image size, overlay flip).
    var onHand: ((LensHandSample, CGSize, Bool) -> Void)?

    private let queue = DispatchQueue(label: "orbit.lens.analysis", qos: .userInitiated)
    private let lock = NSLock()

    // guarded by lock
    private var mode: LensAIMode = .off
    private var busy = false
    private var lastRun: [Int: Double] = [:]
    private var hot = false
    private var thermalAt: Double = 0
    private var hzNow: Double = 0
    private var basicNow = false

    // analysis queue only
    private var loaded = false
    private var yolo: VNCoreMLRequest?
    private var saliency: VNGenerateObjectnessBasedSaliencyImageRequest?
    private let handRequest: VNDetectHumanHandPoseRequest
    private let bodyRequest = VNDetectHumanBodyPoseRequest()
    private let faceRequest = VNDetectFaceLandmarksRequest()
    private var tracker: VNTrackObjectRequest?
    private var sequence: VNSequenceRequestHandler?
    private var tracks: [LensBox] = []
    private var lockState: LensLock?
    private var nextID = 1
    private var nextToken = 1
    private var state = LensFrame()
    private var lastPublish: Double = 0
    private var publishQueued = false
    private var countStart: Double = 0
    private var count = 0

    init() {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        handRequest = r
    }

    /// Measured analysis passes per second (any thread).
    var hz: Double {
        lock.lock()
        defer { lock.unlock() }
        return hzNow
    }

    /// The YOLO model didn't load: objectness boxes only (any thread).
    var basic: Bool {
        lock.lock()
        defer { lock.unlock() }
        return basicNow
    }

    var isHot: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hot
    }

    /// Main thread.
    func setMode(_ m: LensAIMode) {
        lock.lock()
        let changed = mode != m
        mode = m
        if m == .off { hzNow = 0 }
        lock.unlock()
        guard changed else { return }
        queue.async { [weak self] in
            guard let self else { return }
            if m != .objects && m != .hands {
                self.tracks = []
                self.state.boxes = []
                self.dropLock(notify: true)
            }
            if m != .hands { self.state.hand = [] }
            if m != .body {
                self.state.body = []
                self.state.face = []
            }
            self.publish(force: true)
        }
    }

    /// Main thread: forget every box, the lock and the skeletons (the camera flipped or changed lens).
    func clearAll() {
        queue.async { [weak self] in
            guard let self else { return }
            self.tracks = []
            self.dropLock(notify: true)
            let basic = self.state.basic
            self.state = LensFrame()
            self.state.basic = basic
            self.publish(force: true)
        }
    }

    /// Main thread: lock onto a box; VNTrackObjectRequest follows it from now on.
    func lockOn(_ b: LensBox) {
        let now: Double = CACurrentMediaTime()
        let r = LensGeo.clampUnit(b.rect(at: now))
        queue.async { [weak self] in
            guard let self else { return }
            self.tracker?.isLastFrame = true
            let req = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: r))
            req.trackingLevel = .accurate
            self.tracker = req
            self.sequence = VNSequenceRequestHandler()
            let l = LensLock(token: self.nextToken, boxID: b.id, label: b.label, started: now, from: r, to: r,
                             updated: now, conf: b.conf, lowSince: nil, lostAt: nil)
            self.nextToken += 1
            self.lockState = l
            self.state.lock = l
            self.publish(force: true)
            DispatchQueue.main.async { self.onLockChanged?(true) }
        }
    }

    /// Main thread.
    func release() {
        queue.async { [weak self] in
            guard let self else { return }
            self.dropLock(notify: true)
            self.publish(force: true)
        }
    }

    // MARK: scheduling (video queue)

    /// Offered every camera frame. Runs at most one job at a time; picks whichever job is most overdue.
    func offer(_ pb: CVPixelBuffer, flip: Bool) {
        let now: Double = CACurrentMediaTime()
        lock.lock()
        if now - thermalAt > 1 {
            thermalAt = now
            let s = ProcessInfo.processInfo.thermalState
            hot = s == .serious || s == .critical
        }
        if busy || mode == .off {
            lock.unlock()
            return
        }
        let k: Double = hot ? 2 : 1
        var plan: [(job: Int, gap: Double)] = []
        switch mode {
        case .off: break
        case .objects: plan = [(job: 0, gap: 0.1 * k)]
        case .hands: plan = [(job: 1, gap: k / 15.0), (job: 0, gap: 0.25 * k)]
        case .body: plan = [(job: 2, gap: 0.1 * k)]
        }
        var pick = -1
        var worst: Double = 0
        for p in plan {
            let last: Double = lastRun[p.job] ?? 0
            let late: Double = (now - last) / p.gap
            if late >= 1 && late > worst {
                worst = late
                pick = p.job
            }
        }
        if pick < 0 {
            lock.unlock()
            return
        }
        busy = true
        lastRun[pick] = now
        lock.unlock()
        let job = pick
        queue.async { [weak self] in
            guard let self else { return }
            self.run(job, pb, flip)
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
        }
    }

    // MARK: analysis queue

    private func run(_ job: Int, _ pb: CVPixelBuffer, _ flip: Bool) {
        let w: Int = CVPixelBufferGetWidth(pb)
        let h: Int = CVPixelBufferGetHeight(pb)
        let size = CGSize(width: w, height: h)
        let now: Double = CACurrentMediaTime()
        switch job {
        case 0: objects(pb, now)
        case 1: hands(pb, size, flip, now)
        default: bodyPass(pb, now)
        }
        state.imageSize = size
        state.flipX = flip
        state.stamp = now
        countPass(now)
        publish(force: false)
    }

    private func countPass(_ now: Double) {
        if countStart == 0 { countStart = now }
        count += 1
        let span: Double = now - countStart
        if span >= 1 {
            let v: Double = Double(count) / span
            count = 0
            countStart = now
            lock.lock()
            hzNow = v
            lock.unlock()
        }
    }

    private func loadModel() {
        guard !loaded else { return }
        loaded = true
        var model: VNCoreMLModel?
        if let url = Bundle.main.url(forResource: "YOLOv3TinyInt8LUT", withExtension: "mlmodelc") {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .all
            if let ml = try? MLModel(contentsOf: url, configuration: cfg) {
                model = try? VNCoreMLModel(for: ml)
            }
        }
        if let m = model {
            let r = VNCoreMLRequest(model: m)
            r.imageCropAndScaleOption = .scaleFill
            yolo = r
        } else {
            saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        }
        let isBasic = model == nil
        state.basic = isBasic
        lock.lock()
        basicNow = isBasic
        lock.unlock()
    }

    private func objects(_ pb: CVPixelBuffer, _ now: Double) {
        if !loaded { loadModel() }
        var found: [(label: String, conf: Double, rect: CGRect)] = []
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        if let r = yolo {
            if (try? handler.perform([r])) != nil {
                let obs = (r.results ?? []).compactMap { $0 as? VNRecognizedObjectObservation }
                for o in obs {
                    guard let top = o.labels.first else { continue }
                    let c = Double(top.confidence)
                    if c >= 0.3 { found.append((label: top.identifier, conf: c, rect: o.boundingBox)) }
                }
            }
        } else if let r = saliency {
            if (try? handler.perform([r])) != nil {
                let obs = (r.results ?? []).compactMap { $0 as? VNSaliencyImageObservation }
                for s in obs {
                    for o in (s.salientObjects ?? []).prefix(6) {
                        found.append((label: "object", conf: Double(o.confidence), rect: o.boundingBox))
                    }
                }
            }
        }
        match(found, now)
        trackLock(pb, now)
    }

    /// Greedy IoU matching (same label first) keeps IDs stable; matched boxes are smoothed and glide on screen.
    private func match(_ found: [(label: String, conf: Double, rect: CGRect)], _ now: Double) {
        var next = tracks
        var pairs: [(t: Int, d: Int, score: Double)] = []
        for (ti, tr) in next.enumerated() {
            for (di, d) in found.enumerated() {
                let o: Double = LensGeo.iou(tr.to, d.rect)
                if o >= 0.25 {
                    let bonus: Double = tr.label == d.label ? 0.25 : 0
                    pairs.append((t: ti, d: di, score: o + bonus))
                }
            }
        }
        pairs.sort { $0.score > $1.score }
        var usedT = Set<Int>()
        var usedD = Set<Int>()
        var fresh = false
        for p in pairs where !usedT.contains(p.t) && !usedD.contains(p.d) {
            usedT.insert(p.t)
            usedD.insert(p.d)
            let d = found[p.d]
            var tr = next[p.t]
            let shownNow: CGRect = tr.rect(at: now)
            tr.from = shownNow
            tr.to = LensGeo.mixRect(tr.to, d.rect, 0.65)          // smoothing: 65% toward the new measurement
            tr.updated = now
            tr.lastSeen = now
            tr.conf = tr.conf * 0.4 + d.conf * 0.6
            if d.label != tr.label && d.conf > tr.conf { tr.label = d.label }
            tr.hits += 1
            if tr.hits == 2 { fresh = true }
            next[p.t] = tr
        }
        for (di, d) in found.enumerated() where !usedD.contains(di) {
            next.append(LensBox(id: nextID, label: d.label, conf: d.conf, from: d.rect, to: d.rect, updated: now,
                                hits: 1, lastSeen: now))
            nextID += 1
        }
        next.removeAll { now - $0.lastSeen > 0.6 }
        tracks = next
        state.boxes = next.filter { $0.hits >= 2 || $0.conf >= 0.6 }
        if fresh { DispatchQueue.main.async { [weak self] in self?.onNewObject?() } }
    }

    private func trackLock(_ pb: CVPixelBuffer, _ now: Double) {
        guard var l = lockState else { return }
        if l.lostAt == nil, let t = tracker, let seq = sequence {
            do {
                try seq.perform([t], on: pb, orientation: .up)
                if let o = (t.results ?? []).compactMap({ $0 as? VNDetectedObjectObservation }).first {
                    t.inputObservation = o
                    l.from = l.rect(at: now)
                    l.to = o.boundingBox
                    l.updated = now
                    l.conf = Double(o.confidence)
                    if l.conf < 0.3 {
                        let since: Double = l.lowSince ?? now
                        l.lowSince = since
                        if now - since >= 0.5 { l.lostAt = now }
                    } else {
                        l.lowSince = nil
                    }
                }
            } catch {
                l.lostAt = now
                tracker = nil
                sequence = nil
            }
        }
        if l.lostAt == nil && now - l.updated > 1.5 { l.lostAt = now }       // the tracker went quiet: say so
        if let lost = l.lostAt, now - lost > 0.6 {
            dropLock(notify: true)
            return
        }
        let justLost = l.lostAt != nil && lockState?.lostAt == nil
        lockState = l
        state.lock = l
        if justLost { DispatchQueue.main.async { [weak self] in self?.onLockChanged?(false) } }
    }

    private func dropLock(notify: Bool) {
        let had = lockState != nil
        tracker?.isLastFrame = true
        tracker = nil
        sequence = nil
        lockState = nil
        state.lock = nil
        if had && notify { DispatchQueue.main.async { [weak self] in self?.onLockChanged?(false) } }
    }

    private func hands(_ pb: CVPixelBuffer, _ size: CGSize, _ flip: Bool, _ now: Double) {
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        var sample = LensHandSample(t: now)
        var joints: [CGPoint?] = []
        do {
            try handler.perform([handRequest])
            let all = (handRequest.results ?? []).compactMap { $0 as? VNHumanHandPoseObservation }
            if let obs = all.first {
                let pts = try obs.recognizedPoints(.all)
                sample = LensHandMath.read(pts, width: Double(size.width), height: Double(size.height), t: now)
                joints = LensSkeleton.handOrder.map { (j: VNHumanHandPoseObservation.JointName) -> CGPoint? in
                    guard let q = pts[j], q.confidence >= 0.3 else { return nil }
                    return q.location
                }
            }
        } catch {}
        let any = joints.contains { $0 != nil }
        state.hand = any ? joints : []
        let s = sample
        DispatchQueue.main.async { [weak self] in self?.onHand?(s, size, flip) }
    }

    private func bodyPass(_ pb: CVPixelBuffer, _ now: Double) {
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        do {
            try handler.perform([bodyRequest, faceRequest])
        } catch {}
        var joints: [CGPoint?] = []
        let bodies = (bodyRequest.results ?? []).compactMap { $0 as? VNHumanBodyPoseObservation }
        if let b = bodies.first, let pts = try? b.recognizedPoints(.all) {
            joints = LensSkeleton.bodyOrder.map { (j: VNHumanBodyPoseObservation.JointName) -> CGPoint? in
                guard let q = pts[j], q.confidence >= 0.25 else { return nil }
                return q.location
            }
        }
        var face: [[CGPoint]] = []
        let faces = (faceRequest.results ?? []).compactMap { $0 as? VNFaceObservation }
        if let f = faces.first, let lm = f.landmarks {
            let bb: CGRect = f.boundingBox
            let regions: [VNFaceLandmarkRegion2D?] = [lm.faceContour, lm.leftEyebrow, lm.rightEyebrow, lm.leftEye,
                                                      lm.rightEye, lm.noseCrest, lm.nose, lm.outerLips, lm.innerLips]
            for region in regions {
                guard let region else { continue }
                let pts: [CGPoint] = region.normalizedPoints.map { p -> CGPoint in
                    let x: CGFloat = bb.minX + p.x * bb.width
                    let y: CGFloat = bb.minY + p.y * bb.height
                    return CGPoint(x: x, y: y)
                }
                if pts.count > 1 { face.append(pts) }
            }
        }
        let any = joints.contains { $0 != nil }
        state.body = any ? joints : []
        state.face = face
    }

    /// At most ~15 publishes a second; the newest state wins.
    private func publish(force: Bool) {
        if publishQueued { return }
        let now: Double = CACurrentMediaTime()
        let wait: Double = force ? 0 : max(0, lastPublish + 1.0 / 15.0 - now)
        publishQueued = true
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.publishQueued = false
            self.lastPublish = CACurrentMediaTime()
            let f = self.state
            DispatchQueue.main.async { self.frame = f }
        }
    }
}
