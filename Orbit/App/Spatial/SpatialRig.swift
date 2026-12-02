import ARKit
import Darwin
import SceneKit
import SwiftUI
import UIKit
import simd

// ORBIT SPATIAL rig: owns the one ARSession while Spatial is open (the Lens camera is stopped, exactly like
// Measure), fans each ARKit frame out to hands, the point cloud, the recorder and the HUD, and keeps the world
// model of pins. Every number it shows is measured here; nothing is simulated.

struct SpatialStats: Equatable {
    var arFPS: Double = 0
    var renderFPS: Double = 0
    var handHz: Double = 0
    var handMs: Double = 0
    var tracking = "starting"
    var mapping = "—"
    var featurePoints = 0
    var planes = 0
    var pins = 0
    var hands = 0
    var gesture = "—"
    /// Hand distance is a palm-size prior, never a measurement: shown dimmed with "est.".
    var handDistance: Float? = nil
    /// Per-stage latency percentiles and result age (frame captured -> result applied), measured live.
    var handLat = "—"
    var handAge = "—"
    var lockLat = "—"
    var depthLat = "—"
    var thermal = "nominal"
    var load = "full"
    var memoryMB: Double = 0
    var recording: String? = nil
    var locks = "none"
    var lockMs: Double = 0
    /// Depth model: latency, fit error on held-out ARKit points, live error against ARKit plane hits.
    var depth = "starting"
    var depthReady = false
    var handModel: Float? = nil
}

/// Counts SceneKit renders on the render thread for the HUD's render fps.
final class SpatialRenderCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func tick() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    func take() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let n = count
        count = 0
        return n
    }
}

@MainActor
final class SpatialRig: NSObject, ObservableObject {
    @Published private(set) var trackingText = "Starting AR… move the phone slowly."
    @Published private(set) var trackingOK = false
    @Published private(set) var stats = SpatialStats()
    @Published private(set) var handsOn = true
    @Published private(set) var pointsOn = true
    @Published private(set) var depthOn = false
    @Published private(set) var recording = false
    @Published private(set) var pinCount = 0
    @Published private(set) var lockCount = 0
    @Published private(set) var spaces: [SpatialSpaceMeta] = []
    @Published private(set) var saving = false
    /// The saved space that's loaded or was just saved.
    @Published private(set) var spaceName: String? = nil
    /// "Looking…" / "Not recognised yet" / "Recognised" while a saved space is loaded.
    @Published private(set) var relocText: String? = nil
    @Published var toast: String? = nil

    static var supported: Bool { ARWorldTrackingConfiguration.isSupported }

    private struct HandTrack {
        var smoother = HandSmoother()
        var engine = GestureEngine()
        var node: SCNNode
        var lastSeen: Double = 0
        var depth: Float? = nil
        var smoothed: HandSample? = nil
    }

    private enum GrabSource: Equatable {
        case hand(Handedness)
        case touch
    }

    private struct Grab {
        let pinID: UUID
        let name: String
        let source: GrabSource
        let ghost: SCNNode
        var transform: simd_float4x4
        var provenance: Provenance
    }

    private weak var view: ARSCNView?
    private let scene = SCNScene()
    private var ticker: CADisplayLink?
    private var running = false

    private let handPipeline = SpatialHandPipeline()
    private var handBusy = false
    private var lastHandStart: Double = 0
    private var tracks: [Handedness: HandTrack] = [:]
    private var lastHandSamples: [HandSample] = []

    private var world = SpatialWorld()
    private var grab: Grab? = nil
    private var labelText: [UUID: String] = [:]
    private let cursorNode = SpatialNodes.cursor()
    private let cloudNode = SCNNode()

    private var arRate = RateMeter()
    private var handRate = RateMeter()
    private var handLatency = LatencyMeter()
    nonisolated let renderCounter = SpatialRenderCounter()
    private var lastARTimestamp: Double = 0
    private var frameIndex = 0
    private var lastHUD: CFTimeInterval = 0
    private var lastRenderTake: CFTimeInterval = 0
    private var load: SpatialLoad = .full
    private var lastToastAt: CFTimeInterval = 0

    // Spatial Lock
    private let lockVision = SpatialLockVision()
    private var locks: [SpatialLockTrack] = []
    private var lockNodes: [UUID: SCNNode] = [:]
    private var trailNodes: [UUID: SCNNode] = [:]
    private var lockBusy = false
    private var lastLockStart: Double = 0
    private var lockLatency = LatencyMeter()
    private var handAge = LatencyMeter()
    private var lastPrint: [UUID: Double] = [:]
    private var lastReacquire: [UUID: Double] = [:]
    private var gateFailures: [UUID: Int] = [:]
    private var lockLabel: [UUID: String] = [:]
    private var lockCounter = 0
    private var pendingPinch: [Handedness: SIMD2<Float>] = [:]
    private var lastLongPress: CFTimeInterval = 0
    static let maxLocks = 3
    private var judge = RelocalizationJudge()
    // Spatial Controls
    var menu: SpatialMenuState? = nil
    var dial: SpatialDialState? = nil
    var zones: [UUID: Float] = [:]
    var zoneNodes: [UUID: SCNNode] = [:]
    var zoneInside: [UUID: Set<String>] = [:]
    var trailsHidden = Set<UUID>()
    var handPoints: [Handedness: SIMD3<Float>] = [:]
    var twoHand = TwoHandGesture()
    var twoHandZone: (id: UUID, base: Float)? = nil
    // Computational depth
    let depthEngine = SpatialDepthEngine()
    var depth = SpatialDepthState()
    let depthNode = SCNNode()

    private let recorder = SpatialRecorder()
    private var lastRecord: Double = 0
    private var recordTick = 0

    // Find Anything (ORBIT 3.0 #4): the Space it's in, whether its coordinates hold, and the way to a found thing
    @Published private(set) var spaceID: UUID? = nil
    @Published private(set) var findOn = false
    @Published private(set) var findNote: String? = nil
    @Published private(set) var findTarget: SpatialFindTarget? = nil
    @Published private(set) var findArrow: FindMath.Pointer? = nil
    var findAnchored = false
    var findBusy = false
    var lastFindStart: Double = 0
    let findNode = SCNNode()

    // Room OS, Holo Table and Rose (ORBIT 3.0 #28, #11, #12): what's out in the room, and what's being placed
    @Published private(set) var placing: PlaceKind? = nil
    @Published private(set) var placed: [UUID: PlaceKind] = [:]
    @Published private(set) var roseMood: RoseSpot.Mood = .idle
    @Published private(set) var roseWords: String? = nil
    lazy var room = RoomFeed()
    lazy var rose = RoseSpot()
    let listenerNode = SCNNode()
    var placeNodes: [UUID: SCNNode] = [:]
    var lastRoomFetch: CFTimeInterval = 0
    var lastPlaceStep: Double = 0
    var tableAngle: Float = 0
    var tableSpin: Float = 0
    var tableGrab: SpatialTableGrab? = nil

    // MARK: lifecycle

    func attach(_ v: ARSCNView) {
        view = v
        v.scene = scene
        v.delegate = self
        if cursorNode.parent == nil { scene.rootNode.addChildNode(cursorNode) }
        if cloudNode.parent == nil {
            cloudNode.renderingOrder = -1
            scene.rootNode.addChildNode(cloudNode)
        }
        if depthNode.parent == nil {
            depthNode.renderingOrder = -2
            depthNode.isHidden = true
            scene.rootNode.addChildNode(depthNode)
        }
        if findNode.parent == nil {
            findNode.isHidden = true
            scene.rootNode.addChildNode(findNode)
        }
        if listenerNode.parent == nil { scene.rootNode.addChildNode(listenerNode) }
        room.onChange = { [weak self] s in self?.roomChanged(s) }
        rose.onChange = { [weak self] m, w in self?.roseChanged(m, w) }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.45
        v.addGestureRecognizer(tap)
        v.addGestureRecognizer(pan)
        v.addGestureRecognizer(hold)
        run()
    }

    func resume() {
        guard view != nil, !running else { return }
        run()
    }

    func pause() {
        ticker?.invalidate()
        ticker = nil
        rose.halt()
        tableGrab = nil
        if recording { toggleRecording() }
        if running { view?.session.pause() }
        running = false
        handBusy = false
    }

    private func run() {
        guard let v = view, Self.supported else { return }
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = [.horizontal, .vertical]
        cfg.environmentTexturing = .none
        v.session.run(cfg)
        running = true
        lastRenderTake = CACurrentMediaTime()
        judge.reset()
        relocText = nil
        findLost()
        refreshSpaces()
        guard ticker == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        ticker = link
    }

    // MARK: per frame

    @objc func step(_ link: CADisplayLink) {
        guard running, let v = view, let frame = v.session.currentFrame else { return }
        let ts: Double = frame.timestamp
        if ts != lastARTimestamp {
            lastARTimestamp = ts
            arRate.tick(ts)
            frameIndex += 1
            newFrame(frame)
        }
        let now: CFTimeInterval = CACurrentMediaTime()
        if now - lastHUD >= 0.25 {
            lastHUD = now
            refreshHUD(frame, now: now)
        }
    }

    private func newFrame(_ frame: ARFrame) {
        setTracking(frame.camera.trackingState)
        updateRelocalization(frame)
        let ts: Double = frame.timestamp

        // The cloud of feature points ARKit is tracking right now (real, sparse, refreshed every few frames).
        let every: Int = load.pointCloudEvery
        if pointsOn, every > 0, frameIndex % every == 0 {
            let pts: [simd_float3] = frame.rawFeaturePoints?.points ?? []
            cloudNode.geometry = pts.isEmpty ? nil : SpatialNodes.pointCloud(pts)
        }
        cloudNode.isHidden = !pointsOn || every == 0

        // Hands: one Vision pass in flight at a time, at the rate the thermal ladder allows.
        let cam: PinholeCamera = Self.camera(frame)
        if handsOn, let interval = load.handInterval, !handBusy, ts - lastHandStart >= interval * 0.9 {
            handBusy = true
            lastHandStart = ts
            handPipeline.detect(frame.capturedImage, timestamp: ts, imageSize: cam.imageSize) { [weak self] samples, seconds in
                MainActor.assumeIsolated {
                    self?.handleHands(samples, camera: cam, seconds: seconds, t: ts)
                }
            }
        }

        // Locks: their own Vision pass, on their own queue, so hands stay responsive.
        if locks.contains(where: { $0.state != .lost }), !lockBusy, ts - lastLockStart >= Self.lockInterval(load) * 0.9 {
            startLockPass(frame, camera: cam)
        }

        // Depth: the network on the Neural Engine, a few times a second, fitted to ARKit's points on return.
        if let interval = load.depthInterval, !depth.busy, ts - depth.lastStart >= interval * 0.9 {
            startDepthPass(frame, camera: cam)
        } else if load.depthInterval == nil {
            depthNode.isHidden = true
        }

        if recording, ts - lastRecord >= 0.1 {
            lastRecord = ts
            recordTick += 1
            recorder.append(record(frame), image: recordTick % 2 == 0 ? frame.capturedImage : nil)
        }

        findStep(frame)
        placeStep(frame)
    }

