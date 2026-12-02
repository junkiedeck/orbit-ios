import ARKit
import SceneKit
import SwiftUI
import UIKit
import simd

// ORBIT LENS: Measure. ARKit world tracking (its own camera) with Apple's coaching overlay. A raycast from the
// screen centre every frame snaps a reticle onto the nearest surface; "+" drops a point, a second "+" completes a
// glowing segment with a floating label (cm + inches). Several segments, Undo, Clear. Without LiDAR these are
// estimates, and the HUD says so. Tracking state is shown honestly.

struct LensMeasureTool: View {
    let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    @StateObject private var rig = LensMeasureRig()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if LensMeasureRig.supported {
                LensMeasureStage(rig: rig)
                    .ignoresSafeArea()
                LensMeasureReticle(snapped: rig.snapped, armed: rig.hasPending)
                    .allowsHitTesting(false)
            } else {
                LensChromeStatus(icon: "ruler", title: "AR unavailable",
                                 message: "Measuring needs ARKit world tracking, which this device doesn't support.",
                                 tint: .holoMagenta)
            }

            VStack(spacing: 0) {
                LensChromeBar(title: "Measure", hint: rig.trackingText,
                              badge: rig.trackingOK ? "Tracking" : "Limited",
                              badgeTint: rig.trackingOK ? Color.holoBlue : Color.holoMagenta,
                              onClose: close)
                Spacer(minLength: 0)
                readout
                controls
            }
        }
        .lensToolToast($rig.toast)
        .onAppear { rig.resume() }
        .onDisappear { rig.pause() }
    }

    // MARK: HUD

    private var readout: some View {
        VStack(spacing: 6) {
            if let live = rig.live {
                HoloLabel("Live", tint: .holoLilac)
                Text(live)
                    .font(.system(size: 30, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Holo.title)
                    .holoGlow(.holoViolet, radius: 8)
            } else if let last = rig.segments.last {
                HoloLabel(rig.segments.count > 1 ? "Segment \(rig.segments.count)" : "Segment", tint: .holoLilac)
                Text(last.label)
                    .font(.system(size: 30, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Holo.title)
                    .holoGlow(.holoViolet, radius: 8)
            } else {
                Text(rig.snapped ? "Aim at the start and tap +" : "Find a surface: the reticle locks on")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
            }
            HoloLabel("Estimate ±1-2 cm (no LiDAR)", tint: .holoIce)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .holoGlass(22, tint: .holoBlue, blur: false)
        .padding(.bottom, 10)
    }

    private var controls: some View {
        HStack(alignment: .center, spacing: 30) {
            HoloOrbButton(icon: "arrow.uturn.backward", label: "Undo", tint: .holoBlue) { rig.undo() }
            HoloOrbButton(icon: "plus", label: rig.hasPending ? "End point" : "Start point",
                          tint: .holoViolet, size: 74, active: rig.snapped) { rig.drop() }
            HoloOrbButton(icon: "trash", label: "Clear", tint: .holoBlue) { rig.clear() }
        }
        .padding(.bottom, 18)
    }

    private func close() {
        rig.pause()
        onClose()
    }
}

// MARK: - Centre reticle (SwiftUI; the 3D ring sits on the surface itself)

private struct LensMeasureReticle: View {
    let snapped: Bool
    let armed: Bool

    var body: some View {
        let tint: Color = snapped ? (armed ? Color.holoMagenta : Color.holoViolet) : Color.white.opacity(0.6)
        ZStack {
            Circle()
                .strokeBorder(tint, style: StrokeStyle(lineWidth: 1.6, dash: snapped ? [] : [4, 5]))
                .frame(width: 44, height: 44)
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
            Rectangle().fill(tint.opacity(0.8)).frame(width: 1, height: 12).offset(y: -30)
            Rectangle().fill(tint.opacity(0.8)).frame(width: 1, height: 12).offset(y: 30)
            Rectangle().fill(tint.opacity(0.8)).frame(width: 12, height: 1).offset(x: -30)
            Rectangle().fill(tint.opacity(0.8)).frame(width: 12, height: 1).offset(x: 30)
        }
        .shadow(color: snapped ? Color.holoViolet.opacity(0.9) : Color.clear, radius: 8)
        .scaleEffect(snapped ? 1.0 : 0.9)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: snapped)
    }
}

// MARK: - The AR view

private struct LensMeasureStage: UIViewRepresentable {
    let rig: LensMeasureRig

    func makeCoordinator() -> LensMeasureRig { rig }

    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.automaticallyUpdatesLighting = true
        v.rendersContinuously = true
        v.antialiasingMode = .multisampling4X
        let coach = ARCoachingOverlayView()
        coach.session = v.session
        coach.goal = .anyPlane
        coach.activatesAutomatically = true
        coach.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(coach)
        NSLayoutConstraint.activate([coach.topAnchor.constraint(equalTo: v.topAnchor),
                                     coach.bottomAnchor.constraint(equalTo: v.bottomAnchor),
                                     coach.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                                     coach.trailingAnchor.constraint(equalTo: v.trailingAnchor)])
        context.coordinator.attach(v)
        return v
    }

    func updateUIView(_ v: ARSCNView, context: Context) {}

    static func dismantleUIView(_ v: ARSCNView, coordinator: LensMeasureRig) {
        coordinator.pause()
        v.session.pause()
    }
}