    private func record(_ frame: ARFrame) -> SpatialFrameRecord {
        let m: simd_float4x4 = frame.camera.transform
        let cols: [SIMD4<Float>] = [m.columns.0, m.columns.1, m.columns.2, m.columns.3]
        let k: simd_float3x3 = frame.camera.intrinsics
        let res: CGSize = frame.camera.imageResolution
        let gestures: [String] = tracks.keys.sorted { $0.rawValue < $1.rawValue }.map { key in
            "\(key.rawValue):\(tracks[key]?.engine.stateLabel ?? "—")"
        }
        return SpatialFrameRecord(t: frame.timestamp,
                                  camera: cols.flatMap { [$0.x, $0.y, $0.z, $0.w] },
                                  intrinsics: [k[0][0], k[1][1], k[2][0], k[2][1]],
                                  imageSize: [Float(res.width), Float(res.height)],
                                  tracking: Self.trackingLabel(frame.camera.trackingState),
                                  mapping: Self.mappingLabel(frame.worldMappingStatus),
                                  featurePoints: frame.rawFeaturePoints?.points.count ?? 0,
                                  hands: lastHandSamples, gestures: gestures, frame: nil)
    }

    // MARK: hands

    private func handleHands(_ samples: [HandSample], camera: PinholeCamera, seconds: Double, t: Double) {
        handBusy = false
        guard running else { return }
        handLatency.add(seconds: seconds)
        handAge.add(seconds: lastARTimestamp - t)
        handRate.tick(t)
        lastHandSamples = samples
        var passCodes: [String] = []                 // recorded with the raw samples, so replay can be checked

        // Two hands of the same chirality: the second becomes "unknown" so both keep their own filters.
        var assigned: [(Handedness, HandSample)] = []
        var used = Set<Handedness>()
        for s in samples {
            var key: Handedness = s.handedness
            if used.contains(key) { key = .unknown }
            guard !used.contains(key) else { continue }
            used.insert(key)
            assigned.append((key, s))
        }

        for (key, sample) in assigned {
            var track: HandTrack = tracks[key] ?? HandTrack(node: makeHandNode())
            let smooth: HandSample = track.smoother.smooth(sample)
            if let raw = HandDepth.estimate(smooth, focal: camera.fx) {
                track.depth = track.smoother.smoothDepth(raw, at: t)
            }
            track.lastSeen = t
            track.smoothed = smooth
            let events: [GestureEvent] = track.engine.update(smooth)
            passCodes += events.map { key.tag + ":" + $0.code }
            if let d = track.depth {
                var joints: [HandJoint: simd_float3] = [:]
                for (j, p) in smooth.points { joints[j] = camera.worldPoint(pixel: p, depth: d) }
                let pinch: simd_float3? = track.engine.pinchPoint.map { camera.worldPoint(pixel: $0, depth: d) }
                let fwd: simd_float3 = -simd_float3(camera.transform.columns.2.x, camera.transform.columns.2.y,
                                                    camera.transform.columns.2.z)
                SpatialNodes.pose(track.node, world: joints, pinch: pinch, pinching: track.engine.pinching,
                                  cameraForward: fwd)
            }
            tracks[key] = track
            handle(events, from: key, camera: camera)
        }

        for key in Array(tracks.keys) where !used.contains(key) {
            guard var track = tracks[key] else { continue }
            let events: [GestureEvent] = track.engine.missing(at: t)
            passCodes += events.map { key.tag + ":" + $0.code }
            if t - track.lastSeen > 0.25 {
                track.node.isHidden = true
                track.smoother.reset()
                track.smoothed = nil
            }
            tracks[key] = track
            handle(events, from: key, camera: camera)
        }

        if recording { recorder.appendLine(SpatialHandRecord(t: t, hands: samples, events: passCodes)) }
        handleTwoHands(t: t, camera: camera)

        // Where each hand is (index tip, or the pinch while pinching), for zones and menu hover.
        handPoints = [:]
        var hoverPixel: SIMD2<Float>? = nil
        for key in [Handedness.right, .left, .unknown] {
            guard let tr = tracks[key], let s = tr.smoothed, !tr.node.isHidden, let d = tr.depth else { continue }
            guard let tip = tr.engine.pinching ? tr.engine.pinchPoint : s.points[.indexTip] else { continue }
            handPoints[key] = camera.worldPoint(pixel: tip, depth: d)
            if hoverPixel == nil { hoverPixel = tip }
        }
        if dial == nil { menuHover(hoverPixel, camera: camera) }

        updateCursor(camera)
    }

    private func makeHandNode() -> SCNNode {
        let n = SpatialNodes.hand()
        scene.rootNode.addChildNode(n)
        return n
    }

    private func handle(_ events: [GestureEvent], from key: Handedness, camera: PinholeCamera) {
        for e in events {
            switch e {
            case .pinchBegan(let p):
                pinchBegan(at: p, from: key, camera: camera)
            case .pinchMoved(let p):
                dialMoved(key, roll: tracks[key]?.engine.roll ?? 0)
                holoPinchMoved(p, from: key, camera: camera)
                if let g = grab, g.source == .hand(key) {
                    let r = camera.ray(pixel: p)
                    moveGrab(to: raycast(origin: r.origin, direction: r.direction))
                }
            case .pinchHeld(let p):
                // Hold a pinch still over something: lock onto it.
                if let start = pendingPinch[key], simd_distance(start, p) < 60 {
                    pendingPinch[key] = nil
                    lock(atPixel: p, camera: camera)
                } else {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                }
            case .pinchEnded(let p):
                if dialEnded(key) { break }
                if holoPinchEnded(key) { break }
                if let g = grab, g.source == .hand(key) {
                    commitGrab()
                } else if pendingPinch.removeValue(forKey: key) != nil {
                    placePin(atPixel: p, camera: camera)
                }
            case .pinchCancelled:
                pendingPinch[key] = nil
                dialCancelled(key)
                _ = holoPinchEnded(key)
                if let g = grab, g.source == .hand(key) { cancelGrab() }
            case .poseChanged(let pose):
                if pose == .openPalm, dial == nil { closeMenu() }
                if pose == .point || pose == .openPalm || pose == .fist {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
        }
    }

    /// A pinch on a pin grabs it. Anywhere else it waits: released quickly it drops a pin, held still it locks.
    private func pinchBegan(at p: SIMD2<Float>, from key: Handedness, camera: PinholeCamera) {
        guard grab == nil else { return }
        if menuPinchBegan(p, from: key, camera: camera) { return }
        if let pin = world.nearest(to: p, camera: camera, radius: 150) {
            beginGrab(pin, source: .hand(key))
            return
        }
        if holoPinchBegan(p, from: key, camera: camera) { return }
        pendingPinch[key] = p
    }

    private func placePin(atPixel p: SIMD2<Float>, camera: PinholeCamera) {
        guard !searchingForSpace else {
            say("Wait until ORBIT recognises the space, then pin.")
            return
        }
        let r = camera.ray(pixel: p)
        if let kind = placing {
            if let hit = raycast(origin: r.origin, direction: r.direction) {
                place(kind, at: hit)
            } else {
                say("No surface under your pinch yet. Sweep the phone slowly so ORBIT can map it.")
                SoundFX.shared.play(.error, volume: 0.35)
            }
            return
        }
        if let hit = raycast(origin: r.origin, direction: r.direction) {
            addPin(hit.transform, provenance: hit.provenance)
        } else {
            say("No surface under your pinch yet. Sweep the phone slowly so ORBIT can map it.")
            SoundFX.shared.play(.error, volume: 0.35)
        }
    }

    /// The cursor: where a pointing index finger or an active pinch lands on a surface.
    private func updateCursor(_ camera: PinholeCamera) {
        guard grab == nil else {
            cursorNode.isHidden = true
            return
        }
        let order: [Handedness] = [.right, .left, .unknown]
        for key in order {
            guard let track = tracks[key], let s = track.smoothed, !track.node.isHidden else { continue }
            var pixel: SIMD2<Float>? = nil
            if track.engine.pinching {
                pixel = track.engine.pinchPoint
            } else if track.engine.pose == .point {
                pixel = s.points[.indexTip]
            }
            guard let px = pixel else { continue }
            let r = camera.ray(pixel: px)
            if let hit = raycast(origin: r.origin, direction: r.direction) {
                cursorNode.simdTransform = hit.transform
                SpatialNodes.styleCursor(cursorNode, measured: hit.provenance == .arkitTracked,
                                         pressed: track.engine.pinching)
                cursorNode.isHidden = false
                return
            }
        }
        cursorNode.isHidden = true
    }

    // MARK: raycasts (existing plane geometry first = tracked; then estimated planes = triangulated)

    private func raycast(origin: simd_float3, direction: simd_float3) -> (transform: simd_float4x4, provenance: Provenance)? {
        guard let v = view else { return nil }
        let targets: [(ARRaycastQuery.Target, Provenance)] = [(.existingPlaneGeometry, .arkitTracked),
                                                              (.estimatedPlane, .triangulated)]
        for (target, prov) in targets {
            let q = ARRaycastQuery(origin: origin, direction: direction, allowing: target, alignment: .any)
            if let r = v.session.raycast(q).first { return (r.worldTransform, prov) }
        }
        return depthHit(origin: origin, direction: direction)
    }

    private func raycast(screen p: CGPoint) -> (transform: simd_float4x4, provenance: Provenance)? {
        guard let v = view else { return nil }
        let targets: [(ARRaycastQuery.Target, Provenance)] = [(.existingPlaneGeometry, .arkitTracked),
                                                              (.estimatedPlane, .triangulated)]
        for (target, prov) in targets {
            guard let q = v.raycastQuery(from: p, allowing: target, alignment: .any) else { continue }
            if let r = v.session.raycast(q).first { return (r.worldTransform, prov) }
        }
        // No surface ARKit knows: try the fitted depth map (model-estimated, shown as such).
        let a: SCNVector3 = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0))
        let b: SCNVector3 = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
        let o = simd_float3(a.x, a.y, a.z)
        let dir: simd_float3 = simd_float3(b.x, b.y, b.z) - o
        guard simd_length(dir) > 1e-6 else { return nil }
        return depthHit(origin: o, direction: simd_normalize(dir))
    }

    // MARK: pins

    func addPin(_ transform: simd_float4x4, provenance: Provenance) {
        guard let v = view else { return }
        let name: String = world.nextName()
        let anchor = ARAnchor(name: SpatialNodes.pinPrefix + name, transform: transform)
        v.session.add(anchor: anchor)
        world.add(SpatialPin(id: anchor.identifier, name: name, position: Self.translation(transform),
                             provenance: provenance, created: lastARTimestamp))
        pinCount = world.pins.count
        SoundFX.shared.play(.drop, volume: 0.6)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func anchor(_ id: UUID) -> ARAnchor? {
        view?.session.currentFrame?.anchors.first { $0.identifier == id }
    }

    private func beginGrab(_ pin: SpatialPin, source: GrabSource) {
        guard let v = view, let a = anchor(pin.id) else { return }
        v.node(for: a)?.isHidden = true
        let ghost: SCNNode = SpatialNodes.pin(name: pin.name, ghost: true)
        ghost.simdTransform = a.transform
        scene.rootNode.addChildNode(ghost)
        grab = Grab(pinID: pin.id, name: pin.name, source: source, ghost: ghost, transform: a.transform,
                    provenance: pin.provenance)
        cursorNode.isHidden = true
        SoundFX.shared.play(.grab, volume: 0.55)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }

    private func moveGrab(to hit: (transform: simd_float4x4, provenance: Provenance)?) {
        guard var g = grab, let hit else { return }
        g.transform = hit.transform
        g.provenance = hit.provenance
        g.ghost.simdTransform = hit.transform
        grab = g
    }

    private func commitGrab() {
        guard let g = grab, let v = view else { return }
        grab = nil
        if let old = anchor(g.pinID) { v.session.remove(anchor: old) }
        let fresh = ARAnchor(name: SpatialNodes.pinPrefix + g.name, transform: g.transform)
        v.session.add(anchor: fresh)
        world.rekey(g.pinID, to: fresh.identifier)
        world.move(fresh.identifier, to: Self.translation(g.transform), provenance: g.provenance)
        labelText[g.pinID] = nil
        let ghost: SCNNode = g.ghost
        // Keep the ghost until ARKit has made the new anchor's node, so the pin never blinks out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { ghost.removeFromParentNode() }
        SoundFX.shared.play(.drop, volume: 0.6)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func cancelGrab() {
        guard let g = grab else { return }
        grab = nil
        if let a = anchor(g.pinID) { view?.node(for: a)?.isHidden = false }
        g.ghost.removeFromParentNode()
        SoundFX.shared.play(.click, volume: 0.4)
    }

    func undo() {
        guard grab == nil, let last = world.pins.last else { return }
        if let a = anchor(last.id) { view?.session.remove(anchor: a) }
        world.remove(last.id)
        labelText[last.id] = nil
        pinCount = world.pins.count
        SoundFX.shared.play(.click)
    }

    func clear() {
        if grab != nil { cancelGrab() }
        for pin in world.pins {
            if let a = anchor(pin.id) { view?.session.remove(anchor: a) }
        }
        world.removeAll()
        labelText.removeAll()
        pinCount = 0
        removeAllLocks()
        SoundFX.shared.play(.click)
    }

    // MARK: touch (every gesture has a touch alternative)

    @objc func tapped(_ g: UITapGestureRecognizer) {
        guard let v = view, grab == nil, CACurrentMediaTime() - lastLongPress > 0.8 else { return }
        guard !searchingForSpace else {
            say("Wait until ORBIT recognises the space, then pin.")
            return
        }
        let p: CGPoint = g.location(in: v)
        if menuTap(p) { return }
        if placeTap(p) { return }
        if let hit = raycast(screen: p) {
            addPin(hit.transform, provenance: hit.provenance)
        } else {
            say("No surface there yet. Sweep the phone slowly over it first.")
            SoundFX.shared.play(.error, volume: 0.35)
        }
    }

    @objc func panned(_ g: UIPanGestureRecognizer) {
        guard let v = view else { return }
        let p: CGPoint = g.location(in: v)
        if tablePan(g.state, at: p) { return }
        switch g.state {
        case .began:
            guard grab == nil, let pin = nearestPin(toScreen: p, radius: 56) else { return }
            beginGrab(pin, source: .touch)
        case .changed:
            if let gr = grab, gr.source == .touch { moveGrab(to: raycast(screen: p)) }
        case .ended:
            if let gr = grab, gr.source == .touch { commitGrab() }
        case .cancelled, .failed:
            if let gr = grab, gr.source == .touch { cancelGrab() }
        default:
            break
        }
    }

    private func nearestPin(toScreen p: CGPoint, radius: CGFloat) -> SpatialPin? {
        guard let v = view else { return nil }
        var best: (SpatialPin, CGFloat)? = nil
        for pin in world.pins {
            let s: SCNVector3 = v.projectPoint(SCNVector3(pin.position.x, pin.position.y, pin.position.z))
            guard s.z > 0, s.z < 1 else { continue }
            let d: CGFloat = hypot(CGFloat(s.x) - p.x, CGFloat(s.y) - p.y)
            if d <= radius, best == nil || d < best!.1 { best = (pin, d) }
        }
        return best?.0
    }

    // MARK: toggles

    func toggleHands() {
        handsOn.toggle()
        if !handsOn {
            for key in Array(tracks.keys) {
                tracks[key]?.node.isHidden = true
            }
            if let g = grab, g.source != .touch { cancelGrab() }
            tracks.removeAll()
            cursorNode.isHidden = true
        }
        Haptics.select()
    }

    func togglePoints() {
        pointsOn.toggle()
        cloudNode.isHidden = !pointsOn
        Haptics.select()
    }

    func toggleRecording() {
        if recording {
            let (records, frames) = recorder.stop()
            recording = false
            say("Saved \(records) poses + \(frames) frames to Files › On My iPhone › ORBIT › Spatial.")
            SoundFX.shared.play(.done, volume: 0.6)
            return
        }
        let res: CGSize = view?.session.currentFrame?.camera.imageResolution ?? CGSize(width: 1920, height: 1440)
        guard recorder.start(imageSize: res) != nil else {
            say("Couldn't start a recording (storage).")
            return
        }
        recording = true
        lastRecord = 0
        say("Recording camera pose, hands and frames. On this phone only.")
        SoundFX.shared.play(.capture, volume: 0.6)
    }

    // MARK: HUD

    private func refreshHUD(_ frame: ARFrame, now: CFTimeInterval) {
        var s = stats
        s.arFPS = arRate.rate(now: lastARTimestamp)
        let renders: Int = renderCounter.take()
        let dt: Double = max(now - lastRenderTake, 0.001)
        lastRenderTake = now
        s.renderFPS = Double(renders) / dt
        s.handHz = handsOn ? handRate.rate(now: lastARTimestamp) : 0
        s.handMs = handLatency.averageMs
        s.tracking = Self.trackingLabel(frame.camera.trackingState)
        s.mapping = Self.mappingLabel(frame.worldMappingStatus)
        s.featurePoints = frame.rawFeaturePoints?.points.count ?? 0
        s.planes = frame.anchors.filter { $0 is ARPlaneAnchor }.count
        s.pins = world.pins.count
        let visible: [(Handedness, HandTrack)] = tracks.filter { !$0.value.node.isHidden }
            .sorted { $0.key.rawValue > $1.key.rawValue }
            .map { ($0.key, $0.value) }
        s.hands = visible.count
        s.gesture = visible.isEmpty ? "—" : visible.map { key, t in
            let side: String = key == .left ? "L" : key == .right ? "R" : "?"
            return "\(side) \(t.engine.stateLabel)"
        }.joined(separator: " · ")
        s.handDistance = visible.first?.1.depth
        let thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
        s.thermal = Self.thermalLabel(thermal)
        let newLoad: SpatialLoad = SpatialLoad.forThermal(thermal.rawValue)
        if newLoad != load {
            load = newLoad
            if load == .survival { say("Phone is very hot: hands paused to keep tracking smooth.") }
        }
        s.load = load.label
        s.memoryMB = Self.footprintMB()
        s.recording = recorder.status
        s.locks = locks.isEmpty ? "none" : locks.map { l in
            "\(l.name.replacingOccurrences(of: "Lock ", with: "L")) \(l.state.rawValue)"
        }.joined(separator: " · ")
        s.lockMs = lockLatency.averageMs
        s.handLat = handLatency.label
        s.handAge = handAge.label
        s.lockLat = lockLatency.label
        s.depthLat = depth.latency.label
        (s.depth, s.depthReady) = depthSummary()
        s.handModel = depth.handModel
        if s != stats { stats = s }
        refreshPinLabels(frame)
        refreshLockLabels(frame)
        refreshFindArrow(frame)
        roomTick(now)
    }

    /// Each pin's label shows its distance from the phone (ARKit-tracked), refreshed when it changes by a cm.
    private func refreshPinLabels(_ frame: ARFrame) {
        guard let v = view else { return }
        let cam: simd_float3 = Self.translation(frame.camera.transform)
        for pin in world.pins {
            guard let a = anchor(pin.id), let node = v.node(for: a) else { continue }
            let d: Float = simd_distance(cam, Self.translation(a.transform))
            let text: String = String(format: "%@ · %.2f m", pin.name, d)
            guard labelText[pin.id] != text,
                  let visual = node.childNode(withName: "orbit.pin", recursively: false) else { continue }
            labelText[pin.id] = text
            SpatialNodes.setPinLabel(visual, text: text)
        }
    }

    // MARK: helpers

    private func say(_ text: String) {
        let now: CFTimeInterval = CACurrentMediaTime()
        guard text != toast || now - lastToastAt > 3 else { return }
        lastToastAt = now
        toast = text
    }

    private func setTracking(_ state: ARCamera.TrackingState) {
        var text = ""
        var ok = false
        switch state {
        case .normal:
            ok = true
            text = pinCount == 0 && lockCount == 0
                ? "Pinch or tap to pin. Hold a pinch (or long-press) on an object to lock it."
                : "Pinch a pin to carry it. Hold a pinch on an object to lock it."
        case .notAvailable:
            text = "AR tracking isn't available right now."
        case .limited(let reason):
            switch reason {
            case .initializing: text = "Mapping the room… move the phone slowly."
            case .excessiveMotion: text = "Too fast. Move the phone slowly."
            case .insufficientFeatures: text = "Too plain or too dark. Aim at something with detail."
            case .relocalizing: text = "Relocalizing… hold steady."
            @unknown default: text = "Tracking is limited. Move the phone slowly."
            }
        @unknown default:
            text = "Tracking is limited. Move the phone slowly."
        }
        if searchingForSpace, let name = spaceName {
            text = relocText == "Not recognised yet"
                ? "\(name) not recognised yet. Stand where you saved it; look at the same things slowly."
                : "Looking for \(name)… pins appear once ORBIT is sure."
        }
        if text != trackingText { trackingText = text }
        if ok != trackingOK { trackingOK = ok }
    }

    static func trackingLabel(_ state: ARCamera.TrackingState) -> String {
        switch state {
        case .normal: return "normal"
        case .notAvailable: return "unavailable"
        case .limited(let r):
            switch r {
            case .initializing: return "limited: init"
            case .excessiveMotion: return "limited: motion"
            case .insufficientFeatures: return "limited: features"
            case .relocalizing: return "limited: reloc"
            @unknown default: return "limited"
            }
        @unknown default: return "unknown"
        }
    }

    static func mappingLabel(_ status: ARFrame.WorldMappingStatus) -> String {
        switch status {
        case .notAvailable: return "none"
        case .limited: return "limited"
        case .extending: return "extending"
        case .mapped: return "mapped"
        @unknown default: return "unknown"
        }
    }

    static func thermalLabel(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func camera(_ frame: ARFrame) -> PinholeCamera {
        let res: CGSize = frame.camera.imageResolution
        return PinholeCamera(intrinsics: frame.camera.intrinsics, transform: frame.camera.transform,
                             imageSize: SIMD2<Float>(Float(res.width), Float(res.height)))
    }

    static func lockInterval(_ load: SpatialLoad) -> Double {
        switch load {
        case .full: return 1.0 / 30.0
        case .reduced: return 1.0 / 20.0
        case .minimal, .survival: return 1.0 / 10.0
        }
    }

    static func translation(_ m: simd_float4x4) -> simd_float3 {
        simd_float3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    /// The app's memory footprint (what iOS counts against it), MB.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}

// MARK: - SceneKit / ARKit callbacks (render thread)

extension SpatialRig: ARSCNViewDelegate {
    nonisolated func renderer(_ renderer: SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
        if let plane = anchor as? ARPlaneAnchor {
            node.addChildNode(SpatialNodes.plane(plane, device: renderer.device))
        } else if let name = anchor.name, name.hasPrefix(SpatialNodes.pinPrefix) {
            node.addChildNode(SpatialNodes.pin(name: String(name.dropFirst(SpatialNodes.pinPrefix.count))))
        } else if let kind = PlaceName.kind(anchor.name) {
            // Room OS, the Holo Table and Rose need what's live (on the main thread) to build their visuals.
            let id: UUID = anchor.identifier
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard node.parent != nil else { return }        // taken away again before this ran
                    self?.placeAdded(kind, id: id, node: node)
                }
            }
        }
    }

    nonisolated func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let plane = anchor as? ARPlaneAnchor,
              let visual = node.childNode(withName: "orbit.plane", recursively: false) else { return }
        SpatialNodes.updatePlane(visual, anchor: plane)
    }

    nonisolated func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        renderCounter.tick()
    }
}

// MARK: - Spatial Lock (lock an object, follow it in world space, predict it when hidden, re-find it by appearance)

extension SpatialRig {
    /// Locks onto whatever is at `pixel` (captured-image pixels). Its first 3D fix is the surface behind it.
    func lock(atPixel px: SIMD2<Float>, camera: PinholeCamera) {
        guard let frame = view?.session.currentFrame else { return }
        guard locks.filter({ $0.state != .lost }).count < Self.maxLocks else {
            say("Up to \(Self.maxLocks) locks at once. Clear one first.")
            SoundFX.shared.play(.error, volume: 0.35)
            return
        }
        let r = camera.ray(pixel: px)
        guard let hit = raycast(origin: r.origin, direction: r.direction) else {
            say("Can't place that in 3D yet. Sweep the phone slowly so ORBIT can map behind it.")
            SoundFX.shared.play(.error, volume: 0.35)
            return
        }
        lockCounter += 1
        let id = UUID()
        let name = "Lock \(lockCounter)"
        let track = SpatialLockTrack(id: id, name: name, position: Self.translation(hit.transform), t: frame.timestamp)
        locks.append(track)
        let node: SCNNode = SpatialNodes.lock(name: name)
        node.simdPosition = track.filter.position
        scene.rootNode.addChildNode(node)
        lockNodes[id] = node
        let trail = SCNNode()
        trail.renderingOrder = 69
        scene.rootNode.addChildNode(trail)
        trailNodes[id] = trail
        lockCount = locks.count
        let v: SIMD2<Float> = SpatialImageMap.visionPortrait(fromRawPixel: px, imageSize: camera.imageSize)
        lockVision.start(id: id, at: CGPoint(x: CGFloat(v.x), y: CGFloat(v.y)), buffer: frame.capturedImage) { _ in }
        SoundFX.shared.play(.lock, volume: 0.7)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    @objc func held(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let v = view, grab == nil, let frame = v.session.currentFrame else { return }
        lastLongPress = CACurrentMediaTime()
        let cam: PinholeCamera = Self.camera(frame)
        // Screen point → surface hit → back through the camera model to the captured-image pixel.
        guard let hit = raycast(screen: g.location(in: v)),
              let proj = cam.project(Self.translation(hit.transform)) else {
            say("Can't place that in 3D yet. Sweep the phone slowly so ORBIT can map behind it.")
            return
        }
        lock(atPixel: proj.pixel, camera: cam)
    }

    func startLockPass(_ frame: ARFrame, camera cam: PinholeCamera) {
        let ts: Double = frame.timestamp
        lockBusy = true
        lastLockStart = ts
        var printFor = Set<UUID>()
        var reacquire: [UUID: CGPoint?] = [:]
        for l in locks where l.state != .lost {
            // Learn what this object looks like from several views while it's confidently tracked.
            let every: Double = l.appearance.selfDistances.count < 3 ? 0.3 : 1.0
            if l.state.isObserved, l.observations >= 3, l.appearance.selfDistances.count < 10,
               ts - (lastPrint[l.id] ?? 0) >= every {
                printFor.insert(l.id)
                lastPrint[l.id] = ts
            }
            let searching: Bool = l.state == .reacquiring || l.state == .predicting || l.state == .occluded
            if searching, l.appearance.ready, ts - (lastReacquire[l.id] ?? 0) >= 0.5 {
                lastReacquire[l.id] = ts
                var hint: CGPoint? = nil
                if let e = l.estimate(at: ts), let proj = cam.project(e.value), cam.contains(proj.pixel) {
                    let v = SpatialImageMap.visionPortrait(fromRawPixel: proj.pixel, imageSize: cam.imageSize)
                    hint = CGPoint(x: CGFloat(v.x), y: CGFloat(v.y))
                }
                reacquire[l.id] = hint
            }
        }
        lockVision.pass(frame.capturedImage, printFor: printFor, reacquire: reacquire) { [weak self] result in
            MainActor.assumeIsolated {
                self?.handleLockPass(result, camera: cam, t: ts)
            }
        }
    }

    private func worldPoint(ofVisionBox box: CGRect, camera: PinholeCamera) -> simd_float3? {
        let c = SIMD2<Float>(Float(box.midX), Float(box.midY))
        let px: SIMD2<Float> = SpatialImageMap.rawPixel(fromVisionPortrait: c, imageSize: camera.imageSize)
        let r = camera.ray(pixel: px)
        guard let hit = raycast(origin: r.origin, direction: r.direction) else { return nil }
        return Self.translation(hit.transform)
    }

    func handleLockPass(_ result: SpatialLockVision.PassResult, camera: PinholeCamera, t: Double) {
        lockBusy = false
        guard running else { return }
        lockLatency.add(seconds: result.seconds)
        var seen = Set<UUID>()

        for o in result.observations {
            guard let i = locks.firstIndex(where: { $0.id == o.id }), locks[i].state != .lost,
                  o.confidence >= SpatialLockVision.minConfidence else { continue }
            if let p = worldPoint(ofVisionBox: o.box, camera: camera) {
                if locks[i].observe(p, t: t) {
                    gateFailures[o.id] = 0
                    seen.insert(o.id)
                } else {
                    // The tracker's box keeps landing somewhere physically impossible: it has drifted onto
                    // something else. Stop trusting it; appearance search takes over.
                    let n: Int = (gateFailures[o.id] ?? 0) + 1
                    gateFailures[o.id] = n
                    if n >= 6 {
                        lockVision.suspend(id: o.id)
                        gateFailures[o.id] = 0
                    }
                }
            } else {
                locks[i].observe2D(t: t)
                seen.insert(o.id)
            }
        }

        for (id, d) in result.selfDistances {
            guard let i = locks.firstIndex(where: { $0.id == id }) else { continue }
            locks[i].appearance.learn(d)
        }

        for (id, candidate) in result.candidates {
            guard let i = locks.firstIndex(where: { $0.id == id }), !seen.contains(id),
                  locks[i].state != .lost, locks[i].appearance.accepts(candidate.distance),
                  let p = worldPoint(ofVisionBox: candidate.box, camera: camera) else { continue }
            locks[i].reacquire(p, t: t)
            lockVision.restart(id: id, box: candidate.box)
            gateFailures[id] = 0
            seen.insert(id)
            SoundFX.shared.play(.detect, volume: 0.5)
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.7)
        }

        for i in locks.indices where !seen.contains(locks[i].id) {
            let before: LockState = locks[i].state
            locks[i].miss(t: t)
            if locks[i].state == .lost, before != .lost {
                lockVision.suspend(id: locks[i].id)
                say("\(locks[i].name) lost. ORBIT won't guess: hold a pinch on it to lock again.")
                SoundFX.shared.play(.error, volume: 0.3)
            }
        }
        updateLockNodes(t)
        updateMenuAndZones(t)
        if recording {
            for l in locks {
                let p: SIMD3<Float> = l.filter.position
                recorder.appendLine(SpatialLockRecord(t: t, name: l.name, state: l.state.rawValue,
                                                      position: [p.x, p.y, p.z], speed: simd_length(l.filter.velocity)))
            }
        }
    }