/// One finished measurement.
struct LensMeasureSegment: Identifiable, Equatable {
    let id = UUID()
    let meters: Float

    var label: String { LensMeasureSegment.format(meters) }

    static func format(_ meters: Float) -> String {
        let cm: Double = Double(meters) * 100.0
        let inches: Double = Double(meters) * 39.3701
        return String(format: "%.1f cm  ·  %.1f in", cm, inches)
    }
}

// MARK: - The rig: session, per-frame raycast, points, lines, labels

@MainActor
final class LensMeasureRig: NSObject, ObservableObject {
    @Published private(set) var trackingText = "Starting AR... move the phone slowly."
    @Published private(set) var trackingOK = false
    @Published private(set) var snapped = false
    @Published private(set) var hasPending = false
    @Published private(set) var live: String? = nil
    @Published private(set) var segments: [LensMeasureSegment] = []
    @Published var toast: String? = nil

    static var supported: Bool { ARWorldTrackingConfiguration.isSupported }

    private weak var view: ARSCNView?
    private let scene = SCNScene()
    private var ticker: CADisplayLink?
    private var running = false
    private var reticle: SCNNode?
    private var rubber: SCNNode?
    private var hit: simd_float3?
    private var pendingPoint: simd_float3?
    private var pendingNode: SCNNode?
    private var segmentNodes: [[SCNNode]] = []

    private static let ice = UIColor(red: 0.80, green: 0.89, blue: 1.0, alpha: 1)
    private static let violet = UIColor(red: 0.56, green: 0.40, blue: 1.0, alpha: 1)
    private static let magenta = UIColor(red: 0.88, green: 0.38, blue: 1.0, alpha: 1)

    // MARK: lifecycle

    func attach(_ v: ARSCNView) {
        view = v
        v.scene = scene
        if reticle == nil {
            let r = Self.makeReticle()
            r.isHidden = true
            scene.rootNode.addChildNode(r)
            reticle = r
        }
        if rubber == nil {
            let band = Self.makeLine(color: Self.magenta)
            band.isHidden = true
            scene.rootNode.addChildNode(band)
            rubber = band
        }
        run()
    }

    func resume() {
        guard view != nil, !running else { return }
        run()
    }

    func pause() {
        ticker?.invalidate()
        ticker = nil
        if running { view?.session.pause() }
        running = false
    }

    private func run() {
        guard let v = view, Self.supported else { return }
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = [.horizontal, .vertical]
        v.session.run(cfg)
        running = true
        guard ticker == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        ticker = link
    }