    private func updateLockNodes(_ t: Double) {
        for l in locks {
            guard let node = lockNodes[l.id] else { continue }
            node.simdPosition = l.estimate(at: t)?.value ?? l.filter.position
            SpatialNodes.styleLock(node, state: l.state)
            if l.state.isObserved { trailNodes[l.id]?.geometry = SpatialNodes.trail(l.trail) }
        }
    }

    func refreshLockLabels(_ frame: ARFrame) {
        let cam: simd_float3 = Self.translation(frame.camera.transform)
        let t: Double = frame.timestamp
        for l in locks {
            guard let node = lockNodes[l.id] else { continue }
            var text: String
            var dim = false
            if let e = l.estimate(at: t) {
                if case .predicted(let h) = e.provenance {
                    text = String(format: "%@ · predicted +%.0f ms", l.name, h * 1000)
                    dim = true
                } else {
                    let d: Float = simd_distance(cam, e.value)
                    text = String(format: "%@ · %@ · %.2f m", l.name, l.state.rawValue, d)
                }
            } else {
                text = "\(l.name) · \(l.state.rawValue)"
                dim = l.state != .lost
            }
            if l.speed > 0.08, l.state.isObserved {
                text += String(format: " · %.0f cm/s", l.speed * 100)
            }
            guard lockLabel[l.id] != text else { continue }
            lockLabel[l.id] = text
            SpatialNodes.setLabel(node, text: text, dim: dim)
        }
    }

    func removeAllLocks() {
        closeMenu()
        dial = nil
        for (_, n) in zoneNodes { n.removeFromParentNode() }
        zoneNodes.removeAll()
        zones.removeAll()
        zoneInside.removeAll()
        trailsHidden.removeAll()
        lockVision.removeAll()
        for (_, n) in lockNodes { n.removeFromParentNode() }
        for (_, n) in trailNodes { n.removeFromParentNode() }
        lockNodes.removeAll()
        trailNodes.removeAll()
        locks.removeAll()
        lockLabel.removeAll()
        lastPrint.removeAll()
        lastReacquire.removeAll()
        gateFailures.removeAll()
        lockCount = 0
    }
}

// MARK: - Spatial Memory (save a space, come back, restore its pins only once ARKit has truly relocalised)

extension SpatialRig {
    var searchingForSpace: Bool {
        if case .searching = judge.state { return true }
        return false
    }

    func refreshSpaces() {
        spaces = SpatialMapStore.shared.list()
    }

    /// ARKit's mapping status right now, for the Save button ("mapped" or "extending" save well).
    var mappingReady: Bool {
        guard let s = view?.session.currentFrame?.worldMappingStatus else { return false }
        return s == .mapped || s == .extending
    }

    /// Saves the current space (the user confirmed in the Spaces sheet).
    func saveSpace() {
        guard let v = view, !saving else { return }
        guard !searchingForSpace else {
            say("Wait until ORBIT recognises this space before saving over it.")
            return
        }
        saving = true
        let name: String = SpatialSpaceNaming.nextName(existing: spaces.map { $0.name }, date: Date())
        var pins: [String: String] = [:]
        for a in v.session.currentFrame?.anchors ?? [] {
            if let n = a.name, n.hasPrefix(SpatialNodes.pinPrefix) {
                pins[a.identifier.uuidString] = String(n.dropFirst(SpatialNodes.pinPrefix.count))
            }
        }
        v.session.getCurrentWorldMap { [weak self] map, error in
            DispatchQueue.global(qos: .userInitiated).async {
                let meta: SpatialSpaceMeta? = map.flatMap { SpatialMapStore.shared.save($0, name: name, pins: pins) }
                let reason: String? = error?.localizedDescription
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.finishSave(meta, reason: reason)
                    }
                }
            }
        }
    }

    private func finishSave(_ meta: SpatialSpaceMeta?, reason: String?) {
        saving = false
        guard let meta else {
            say("Couldn't save: \(reason ?? "ARKit has no map yet"). Look around the room a little more.")
            SoundFX.shared.play(.error, volume: 0.4)
            return
        }
        spaceName = meta.name
        spaceID = meta.id
        findAnchored = true                 // saved from this session: its coordinates are this session's
        refreshSpaces()
        let kb: Int = meta.mapBytes / 1024
        say("Saved \(meta.name): \(meta.pins.count) pins, \(meta.featurePoints) landmarks, \(kb) KB, on this phone only.")
        SoundFX.shared.play(.success, volume: 0.6)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// Restarts ARKit on a saved map. Its pins stay hidden until the judge confirms relocalisation.
    func loadSpace(_ meta: SpatialSpaceMeta) {
        guard let v = view else { return }
        guard let loaded = SpatialMapStore.shared.load(meta.id) else {
            say("That space couldn't be read. Delete it and save it again.")
            return
        }
        let (map, stored) = loaded
        if grab != nil { cancelGrab() }
        removeAllLocks()
        world.removeAll()
        labelText.removeAll()
        pinCount = 0
        clearPlaces()
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = [.horizontal, .vertical]
        cfg.environmentTexturing = .none
        cfg.initialWorldMap = map
        v.session.run(cfg, options: [.resetTracking, .removeExistingAnchors])
        judge.begin(at: lastARTimestamp)
        spaceName = stored.name
        spaceID = meta.id
        findAnchored = false                // until ARKit recognises it
        showFound(nil)
        say("Looking for \(stored.name)… stand where you saved it and look around slowly.")
        SoundFX.shared.play(.scan, volume: 0.5)
    }

    func deleteSpace(_ meta: SpatialSpaceMeta) {
        SpatialMapStore.shared.delete(meta.id)
        if spaceName == meta.name, !searchingForSpace { spaceName = nil }
        if spaceID == meta.id {
            setFind(false)
            showFound(nil)
            spaceID = nil
            findAnchored = false
        }
        refreshSpaces()
        SoundFX.shared.play(.click)
    }

    /// Per frame while a saved space is loaded: feed the judge, keep restored pins hidden until it's sure.
    func updateRelocalization(_ frame: ARFrame) {
        guard judge.state != .idle else { return }
        let wasRecognized: Bool = judge.isRecognized
        judge.update(Self.signal(frame.camera.trackingState), at: frame.timestamp)
        let recognized: Bool = judge.isRecognized
        for a in frame.anchors {
            guard let n = a.name, n.hasPrefix(SpatialNodes.pinPrefix) || n.hasPrefix(PlaceName.prefix) else { continue }
            view?.node(for: a)?.isHidden = !recognized
        }
        if recognized, !wasRecognized {
            // ARKit has aligned the saved map: the restored anchors are now where they were.
            for a in frame.anchors {
                guard let n = a.name, n.hasPrefix(SpatialNodes.pinPrefix) else { continue }
                let name = String(n.dropFirst(SpatialNodes.pinPrefix.count))
                world.noteName(name)
                world.add(SpatialPin(id: a.identifier, name: name, position: Self.translation(a.transform),
                                     provenance: .arkitTracked, created: frame.timestamp))
            }
            pinCount = world.pins.count
            relocText = "Recognised"
            findAnchored = true
            say("Recognised \(spaceName ?? "the space"). \(pinCount) pins are back where you left them.")
            SoundFX.shared.play(.success, volume: 0.6)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else if !recognized {
            if wasRecognized { findAnchored = false }      // lost it again: positions don't hold until it's back
            relocText = judge.needsHint(at: frame.timestamp) ? "Not recognised yet" : "Looking…"
        }
    }

    static func signal(_ state: ARCamera.TrackingState) -> TrackingSignal {
        switch state {
        case .normal: return .normal
        case .notAvailable: return .unavailable
        case .limited(let r):
            switch r {
            case .relocalizing: return .relocalizing
            case .initializing: return .initializing
            default: return .limited
            }
        @unknown default: return .limited
        }
    }
}

// MARK: - Find Anything (ORBIT 3.0 #4): while "Remember things" is on in a Space whose coordinates hold, a small
// upright photo goes to Rose's PC every 2 seconds; each thing its detector names is placed in the room by raycasting its
// box's centre from where the camera was, and the PC remembers the place. SpatialFind.swift has the API and the sheet.

extension SpatialRig {
    /// Saved in this session, or loaded and recognised: positions mean the same thing next visit.
    var findReady: Bool { spaceID != nil && findAnchored }

    func setFind(_ on: Bool) {
        guard on != findOn else { return }
        if on && !findReady {
            say("Save this space first, or load one and let ORBIT recognise it.")
            return
        }
        findOn = on
        findNote = on ? "Looking for things every 2 seconds." : nil
    }

    /// ARKit started over (a new run, or tracking reset after an interruption): the Space's coordinates no longer
    /// hold until it's loaded and recognised again, so nothing more is placed in it.
    func findLost() {
        findAnchored = false
        if findOn {
            findOn = false
            findNote = nil
            say("Find paused: ARKit started over. Load this space again to keep remembering things.")
        }
        if findTarget != nil { showFound(nil) }
    }

    /// Per frame: one photo in flight at a time, every 2 seconds, only while tracking is good and the phone is cool.
    func findStep(_ frame: ARFrame) {
        if findAnchored, case .limited(.initializing) = frame.camera.trackingState { findLost() }
        guard findOn, findReady, !findBusy, load != .survival, let space = spaceID,
              frame.timestamp - lastFindStart >= FindMath.interval else { return }
        guard case .normal = frame.camera.trackingState else { return }
        findBusy = true
        lastFindStart = frame.timestamp
        let cam: PinholeCamera = Self.camera(frame)
        let pixels: CVPixelBuffer = frame.capturedImage
        let name: String = spaceName ?? ""
        // The photo is made off the main thread, and the camera buffer is let go before the network wait.
        DispatchQueue.global(qos: .utility).async {
            let jpeg: Data? = SpatialFindPhoto.jpeg(pixels)
            Task { @MainActor [weak self] in
                var found: [SpatialFound] = []
                var failed: Bool = jpeg == nil
                if let jpeg {
                    do { found = try await SpatialFindAPI.frame(jpeg) } catch { failed = true }
                }
                self?.placeFound(found, failed: failed, camera: cam, space: space, name: name)
            }
        }
    }

    func placeFound(_ found: [SpatialFound], failed: Bool, camera cam: PinholeCamera, space: UUID, name: String) {
        findBusy = false
        guard findOn, spaceID == space, findAnchored else { return }
        if failed {
            findNote = "Rose's PC didn't answer that one. Still trying."
            return
        }
        var items: [[String: Any]] = []
        var names: [String] = []
        for f in found {
            let px: SIMD2<Float> = FindMath.nativePixel(portrait: f.centre, imageSize: cam.imageSize)
            let dir: simd_float3 = cam.worldPoint(pixel: px, depth: 1) - cam.position
            guard simd_length(dir) > 1e-6,
                  let hit = raycast(origin: cam.position, direction: simd_normalize(dir)) else { continue }
            let p: simd_float3 = Self.translation(hit.transform)
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite, simd_distance(p, cam.position) < 8 else { continue }
            items.append(["id": f.id, "label": f.label, "pos": [Double(p.x), Double(p.y), Double(p.z)], "score": f.score])
            if !names.contains(f.name) { names.append(f.name) }
        }
        guard !items.isEmpty else {
            findNote = "Looking for things every 2 seconds."
            return
        }
        findNote = "Saw " + names.prefix(4).joined(separator: ", ") + "."
        let sid: String = space.uuidString
        let batch: [[String: Any]] = items
        Task { try? await SpatialFindAPI.seen(space: sid, name: name, items: batch) }
    }

    /// A pin on the thing, and the arrow on screen; nil clears both.
    func showFound(_ t: SpatialFindTarget?) {
        findTarget = t
        findArrow = nil
        for c in findNode.childNodes { c.removeFromParentNode() }
        guard let t else {
            findNode.isHidden = true
            return
        }
        findNode.addChildNode(SpatialNodes.pin(name: t.name))
        findNode.simdPosition = t.pos
        findNode.isHidden = false
        say("Follow the arrow to the \(t.name.lowercased()).")
    }

    /// Four times a second with the HUD: where the thing is on screen, or which way to turn.
    func refreshFindArrow(_ frame: ARFrame) {
        guard let t = findTarget, let v = view, v.bounds.width > 0 else { return }
        let p: SCNVector3 = v.projectPoint(SCNVector3(t.pos.x, t.pos.y, t.pos.z))
        let size = SIMD2<Float>(Float(v.bounds.width), Float(v.bounds.height))
        let metres: Float = simd_distance(Self.translation(frame.camera.transform), t.pos)
        let a: FindMath.Pointer? = FindMath.pointer(projected: SIMD3<Float>(p.x, p.y, p.z), viewSize: size, margin: 56,
                                                    metres: metres)
        if a != findArrow { findArrow = a }
    }
}

// MARK: - Room OS, Holo Table and Rose (ORBIT 3.0 #28, #11, #12): live pieces of ORBIT on real surfaces. Each is an
// ARAnchor named "orbit.place|<kind>", so a saved Space keeps it and it comes back once ORBIT recognises the room.
// SpatialPlace.swift has the feed, the panel art, the nodes, Rose's voice and the sheet; Core/RoomPlace.swift the math.

extension SpatialRig {
    /// From the Place sheet: the next tap (or quick pinch) on a surface puts `kind` there.
    func beginPlacing(_ kind: PlaceKind) {
        guard Self.supported else {
            say("Room OS needs ARKit world tracking, which this device doesn't support.")
            return
        }
        guard !searchingForSpace else {
            say("Wait until ORBIT recognises the space, then place things.")
            return
        }
        placing = kind
        switch kind {
        case .table: say("Tap a table or the floor for the Holo Table.")
        case .rose: say("Tap a table or the floor for Rose.")
        case .pipeline, .calls, .money, .missions: say("Tap a wall or a table for \(kind.title).")
        }
    }

    func cancelPlacing() {
        placing = nil
    }

    /// Takes a placed thing out of the room (and out of the Space the next time it's saved).
    func removePlace(_ id: UUID, quiet: Bool = false) {
        let kind: PlaceKind? = placed[id]
        if let a = anchor(id) { view?.session.remove(anchor: a) }
        placeNodes[id]?.removeFromParentNode()
        placeNodes[id] = nil
        placed[id] = nil
        if kind == .rose { rose.detach() }
        if kind == .table {
            tableGrab = nil
            tableSpin = 0
        }
        if !quiet { SoundFX.shared.play(.click, volume: 0.5) }
    }

    /// Puts `kind` where a tap or pinch met a surface, turned to face you. One of each: placing it again moves it.
    func place(_ kind: PlaceKind, at hit: (transform: simd_float4x4, provenance: Provenance)) {
        guard let v = view, let frame = v.session.currentFrame else { return }
        let m: simd_float4x4 = hit.transform
        let normal = simd_float3(m.columns.1.x, m.columns.1.y, m.columns.1.z)   // a raycast hit's Y is the surface normal
        guard let t = PlaceMath.transform(kind, hit: Self.translation(m), normal: normal,
                                          camera: Self.translation(frame.camera.transform)) else {
            say(kind == .rose ? "Rose stands on a table or the floor, not on a wall."
                : "The Holo Table goes on a table or the floor, not on a wall.")
            SoundFX.shared.play(.error, volume: 0.35)
            return
        }
        for (id, k) in placed where k == kind { removePlace(id, quiet: true) }
        let made = ARAnchor(name: PlaceName.make(kind), transform: t)
        v.session.add(anchor: made)
        placed[made.identifier] = kind
        placing = nil
        if kind != .rose, CACurrentMediaTime() - lastRoomFetch > 15 { lastRoomFetch = 0 }   // fetch now if stale
        SoundFX.shared.play(.drop, volume: 0.6)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        switch kind {
        case .rose: say("Rose is here. Tap her to talk.")
        case .table: say("The Holo Table is out. Drag or pinch it to spin it; tap a planet to see the lead.")
        case .pipeline, .calls, .money, .missions: say("\(kind.title) is up. Save the space in Spaces to keep it here.")
        }
    }

    /// A place anchor's node exists (placed now, or restored with a saved Space): build what it shows.
    func placeAdded(_ kind: PlaceKind, id: UUID, node: SCNNode) {
        guard placeNodes[id] == nil, let v = view else { return }
        placed[id] = kind
        let visual: SCNNode
        switch kind {
        case .table:
            visual = RoomNodes.table()
            if room.snap.at != nil { RoomNodes.fillTable(visual, room.snap) }
        case .rose:
            visual = RoomNodes.rose()
            rose.attach(visual.childNode(withName: "orbit.rose.body", recursively: false) ?? visual, view: v)
            RoomNodes.setRose(visual, mood: rose.mood)
        case .pipeline, .calls, .money, .missions:
            visual = RoomNodes.panel()
            if let img = RoomPanelArt.image(kind, room.snap) { RoomNodes.setPanel(visual, image: img) }
        }
        node.addChildNode(visual)
        placeNodes[id] = visual
        if kind == .table { turnTable() }
    }

    /// ARKit starts again on a saved map: what was out goes (the Space's own come back with its anchors).
    func clearPlaces() {
        for n in placeNodes.values { n.removeFromParentNode() }
        placeNodes.removeAll()
        placed.removeAll()
        placing = nil
        tableGrab = nil
        tableSpin = 0
        rose.detach()
    }

    /// A tap while placing puts the thing down. Otherwise a tap on Rose talks to her, near a planet names the lead,
    /// and on a panel or the table fetches fresh numbers. False: not ours (the tap drops a pin as before).
    func placeTap(_ p: CGPoint) -> Bool {
        guard let v = view else { return false }
        if let kind = placing {
            if let hit = raycast(screen: p) {
                place(kind, at: hit)
            } else {
                say("No surface there yet. Sweep the phone slowly over it first.")
                SoundFX.shared.play(.error, volume: 0.35)
            }
            return true
        }
        guard !placed.isEmpty, !searchingForSpace else { return false }
        if let name = nearestPlanet(toScreen: p, radius: 34) {
            let note: String = room.snap.notes[name] ?? ""
            say(note.isEmpty ? name : name + ": " + note)
            SoundFX.shared.play(.tick, volume: 0.5)
            return true
        }
        let hits: [SCNHitTestResult] = v.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
        for h in hits {
            guard let root = Self.placeRoot(h.node) else { continue }
            if root.name == "orbit.place.rose" {
                rose.tap()
                return true
            }
            lastRoomFetch = 0
            say("Getting fresh numbers from Rose's PC…")
            SoundFX.shared.play(.tick, volume: 0.5)
            return true
        }
        return false
    }

    /// The visual a SceneKit node belongs to (a panel, the table or Rose), if any.
    static func placeRoot(_ node: SCNNode) -> SCNNode? {
        var n: SCNNode? = node
        while let c = n {
            if let name = c.name, name.hasPrefix("orbit.place.") { return c }
            n = c.parent
        }
        return nil
    }

    /// The lead whose planet is nearest a screen point (within `radius` points), when the Holo Table is out.
    func nearestPlanet(toScreen p: CGPoint, radius: CGFloat) -> String? {
        guard let v = view, let id = placed.first(where: { $0.value == .table })?.key,
              let visual = placeNodes[id] else { return nil }
        let prefix = "orbit.planet|"
        var best: (name: String, d: CGFloat)? = nil
        visual.enumerateChildNodes { n, _ in
            guard let name = n.name, name.hasPrefix(prefix) else { return }
            let w: simd_float3 = n.presentation.simdWorldPosition
            let s: SCNVector3 = v.projectPoint(SCNVector3(w.x, w.y, w.z))
            guard s.z > 0, s.z < 1 else { return }
            let d: CGFloat = hypot(CGFloat(s.x) - p.x, CGFloat(s.y) - p.y)
            if d <= radius, best == nil || d < best!.d { best = (String(name.dropFirst(prefix.count)), d) }
        }
        return best?.name
    }

    /// With the HUD (4 times a second): fetch what the panels and the table show, once a minute while any is out.
    func roomTick(_ now: CFTimeInterval) {
        guard placed.values.contains(where: { $0 != .rose }), now - lastRoomFetch >= 60 else { return }
        lastRoomFetch = now
        room.refresh()
    }

    /// New numbers from Rose's PC: redraw the panels and refill the table.
    func roomChanged(_ s: RoomSnapshot) {
        for (id, kind) in placed {
            guard let visual = placeNodes[id] else { continue }
            switch kind {
            case .table: RoomNodes.fillTable(visual, s)
            case .rose: break
            case .pipeline, .calls, .money, .missions:
                if let img = RoomPanelArt.image(kind, s) { RoomNodes.setPanel(visual, image: img) }
            }
        }
    }

    func roseChanged(_ m: RoseSpot.Mood, _ w: String?) {
        if m != roseMood {
            roseMood = m
            if let id = placed.first(where: { $0.value == .rose })?.key, let visual = placeNodes[id] {
                RoomNodes.setRose(visual, mood: m)
            }
        }
        if w != roseWords { roseWords = w }
    }

    func dismissRose() {
        rose.dismiss()
    }

    /// Per frame: the table coasting after a flick, Rose's ears, and where her voice is heard from.
    func placeStep(_ frame: ARFrame) {
        let ts: Double = frame.timestamp
        let dt = Float(min(0.1, max(0, ts - lastPlaceStep)))
        lastPlaceStep = ts
        if tableGrab == nil, tableSpin != 0, dt > 0 {
            tableAngle += tableSpin * dt
            tableSpin = TableLayout.coast(tableSpin, dt: dt)
            turnTable()
        }
        guard rose.present else { return }
        rose.poll()
        updateListener(frame)
    }

    /// Rose's voice is heard from the phone; with AirPods head tracking, from your head, turned as it turns.
    func updateListener(_ frame: ARFrame) {
        guard let v = view else { return }
        guard rose.mood == .speaking, let h = rose.headHeading else {
            if let pov = v.pointOfView, v.audioListener !== pov { v.audioListener = pov }
            return
        }
        if rose.headRef == nil, let y = ListenerMath.yaw(frame.camera.transform) { rose.headRef = (h, y) }
        guard let ref = rose.headRef else { return }
        let yaw: Float = ListenerMath.headYaw(cameraYawAtStart: ref.yaw, headingAtStart: ref.heading, heading: h)
        listenerNode.simdPosition = Self.translation(frame.camera.transform)
        listenerNode.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        if v.audioListener !== listenerNode { v.audioListener = listenerNode }
    }

    // MARK: spinning the Holo Table (a finger, or a pinching hand, drags it round; a flick keeps it turning)

    /// The table's anchor transform and its turning part, when it's out and the room is recognised.
    func tableParts() -> (frame: simd_float4x4, spin: SCNNode)? {
        guard !searchingForSpace, let id = placed.first(where: { $0.value == .table })?.key, let a = anchor(id),
              let spin = placeNodes[id]?.childNode(withName: "orbit.table.spin", recursively: false) else { return nil }
        return (a.transform, spin)
    }

    func turnTable() {
        guard let id = placed.first(where: { $0.value == .table })?.key,
              let spin = placeNodes[id]?.childNode(withName: "orbit.table.spin", recursively: false) else { return }
        spin.simdOrientation = simd_quatf(angle: tableAngle, axis: SIMD3<Float>(0, 1, 0))
    }

    /// Where a ray meets the table's planet level, as an angle round its centre; nil off the table.
    func angleOnTable(origin: simd_float3, direction: simd_float3, frame m: simd_float4x4) -> Float? {
        let inv: simd_float4x4 = m.inverse
        let o4: SIMD4<Float> = inv * SIMD4<Float>(origin, 1)
        let d4: SIMD4<Float> = inv * SIMD4<Float>(direction, 0)
        guard let hit = TableLayout.hitLevel(origin: SIMD3<Float>(o4.x, o4.y, o4.z),
                                             direction: SIMD3<Float>(d4.x, d4.y, d4.z), y: TableLayout.planetHeight),
              simd_length(SIMD2<Float>(hit.x, hit.z)) <= TableLayout.rimRadius + 0.06 else { return nil }
        return TableLayout.angle(hit)
    }

    func tableGrabBegin(_ source: SpatialTableGrab.Source, origin: simd_float3, direction: simd_float3) -> Bool {
        guard tableGrab == nil, placing == nil, let t = tableParts(),
              let a = angleOnTable(origin: origin, direction: direction, frame: t.frame) else { return false }
        tableGrab = SpatialTableGrab(source: source, lastAngle: a, lastT: CACurrentMediaTime(), velocity: 0)
        tableSpin = 0
        SoundFX.shared.play(.grab, volume: 0.45)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }

    func tableGrabMove(origin: simd_float3, direction: simd_float3) {
        guard var g = tableGrab, let t = tableParts(),
              let a = angleOnTable(origin: origin, direction: direction, frame: t.frame) else { return }
        let now: CFTimeInterval = CACurrentMediaTime()
        let d: Float = TableLayout.turn(from: g.lastAngle, to: a)
        tableAngle += d
        let dt = Float(now - g.lastT)
        if dt > 0.001 { g.velocity = 0.5 * g.velocity + 0.5 * d / dt }
        g.lastAngle = a
        g.lastT = now
        tableGrab = g
        t.spin.simdOrientation = simd_quatf(angle: tableAngle, axis: SIMD3<Float>(0, 1, 0))
    }

    func tableGrabEnd() {
        guard let g = tableGrab else { return }
        tableGrab = nil
        let fresh: Bool = CACurrentMediaTime() - g.lastT < 0.12          // still moving when let go: a flick
        tableSpin = fresh && abs(g.velocity) > 0.4 ? max(-6, min(6, g.velocity)) : 0
        SoundFX.shared.play(.drop, volume: 0.35)
    }

    /// Touch: drag across the Holo Table to spin it (a pin under the finger still wins). True: handled here.
    func tablePan(_ state: UIGestureRecognizer.State, at p: CGPoint) -> Bool {
        switch state {
        case .began:
            guard grab == nil, nearestPin(toScreen: p, radius: 56) == nil, let r = screenRay(p) else { return false }
            return tableGrabBegin(.touch, origin: r.origin, direction: r.direction)
        case .changed:
            guard let g = tableGrab, g.source == .touch else { return false }
            if let r = screenRay(p) { tableGrabMove(origin: r.origin, direction: r.direction) }
            return true
        case .ended, .cancelled, .failed:
            guard let g = tableGrab, g.source == .touch else { return false }
            tableGrabEnd()
            return true
        default:
            return false
        }
    }

    func screenRay(_ p: CGPoint) -> (origin: simd_float3, direction: simd_float3)? {
        guard let v = view else { return nil }
        let a: SCNVector3 = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0))
        let b: SCNVector3 = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
        let o = simd_float3(a.x, a.y, a.z)
        let dir: simd_float3 = simd_float3(b.x, b.y, b.z) - o
        guard simd_length(dir) > 1e-6 else { return nil }
        return (o, simd_normalize(dir))
    }

    /// A pinch on the Holo Table grabs it to spin (a pin near the pinch still wins: the caller checks pins first).
    func holoPinchBegan(_ p: SIMD2<Float>, from key: Handedness, camera: PinholeCamera) -> Bool {
        let r = camera.ray(pixel: p)
        return tableGrabBegin(.hand(key), origin: r.origin, direction: r.direction)
    }

    func holoPinchMoved(_ p: SIMD2<Float>, from key: Handedness, camera: PinholeCamera) {
        guard let g = tableGrab, g.source == .hand(key) else { return }
        let r = camera.ray(pixel: p)
        tableGrabMove(origin: r.origin, direction: r.direction)
    }

    func holoPinchEnded(_ key: Handedness) -> Bool {
        guard let g = tableGrab, g.source == .hand(key) else { return false }
        tableGrabEnd()
        return true
    }
}