    @objc func step(_ link: CADisplayLink) {
        guard running, let v = view else { return }
        if let frame = v.session.currentFrame {
            setTracking(frame.camera.trackingState)
        }
        let center = CGPoint(x: v.bounds.midX, y: v.bounds.midY)
        var found: simd_float4x4? = nil
        if v.bounds.width > 0, let query = v.raycastQuery(from: center, allowing: .estimatedPlane, alignment: .any) {
            let results: [ARRaycastResult] = v.session.raycast(query)
            found = results.first?.worldTransform
        }
        if let m = found {
            let p = simd_float3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            hit = p
            reticle?.simdTransform = m
            reticle?.isHidden = false
            if !snapped { snapped = true }
        } else {
            hit = nil
            reticle?.isHidden = true
            if snapped { snapped = false }
        }
        if let a = pendingPoint, let b = hit, let band = rubber {
            Self.place(band, from: a, to: b)
            band.isHidden = false
            let text: String = LensMeasureSegment.format(simd_distance(a, b))
            if live != text { live = text }
        } else {
            rubber?.isHidden = true
            if live != nil { live = nil }
        }
    }

    private func setTracking(_ state: ARCamera.TrackingState) {
        var text = ""
        var ok = false
        switch state {
        case .normal:
            ok = true
            text = snapped ? "Tracking. Line the reticle up and tap +." : "Tracking. Point at a floor, table or wall."
        case .notAvailable:
            text = "AR tracking isn't available right now."
        case .limited(let reason):
            switch reason {
            case .initializing:
                text = "Starting AR... move the phone slowly."
            case .excessiveMotion:
                text = "Too fast. Move the phone slowly."
            case .insufficientFeatures:
                text = "Too plain or too dark. Aim at something with detail."
            case .relocalizing:
                text = "Relocalizing... hold steady."
            @unknown default:
                text = "Tracking is limited. Move the phone slowly."
            }
        @unknown default:
            text = "Tracking is limited. Move the phone slowly."
        }
        if text != trackingText { trackingText = text }
        if ok != trackingOK { trackingOK = ok }
    }

    // MARK: actions

    func drop() {
        guard let p = hit else {
            SoundFX.shared.play(.error)
            toast = "No surface under the reticle yet. Move slowly over a textured surface."
            return
        }
        if let start = pendingPoint {
            let meters: Float = simd_distance(start, p)
            guard meters > 0.002 else {
                toast = "Move the reticle to the end point first."
                return
            }
            var nodes: [SCNNode] = []
            if let startDot = pendingNode { nodes.append(startDot) }
            let endDot = Self.makeDot(at: p)
            scene.rootNode.addChildNode(endDot)
            nodes.append(endDot)
            let line = Self.makeLine(color: Self.violet)
            Self.place(line, from: start, to: p)
            scene.rootNode.addChildNode(line)
            nodes.append(line)
            let tag = Self.makeLabel(LensMeasureSegment.format(meters))
            let mid: simd_float3 = (start + p) * 0.5
            tag.simdPosition = mid + simd_float3(0, 0.03, 0)
            scene.rootNode.addChildNode(tag)
            nodes.append(tag)
            segmentNodes.append(nodes)
            segments.append(LensMeasureSegment(meters: meters))
            pendingPoint = nil
            pendingNode = nil
            hasPending = false
            rubber?.isHidden = true
            live = nil
            Haptics.tap()
            SoundFX.shared.play(.done)
        } else {
            let dot = Self.makeDot(at: p)
            scene.rootNode.addChildNode(dot)
            pendingPoint = p
            pendingNode = dot
            hasPending = true
            SoundFX.shared.play(.lock)
        }
    }

    func undo() {
        if pendingPoint != nil {
            pendingNode?.removeFromParentNode()
            pendingNode = nil
            pendingPoint = nil
            hasPending = false
            rubber?.isHidden = true
            live = nil
            SoundFX.shared.play(.click)
            return
        }
        guard let last = segmentNodes.popLast() else { return }
        for n in last { n.removeFromParentNode() }
        if !segments.isEmpty { segments.removeLast() }
        SoundFX.shared.play(.click)
    }