// MARK: - Spatial Controls (a radial menu floating beside a locked object; point to hover, pinch to act,
// pinch-hold + wrist roll to dial a zone radius; every control also works by touch)

struct SpatialMenuState {
    let lockID: UUID
    let items: [SpatialControlItem] = SpatialControlItem.allCases
    var nodes: [SCNNode]
    var positions: [SIMD3<Float>]
    var hover: Int? = nil
    var touched: CFTimeInterval
}

struct SpatialDialState {
    let lockID: UUID
    let key: Handedness
    var dial: RollDial
}

extension SpatialRig {
    // MARK: open / close

    func openMenu(_ lockID: UUID) {
        closeMenu()
        guard let l = locks.first(where: { $0.id == lockID }), let frame = view?.session.currentFrame else { return }
        let nodes: [SCNNode] = SpatialControlItem.allCases.map { item in
            let n: SCNNode = SpatialNodes.label(menuTitle(item, lockID: lockID), dim: true)
            n.renderingOrder = 90
            n.scale = SCNVector3(0.001, 0.001, 0.001)
            scene.rootNode.addChildNode(n)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.22
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            n.scale = SCNVector3(1, 1, 1)
            SCNTransaction.commit()
            return n
        }
        menu = SpatialMenuState(lockID: lockID, nodes: nodes, positions: [], touched: CACurrentMediaTime())
        layoutMenu(around: l.estimate(at: frame.timestamp)?.value ?? l.filter.position, frame: frame)
        SoundFX.shared.play(.palette, volume: 0.5)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func closeMenu() {
        guard let m = menu else { return }
        for n in m.nodes { n.removeFromParentNode() }
        menu = nil
    }

    private func menuTitle(_ item: SpatialControlItem, lockID: UUID) -> String {
        switch item {
        case .zone:
            if let r = zones[lockID] { return String(format: "ZONE %.0f cm", r * 100) }
            return "ZONE"
        case .trail:
            return trailsHidden.contains(lockID) ? "TRAIL OFF" : "TRAIL ON"
        default:
            return item.title.uppercased()
        }
    }

    private func layoutMenu(around center: SIMD3<Float>, frame: ARFrame) {
        guard var m = menu else { return }
        let c: simd_float4x4 = frame.camera.transform
        var right = SIMD3<Float>(c.columns.0.x, 0, c.columns.0.z)
        right = simd_length(right) > 1e-4 ? simd_normalize(right) : SIMD3<Float>(1, 0, 0)
        let ps: [SIMD3<Float>] = RadialLayout.positions(count: m.items.count, center: center, right: right,
                                                        up: SIMD3<Float>(0, 1, 0))
        for (i, n) in m.nodes.enumerated() where i < ps.count { n.simdPosition = ps[i] }
        m.positions = ps
        menu = m
    }

    // MARK: hand input

    /// Returns true when the pinch was consumed by the menu (or opened it).
    func menuPinchBegan(_ p: SIMD2<Float>, from key: Handedness, camera: PinholeCamera) -> Bool {
        if let m = menu {
            if let i = RadialLayout.hover(pixel: p, items: m.positions, camera: camera, radius: 110) {
                activate(m.items[i], lockID: m.lockID, key: key)
            } else {
                closeMenu()
            }
            return true
        }
        // Pinch on a lock: open its controls.
        let t: Double = lastARTimestamp
        var best: (UUID, Float)? = nil
        for l in locks where l.state != .lost {
            guard let e = l.estimate(at: t), let proj = camera.project(e.value) else { continue }
            let d: Float = simd_distance(proj.pixel, p)
            if d <= 150, best == nil || d < best!.1 { best = (l.id, d) }
        }
        guard let hit = best else { return false }
        openMenu(hit.0)
        return true
    }

    func menuHover(_ pixel: SIMD2<Float>?, camera: PinholeCamera) {
        guard var m = menu else { return }
        if CACurrentMediaTime() - m.touched > 8, dial == nil {
            closeMenu()
            return
        }
        let h: Int? = pixel.flatMap { RadialLayout.hover(pixel: $0, items: m.positions, camera: camera, radius: 110) }
        guard h != m.hover else { return }
        m.hover = h
        m.touched = CACurrentMediaTime()
        menu = m
        for (i, n) in m.nodes.enumerated() {
            SpatialNodes.setLabelNode(n, text: menuTitle(m.items[i], lockID: m.lockID), dim: i != h)
            n.scale = i == h ? SCNVector3(1.22, 1.22, 1.22) : SCNVector3(1, 1, 1)
        }
        if h != nil { UISelectionFeedbackGenerator().selectionChanged() }
    }

    func dialMoved(_ key: Handedness, roll: Float) {
        guard var d = dial, d.key == key else { return }
        if d.dial.update(roll: roll) {
            UISelectionFeedbackGenerator().selectionChanged()
            SoundFX.shared.play(.tick, volume: 0.35)
        }
        dial = d
        zones[d.lockID] = d.dial.value
        refreshZoneNode(d.lockID)
        if let m = menu, let i = m.items.firstIndex(of: .zone) {
            SpatialNodes.setLabelNode(m.nodes[i], text: menuTitle(.zone, lockID: d.lockID), dim: false)
        }
    }

    /// Returns true if this pinch end belonged to a dial.
    func dialEnded(_ key: Handedness) -> Bool {
        guard let d = dial, d.key == key else { return false }
        dial = nil
        closeMenu()
        say(String(format: "Zone set: %.0f cm around %@.", d.dial.value * 100,
                   locks.first(where: { $0.id == d.lockID })?.name ?? "the lock"))
        SoundFX.shared.play(.done, volume: 0.5)
        return true
    }

    func dialCancelled(_ key: Handedness) {
        guard let d = dial, d.key == key else { return }
        dial = nil
    }

    // MARK: touch input

    /// Taps: a menu item, else a lock (opens its menu). Returns true if consumed.
    func menuTap(_ p: CGPoint) -> Bool {
        guard let v = view else { return false }
        if let m = menu {
            for (i, pos) in m.positions.enumerated() {
                let s: SCNVector3 = v.projectPoint(SCNVector3(pos.x, pos.y, pos.z))
                if s.z > 0, s.z < 1, hypot(CGFloat(s.x) - p.x, CGFloat(s.y) - p.y) < 40 {
                    activate(m.items[i], lockID: m.lockID, key: nil)
                    return true
                }
            }
            closeMenu()
            return true
        }
        let t: Double = lastARTimestamp
        for l in locks where l.state != .lost {
            guard let e = l.estimate(at: t) else { continue }
            let s: SCNVector3 = v.projectPoint(SCNVector3(e.value.x, e.value.y, e.value.z))
            if s.z > 0, s.z < 1, hypot(CGFloat(s.x) - p.x, CGFloat(s.y) - p.y) < 56 {
                openMenu(l.id)
                return true
            }
        }
        return false
    }

    // MARK: actions

    private func activate(_ item: SpatialControlItem, lockID: UUID, key: Handedness?) {
        guard let i = locks.firstIndex(where: { $0.id == lockID }) else {
            closeMenu()
            return
        }
        if var m = menu {
            m.touched = CACurrentMediaTime()
            menu = m
        }
        switch item {
        case .pin:
            var m = matrix_identity_float4x4
            let p: SIMD3<Float> = locks[i].filter.position
            m.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
            addPin(m, provenance: .arkitTracked)
            closeMenu()
        case .trail:
            if trailsHidden.contains(lockID) { trailsHidden.remove(lockID) } else { trailsHidden.insert(lockID) }
            trailNodes[lockID]?.isHidden = trailsHidden.contains(lockID)
            Haptics.select()
            closeMenu()
        case .zone:
            if let key {
                // Pinch-hold on ZONE and turn the wrist: the radius follows, in 5 cm detents.
                dial = SpatialDialState(lockID: lockID, key: key,
                                        dial: RollDial(value: zones[lockID] ?? 0.30, min: 0.10, max: 1.0,
                                                       perDegree: 0.006, detent: 0.05))
                zones[lockID] = zones[lockID] ?? 0.30
                refreshZoneNode(lockID)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                say("Hold the pinch and turn your wrist to size the zone.")
            } else {
                // Touch: toggle a 30 cm zone.
                if zones[lockID] != nil {
                    zones[lockID] = nil
                    zoneNodes[lockID]?.removeFromParentNode()
                    zoneNodes[lockID] = nil
                    zoneInside[lockID] = nil
                } else {
                    zones[lockID] = 0.30
                    refreshZoneNode(lockID)
                }
                Haptics.select()
                closeMenu()
            }
        case .release:
            let name: String = locks[i].name
            lockVision.remove(id: lockID)
            lockNodes[lockID]?.removeFromParentNode()
            trailNodes[lockID]?.removeFromParentNode()
            zoneNodes[lockID]?.removeFromParentNode()
            lockNodes[lockID] = nil
            trailNodes[lockID] = nil
            zoneNodes[lockID] = nil
            zones[lockID] = nil
            zoneInside[lockID] = nil
            lockLabel[lockID] = nil
            locks.remove(at: i)
            lockCount = locks.count
            closeMenu()
            say("\(name) released.")
            SoundFX.shared.play(.click, volume: 0.5)
        }
    }

    // MARK: zones

    private func refreshZoneNode(_ lockID: UUID) {
        guard let r = zones[lockID], let l = locks.first(where: { $0.id == lockID }) else { return }
        let node: SCNNode
        if let existing = zoneNodes[lockID] {
            node = existing
        } else {
            node = SpatialNodes.zone()
            scene.rootNode.addChildNode(node)
            zoneNodes[lockID] = node
        }
        node.simdPosition = l.filter.position
        SpatialNodes.sizeZone(node, radius: r, active: !(zoneInside[lockID] ?? []).isEmpty)
    }

    /// Runs after each lock pass: menus follow their lock, zones follow and check who's inside.
    func updateMenuAndZones(_ t: Double) {
        if let m = menu, let l = locks.first(where: { $0.id == m.lockID }), let frame = view?.session.currentFrame {
            layoutMenu(around: l.estimate(at: t)?.value ?? l.filter.position, frame: frame)
        } else if menu != nil {
            closeMenu()
        }
        for (id, r) in zones {
            guard let l = locks.first(where: { $0.id == id }) else { continue }
            let others: [(String, SIMD3<Float>)] = locks.filter { $0.id != id && $0.state.isObserved }
                .map { ($0.name, $0.filter.position) }
            let hands: [(String, SIMD3<Float>)] = handPoints.map { ($0.key.rawValue + " hand", $0.value) }
            let inside = Set(ZoneCheck.members(center: l.filter.position, radius: r, locks: others, hands: hands).map { $0.id })
            let before: Set<String> = zoneInside[id] ?? []
            let entered: Set<String> = inside.subtracting(before)
            zoneInside[id] = inside
            if let who = entered.first {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                SoundFX.shared.play(.detect, volume: 0.4)
                let est: String = who.hasSuffix("hand") ? " (est.)" : ""
                say("\(who)\(est) entered \(l.name)'s zone.")
            }
            refreshZoneNode(id)
        }
    }
}

// MARK: - Computational depth (M5): Depth Anything V2 on the Neural Engine, fitted to ARKit's metric points every
// pass, cross-validated, benchmarked live against ARKit plane hits. Where ARKit has no surface, a usable fit lets
// pins, the cursor and locks land on anything, labelled model-estimated.

struct SpatialDepthState {
    var busy = false
    var lastStart: Double = 0
    var map: DepthMap? = nil
    var fit: DepthFit? = nil
    var camera: PinholeCamera? = nil
    var at: Double = 0
    var trial = OrientationTrial()
    var bench = DepthBenchmark()
    var latency = LatencyMeter()
    var handModel: Float? = nil
    var failures = 0
}

extension SpatialRig {
    func startDepthPass(_ frame: ARFrame, camera: PinholeCamera) {
        guard depthEngine.available != false else { return }
        depth.busy = true
        depth.lastStart = frame.timestamp
        let points: [simd_float3] = frame.rawFeaturePoints?.points ?? []
        let o: DepthOrientation = depth.trial.next
        let t: Double = frame.timestamp
        depthEngine.estimate(frame.capturedImage, orientation: o) { [weak self] map, ok, seconds in
            MainActor.assumeIsolated {
                self?.handleDepth(map, ok: ok, seconds: seconds, camera: camera, points: points, orientation: o, t: t)
            }
        }
    }

    private func handleDepth(_ map: DepthMap?, ok: Bool, seconds: Double, camera: PinholeCamera,
                             points: [simd_float3], orientation: DepthOrientation, t: Double) {
        depth.busy = false
        guard running else { return }
        guard ok else { return }
        guard let map else {
            depth.failures += 1
            return
        }
        depth.latency.add(seconds: seconds)

        // Every ARKit feature point in view is a metric ground-truth sample for the network's relative map.
        var corr: [DepthCorrespondence] = []
        corr.reserveCapacity(points.count)
        for p in points {
            guard let proj = camera.project(p), camera.contains(proj.pixel, margin: 4),
                  let v = map.sample(rawPixel: proj.pixel, imageSize: camera.imageSize) else { continue }
            corr.append(DepthCorrespondence(value: v, depth: proj.depth))
        }
        let fit: DepthFit? = DepthFitter.best(corr)
        if let fit { depth.trial.record(orientation, error: fit.heldOutError) }
        // While the orientation trial runs, both feed it; once chosen, only the winner feeds the world.
        if let chosen = depth.trial.chosen, chosen != orientation { return }

        depth.map = map
        depth.fit = fit
        depth.camera = camera
        depth.at = t
        guard let fit, fit.usable else {
            depth.handModel = nil
            depthNode.isHidden = true
            return
        }
        benchmarkDepth(map: map, fit: fit, camera: camera)
        sampleHandDepth(map: map, fit: fit, camera: camera)
        if depthOn { drawDepth(map: map, fit: fit, camera: camera) }
        depthNode.isHidden = !depthOn
    }