    func clear() {
        pendingNode?.removeFromParentNode()
        pendingNode = nil
        pendingPoint = nil
        hasPending = false
        for group in segmentNodes {
            for n in group { n.removeFromParentNode() }
        }
        segmentNodes.removeAll()
        segments.removeAll()
        rubber?.isHidden = true
        live = nil
        SoundFX.shared.play(.click)
    }

    // MARK: nodes

    private static func glow(_ color: UIColor, alpha: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.emission.contents = color
        m.transparency = alpha
        m.isDoubleSided = true
        if alpha < 1 {
            m.blendMode = .add
            m.writesToDepthBuffer = false
        }
        return m
    }

    private static func makeDot(at p: simd_float3) -> SCNNode {
        let core = SCNSphere(radius: 0.004)
        core.firstMaterial = glow(ice, alpha: 1)
        let node = SCNNode(geometry: core)
        let halo = SCNSphere(radius: 0.009)
        halo.firstMaterial = glow(violet, alpha: 0.35)
        node.addChildNode(SCNNode(geometry: halo))
        node.simdPosition = p
        return node
    }

    /// A unit-height line (core + halo) that place(_:from:to:) stretches between two points.
    private static func makeLine(color: UIColor) -> SCNNode {
        let group = SCNNode()
        let core = SCNCylinder(radius: 0.0012, height: 1)
        core.firstMaterial = glow(ice, alpha: 1)
        let halo = SCNCylinder(radius: 0.0045, height: 1)
        halo.firstMaterial = glow(color, alpha: 0.4)
        group.addChildNode(SCNNode(geometry: core))
        group.addChildNode(SCNNode(geometry: halo))
        return group
    }

    private static func place(_ node: SCNNode, from a: simd_float3, to b: simd_float3) {
        let d: simd_float3 = b - a
        let length: Float = simd_length(d)
        node.simdPosition = (a + b) * 0.5
        node.simdScale = simd_float3(1, max(length, 0.0001), 1)
        if length > 0.0001 {
            node.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: d / length)
        }
    }

    private static func makeReticle() -> SCNNode {
        let ring = SCNTube(innerRadius: 0.012, outerRadius: 0.0145, height: 0.0006)
        ring.firstMaterial = glow(violet, alpha: 0.9)
        let node = SCNNode(geometry: ring)
        let dot = SCNCylinder(radius: 0.0025, height: 0.0006)
        dot.firstMaterial = glow(ice, alpha: 1)
        node.addChildNode(SCNNode(geometry: dot))
        return node
    }

    /// A glass pill with the distance, always facing the camera and drawn over everything.
    private static func makeLabel(_ text: String) -> SCNNode {
        let image: UIImage = labelImage(text)
        let height: CGFloat = 0.032
        let aspect: CGFloat = image.size.height > 0 ? image.size.width / image.size.height : 4
        let plane = SCNPlane(width: height * aspect, height: height)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.isDoubleSided = true
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        plane.firstMaterial = m
        let node = SCNNode(geometry: plane)
        node.renderingOrder = 50
        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all
        node.constraints = [billboard]
        return node
    }

    private static func labelImage(_ text: String) -> UIImage {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 40, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let textSize: CGSize = (text as NSString).size(withAttributes: attrs)
        let size = CGSize(width: ceil(textSize.width) + 56, height: ceil(textSize.height) + 28)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
            let pill = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
            UIColor(red: 0.035, green: 0.035, blue: 0.095, alpha: 0.85).setFill()
            pill.fill()
            UIColor(red: 0.77, green: 0.68, blue: 1.0, alpha: 0.95).setStroke()
            pill.lineWidth = 3
            pill.stroke()
            (text as NSString).draw(at: CGPoint(x: 28, y: 14), withAttributes: attrs)
        }
    }
}