    /// Compares the fitted depth with ARKit's own plane hits at five image points: the benchmark never stops.
    private func benchmarkDepth(map: DepthMap, fit: DepthFit, camera: PinholeCamera) {
        guard let v = view else { return }
        let w: Float = camera.imageSize.x
        let h: Float = camera.imageSize.y
        let probes: [SIMD2<Float>] = [SIMD2(0.5, 0.5), SIMD2(0.3, 0.3), SIMD2(0.7, 0.3), SIMD2(0.3, 0.7), SIMD2(0.7, 0.7)]
            .map { SIMD2<Float>($0.x * w, $0.y * h) }
        for px in probes {
            let r = camera.ray(pixel: px)
            let q = ARRaycastQuery(origin: r.origin, direction: r.direction, allowing: .existingPlaneGeometry,
                                   alignment: .any)
            guard let hit = v.session.raycast(q).first,
                  let ref = camera.project(Self.translation(hit.worldTransform)),
                  let value = map.sample(rawPixel: px, imageSize: camera.imageSize),
                  let est = fit.depth(value) else { continue }
            depth.bench.add(estimated: est, reference: ref.depth)
        }
    }

    /// The network's distance to the wrist, next to the palm-size prior, so the two can be compared on the phone.
    private func sampleHandDepth(map: DepthMap, fit: DepthFit, camera: PinholeCamera) {
        depth.handModel = nil
        for key in [Handedness.right, .left, .unknown] {
            guard let tr = tracks[key], !tr.node.isHidden, let s = tr.smoothed,
                  let wrist = s.points[.wrist], let mid = s.points[.middleMCP] else { continue }
            let palm: SIMD2<Float> = (wrist + mid) / 2
            if let v = map.sample(rawPixel: palm, imageSize: camera.imageSize), let z = fit.depth(v) {
                depth.handModel = z
            }
            return
        }
    }

    private func drawDepth(map: DepthMap, fit: DepthFit, camera: PinholeCamera) {
        let cols = 56
        let rows = 42
        var pts: [simd_float3] = []
        var dist: [Float] = []
        pts.reserveCapacity(cols * rows)
        dist.reserveCapacity(cols * rows)
        for j in 0..<rows {
            for i in 0..<cols {
                let px = SIMD2<Float>((Float(i) + 0.5) / Float(cols) * camera.imageSize.x,
                                      (Float(j) + 0.5) / Float(rows) * camera.imageSize.y)
                guard let v = map.sample(rawPixel: px, imageSize: camera.imageSize), let z = fit.depth(v),
                      z < 4.5 else { continue }
                pts.append(camera.worldPoint(pixel: px, depth: z))
                dist.append(z)
            }
        }
        depthNode.geometry = pts.isEmpty ? nil : SpatialNodes.depthCloud(pts, distances: dist)
    }

    /// Where a ray meets the fitted depth surface. Only with a usable, fresh fit; always model-estimated.
    func depthHit(origin: simd_float3, direction: simd_float3) -> (transform: simd_float4x4, provenance: Provenance)? {
        guard let map = depth.map, let fit = depth.fit, fit.usable, let cam = depth.camera,
              lastARTimestamp - depth.at < 1.0,
              let p = DepthRay.intersect(origin: origin, direction: direction, camera: cam, map: map, fit: fit)
        else { return nil }
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
        return (m, .modelEstimated)
    }

    func toggleDepth() {
        depthOn.toggle()
        depthNode.isHidden = !depthOn
        if !depthOn { depthNode.geometry = nil }
        Haptics.select()
        if depthOn {
            if depthEngine.available == false {
                say("The depth model didn't load on this build.")
            } else if load.depthInterval == nil {
                say("Depth is paused while the phone is hot.")
            } else if !(depth.fit?.usable ?? false) {
                say("Depth appears once ORBIT has enough tracked points to calibrate it. Sweep slowly.")
            }
        }
    }

    func depthSummary() -> (String, Bool) {
        if depthEngine.available == false { return ("model unavailable", false) }
        if load.depthInterval == nil { return ("paused (hot)", false) }
        guard depth.latency.samples > 0 else { return ("loading model…", false) }
        let ms: String = depth.latency.label
        guard let fit = depth.fit else { return ("\(ms) · calibrating (need 16 pts)", false) }
        var parts: [String] = [ms, String(format: "fit %.0f%% (%d pts)", fit.heldOutError * 100, fit.count)]
        if let b = depth.bench.median {
            parts.append(String(format: "vs planes %.0f%%", b * 100))
        }
        if depth.trial.chosen == nil { parts.append(depth.trial.summary()) }
        if !fit.usable { parts.append("not trusted") }
        return (parts.joined(separator: " · "), fit.usable)
    }
}

// MARK: - Two-hand spread: pinch with both hands (held 0.3 s) and pull apart / push together to size a zone.

extension SpatialRig {
    func handleTwoHands(t: Double, camera: PinholeCamera) {
        let a: SIMD2<Float>? = tracks[.right].flatMap { $0.engine.pinching ? $0.engine.pinchPoint : nil }
        let b: SIMD2<Float>? = (tracks[.left] ?? tracks[.unknown]).flatMap { $0.engine.pinching ? $0.engine.pinchPoint : nil }
        let lost: Bool = (tracks[.right]?.node.isHidden ?? true) && twoHand.active
        let events: [TwoHandEvent] = lost ? twoHand.cancel() : twoHand.update(a, b, t: t)
        for e in events {
            switch e {
            case .began:
                pendingPinch.removeAll()                       // releasing a two-hand pinch never drops pins
                guard let target = twoHandTarget(a: a, b: b, camera: camera) else {
                    say("Two-hand spread sizes a zone. Make one first: pinch a lock, then ZONE.")
                    continue
                }
                twoHandZone = (target, zones[target] ?? 0.3)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .changed(let scale, _):
                guard let z = twoHandZone else { continue }
                let r: Float = (min(1.5, max(0.1, z.base * scale)) * 20).rounded() / 20      // 5 cm steps
                if r != zones[z.id] {
                    zones[z.id] = r
                    UISelectionFeedbackGenerator().selectionChanged()
                    refreshZoneNode(z.id)
                }
            case .ended:
                if let z = twoHandZone, let r = zones[z.id] {
                    say(String(format: "Zone set: %.0f cm.", r * 100))
                }
                twoHandZone = nil
            case .cancelled:
                if let z = twoHandZone {
                    zones[z.id] = z.base
                    refreshZoneNode(z.id)
                }
                twoHandZone = nil
            }
        }
    }

    /// The zone to size: the open menu's lock, else the zone whose lock is nearest the point between the pinches.
    private func twoHandTarget(a: SIMD2<Float>?, b: SIMD2<Float>?, camera: PinholeCamera) -> UUID? {
        if let m = menu, zones[m.lockID] != nil { return m.lockID }
        guard let a, let b else { return nil }
        let mid: SIMD2<Float> = (a + b) / 2
        var best: (UUID, Float)? = nil
        for (id, _) in zones {
            guard let l = locks.first(where: { $0.id == id }), let p = camera.project(l.filter.position) else { continue }
            let d: Float = simd_distance(p.pixel, mid)
            if best == nil || d < best!.1 { best = (id, d) }
        }
        return best?.0
    }
}
