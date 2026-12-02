import ARKit
import AVKit
import ReplayKit
import SceneKit
import SwiftUI
import simd

// ORBIT 3.0 #26 Avatar + The Show. The front camera's face tracking (ARKit's blend shapes) drives a 3D character, so
// the user is on camera without showing a face: the camera picture is never shown or kept, only the face's shape.
// Takes are recorded on the phone (ReplayKit, with the mic) and sent to Rose's PC, which cuts them with the week's
// real screens and numbers into a vertical episode (jarvisx/orbit_show.py, a Studio job). Nothing is posted: the user
// watches the episode and posts it by hand.

/// The character: an orb-headed robot built in code, with an LED face that copies yours.
final class AvatarRig: NSObject, ObservableObject, ARSessionDelegate, SCNSceneRendererDelegate {
    static var supported: Bool { ARFaceTrackingConfiguration.isSupported }

    /// What the face is doing, already mirrored: x is the screen's left, y its right.
    struct Face {
        var blink = SIMD2<Float>(0, 0)
        var squint = SIMD2<Float>(0, 0)
        var wide = SIMD2<Float>(0, 0)
        var look = SIMD2<Float>(0, 0)         // where the eyes point, screen space, -1...1
        var browUp: Float = 0
        var browDown = SIMD2<Float>(0, 0)
        var browOuter = SIMD2<Float>(0, 0)
        var jaw: Float = 0
        var smile = SIMD2<Float>(0, 0)
        var frown = SIMD2<Float>(0, 0)
        var funnel: Float = 0
        var pucker: Float = 0
        var stretch: Float = 0
        var shift: Float = 0                  // the mouth moved left or right, screen space
        var close: Float = 0
        var puff: Float = 0
        var turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    }

    @Published private(set) var tracking = false
    @Published private(set) var problem: String?

    let scene = SCNScene()
    let cameraNode = SCNNode()
    private let accent: UIColor
    private let session = ARSession()
    private let head = SCNNode()
    private let torso = SCNNode()
    private var eyes: [SCNNode] = []          // screen-left, screen-right
    private var brows: [SCNNode] = []
    private var upper: [SCNNode] = []         // the mouth: two rows of lights
    private var lower: [SCNNode] = []
    private var cheeks: [SCNNode] = []
    private let tip = SCNNode()
    private let core = SCNNode()
    private let lock = NSLock()
    private var target = Face()               // written on the main queue by ARKit
    private var lastFace: TimeInterval = 0
    private var shown = Face()                // read and written on SceneKit's render thread only
    private var running = false

    private static let eyeAt: [SIMD2<Float>] = [SIMD2(-0.036, 0.022), SIMD2(0.036, 0.022)]
    private static let mouthAt = SIMD2<Float>(0, -0.04)
    private static let visorZ: Float = 0.065

    init(accent: UIColor) {
        self.accent = accent
        super.init()
        build()
    }

    // MARK: face tracking

    func start() {
        guard Self.supported, !running else { return }
        let config = ARFaceTrackingConfiguration()
        config.maximumNumberOfTrackedFaces = 1
        config.isLightEstimationEnabled = false
        session.delegate = self
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        running = true
    }

    func stop() {
        guard running else { return }
        session.pause()
        running = false
        if tracking { tracking = false }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard let anchor = anchors.compactMap({ $0 as? ARFaceAnchor }).first else { return }
        let view: simd_float4x4 = session.currentFrame?.camera.viewMatrix(for: .portrait) ?? matrix_identity_float4x4
        let face = Self.face(anchor, relative: simd_mul(view, anchor.transform))
        lock.lock()
        target = face
        lastFace = CACurrentMediaTime()
        lock.unlock()
        if tracking != anchor.isTracked { tracking = anchor.isTracked }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        problem = "Face tracking stopped: \(error.localizedDescription) If the camera is off for ORBIT, turn it on in Settings."
        running = false
        if tracking { tracking = false }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        if tracking { tracking = false }
    }

    /// ARKit's 52 blend shapes, mirrored like a mirror: your left eye blinks the eye on the screen's left, and when
    /// you turn your head to your left the character turns to the screen's left.
    private static func face(_ anchor: ARFaceAnchor, relative: simd_float4x4) -> Face {
        let s = anchor.blendShapes
        func v(_ key: ARFaceAnchor.BlendShapeLocation) -> Float { s[key]?.floatValue ?? 0 }
        var f = Face()
        f.blink = SIMD2(v(.eyeBlinkLeft), v(.eyeBlinkRight))
        f.squint = SIMD2(v(.eyeSquintLeft), v(.eyeSquintRight))
        f.wide = SIMD2(v(.eyeWideLeft), v(.eyeWideRight))
        let toRight: Float = (v(.eyeLookOutRight) + v(.eyeLookInLeft)) / 2
        let toLeft: Float = (v(.eyeLookOutLeft) + v(.eyeLookInRight)) / 2
        let up: Float = (v(.eyeLookUpLeft) + v(.eyeLookUpRight)) / 2
        let down: Float = (v(.eyeLookDownLeft) + v(.eyeLookDownRight)) / 2
        f.look = SIMD2(toRight - toLeft, up - down)
        f.browUp = v(.browInnerUp)
        f.browDown = SIMD2(v(.browDownLeft), v(.browDownRight))
        f.browOuter = SIMD2(v(.browOuterUpLeft), v(.browOuterUpRight))
        f.jaw = v(.jawOpen)
        f.smile = SIMD2(v(.mouthSmileLeft), v(.mouthSmileRight))
        f.frown = SIMD2(v(.mouthFrownLeft), v(.mouthFrownRight))
        f.funnel = v(.mouthFunnel)
        f.pucker = v(.mouthPucker)
        f.stretch = (v(.mouthStretchLeft) + v(.mouthStretchRight)) / 2
        f.shift = v(.mouthRight) - v(.mouthLeft)
        f.close = v(.mouthClose)
        f.puff = v(.cheekPuff)
        let q = simd_quatf(relative)
        f.turn = simd_quatf(ix: q.imag.x, iy: -q.imag.y, iz: -q.imag.z, r: q.real)
        return f
    }

    // MARK: drawing (SceneKit's render thread)

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        var goal = target
        let seen = lastFace
        lock.unlock()
        let now = CACurrentMediaTime()
        if now - seen > 0.7 { goal = Self.idle(now) }      // no face: it breathes, blinks and looks around
        shown = Self.mix(shown, goal, 0.45)
        draw(shown, now)
    }

    private static func idle(_ t: TimeInterval) -> Face {
        var f = Face()
        let phase = t.truncatingRemainder(dividingBy: 4.2)
        let b: Float = phase > 3.95 ? Float(sin((phase - 3.95) / 0.25 * Double.pi)) : 0
        f.blink = SIMD2(b, b)
        f.look = SIMD2(Float(sin(t * 0.37)) * 0.45, Float(sin(t * 0.23)) * 0.25)
        f.smile = SIMD2(repeating: 0.3)
        let yaw = simd_quatf(angle: Float(sin(t * 0.5)) * 0.14, axis: SIMD3<Float>(0, 1, 0))
        let nod = simd_quatf(angle: Float(sin(t * 0.31)) * 0.05, axis: SIMD3<Float>(1, 0, 0))
        f.turn = yaw * nod
        return f
    }

    private static func mix(_ a: Face, _ b: Face, _ k: Float) -> Face {
        let fast: Float = min(1, k * 1.6)             // blinks have to be quick
        var f = Face()
        f.blink = a.blink + (b.blink - a.blink) * fast
        f.squint = a.squint + (b.squint - a.squint) * k
        f.wide = a.wide + (b.wide - a.wide) * k
        f.look = a.look + (b.look - a.look) * k
        f.browUp = a.browUp + (b.browUp - a.browUp) * k
        f.browDown = a.browDown + (b.browDown - a.browDown) * k
        f.browOuter = a.browOuter + (b.browOuter - a.browOuter) * k
        f.jaw = a.jaw + (b.jaw - a.jaw) * fast
        f.smile = a.smile + (b.smile - a.smile) * k
        f.frown = a.frown + (b.frown - a.frown) * k
        f.funnel = a.funnel + (b.funnel - a.funnel) * k
        f.pucker = a.pucker + (b.pucker - a.pucker) * k
        f.stretch = a.stretch + (b.stretch - a.stretch) * k
        f.shift = a.shift + (b.shift - a.shift) * k
        f.close = a.close + (b.close - a.close) * k
        f.puff = a.puff + (b.puff - a.puff) * k
        f.turn = simd_slerp(a.turn, b.turn, k)
        return f
    }

    /// How far forward the face plate's surface is at (x, y), so the lights sit on it.
    private static func faceZ(_ x: Float, _ y: Float) -> Float {
        let a: Float = x / 0.1
        let b: Float = y / 0.095
        return visorZ + 0.065 * sqrt(max(0, 1 - a * a - b * b)) + 0.003
    }

    private func draw(_ f: Face, _ t: TimeInterval) {
        head.simdOrientation = f.turn
        torso.simdOrientation = simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), f.turn, 0.22)
        for i in 0..<eyes.count {
            let blink: Float = i == 0 ? f.blink.x : f.blink.y
            let squint: Float = i == 0 ? f.squint.x : f.squint.y
            let wide: Float = i == 0 ? f.wide.x : f.wide.y
            let open: Float = max(0.07, (1 - min(1, blink * 1.1)) * (1 - 0.45 * squint) * (1 + 0.22 * wide))
            let x: Float = Self.eyeAt[i].x + f.look.x * 0.007
            let y: Float = Self.eyeAt[i].y + f.look.y * 0.006
            eyes[i].simdScale = SIMD3<Float>(1, open, 1)
            eyes[i].simdPosition = SIMD3<Float>(x, y, Self.faceZ(x, y))
        }
        for i in 0..<brows.count {
            let side: Float = i == 0 ? -1 : 1
            let down: Float = i == 0 ? f.browDown.x : f.browDown.y
            let outer: Float = i == 0 ? f.browOuter.x : f.browOuter.y
            let tilt: Float = (0.38 * f.browUp - 0.30 * down - 0.22 * outer) * -side
            let x: Float = 0.036 * side
            let y: Float = 0.058 + 0.012 * f.browUp + 0.007 * outer - 0.008 * down
            brows[i].simdPosition = SIMD3<Float>(x, y, Self.faceZ(x, y))
            brows[i].simdEulerAngles = SIMD3<Float>(0, 0, Float.pi / 2 + tilt)
        }
        let smileAvg: Float = (f.smile.x + f.smile.y) / 2
        let width: Float = 0.03 * (1 + 0.25 * f.stretch - 0.35 * f.pucker - 0.22 * f.funnel + 0.12 * smileAvg)
        let open: Float = (0.032 * f.jaw + 0.012 * f.funnel) * (1 - 0.8 * f.close)
        let roundness: Float = 0.9 - 0.45 * max(f.funnel, f.pucker)
        let n = upper.count
        for i in 0..<n {
            let u: Float = Float(i) / Float(max(1, n - 1)) * 2 - 1
            let smile: Float = u < 0 ? f.smile.x : f.smile.y
            let frown: Float = u < 0 ? f.frown.x : f.frown.y
            let lift: Float = 0.013 * smile - 0.010 * frown
            let x: Float = Self.mouthAt.x + u * width + 0.007 * f.shift
            let base: Float = Self.mouthAt.y + lift * u * u
            let gap: Float = pow(max(0, 1 - u * u), roundness)
            let yUp: Float = base + open * 0.22 * gap
            let yDown: Float = base - open * 0.95 * gap
            upper[i].simdPosition = SIMD3<Float>(x, yUp, Self.faceZ(x, yUp))
            lower[i].simdPosition = SIMD3<Float>(x, yDown, Self.faceZ(x, yDown))
        }
        for i in 0..<cheeks.count {
            let smile: Float = i == 0 ? f.smile.x : f.smile.y
            cheeks[i].opacity = CGFloat(min(0.85, 0.75 * smile + 0.35 * f.puff))
        }
        tip.simdScale = SIMD3<Float>(repeating: 1 + 0.7 * f.jaw)
        core.opacity = CGFloat(0.55 + 0.45 * sin(t * 2.0))
    }

    // MARK: building the character

    private static func lit(_ color: UIColor, metal: CGFloat, rough: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metal
        m.roughness.contents = rough
        return m
    }

    private static func glow(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        return m
    }

    private static func node(_ g: SCNGeometry, _ at: SIMD3<Float>) -> SCNNode {
        let n = SCNNode(geometry: g)
        n.simdPosition = at
        return n
    }

    /// A soft studio backdrop and the light the metal reflects, drawn in code.
    private static func gradient(size: CGSize, inner: UIColor, outer: UIColor, center: CGPoint) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [inner.cgColor, outer.cgColor] as CFArray
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else {
                return
            }
            ctx.cgContext.setFillColor(outer.cgColor)
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center,
                                             endRadius: max(size.width, size.height) * 0.62, options: [])
        }
    }

    private func build() {
        let root = scene.rootNode
        let ice = accent
        let dark = UIColor(red: 0.02, green: 0.03, blue: 0.045, alpha: 1)
        scene.background.contents = dark
        scene.lightingEnvironment.contents = Self.gradient(size: CGSize(width: 256, height: 128),
                                                           inner: UIColor(white: 0.85, alpha: 1),
                                                           outer: UIColor(white: 0.06, alpha: 1),
                                                           center: CGPoint(x: 128, y: 30))
        scene.lightingEnvironment.intensity = 1.2

        let backdrop = SCNPlane(width: 3, height: 3)
        backdrop.firstMaterial = Self.glow(UIColor.white)
        backdrop.firstMaterial?.diffuse.contents = Self.gradient(size: CGSize(width: 512, height: 512),
                                                             inner: UIColor(red: 0.13, green: 0.2, blue: 0.3, alpha: 1),
                                                             outer: dark, center: CGPoint(x: 256, y: 236))
        root.addChildNode(Self.node(backdrop, SIMD3(0, -0.05, -0.7)))

        // the head: a dark chrome orb with a glass face plate, ears and an antenna
        let shell = SCNSphere(radius: 0.12)
        shell.segmentCount = 96
        shell.firstMaterial = Self.lit(UIColor(white: 0.17, alpha: 1), metal: 0.85, rough: 0.3)
        head.addChildNode(SCNNode(geometry: shell))
        let plate = SCNSphere(radius: 0.1)
        plate.segmentCount = 96
        let glass = Self.lit(.black, metal: 0.1, rough: 0.06)
        glass.clearCoat.contents = 1.0
        glass.clearCoatRoughness.contents = 0.04
        plate.firstMaterial = glass
        let plateNode = Self.node(plate, SIMD3(0, 0, Self.visorZ))
        plateNode.simdScale = SIMD3<Float>(1, 0.95, 0.65)
        head.addChildNode(plateNode)
        for side in [Float(-1), Float(1)] {
            let ear = SCNCylinder(radius: 0.03, height: 0.014)
            ear.firstMaterial = Self.lit(UIColor(white: 0.1, alpha: 1), metal: 0.7, rough: 0.35)
            let earNode = Self.node(ear, SIMD3(0.118 * side, 0, 0))
            earNode.simdEulerAngles = SIMD3<Float>(0, 0, Float.pi / 2)
            head.addChildNode(earNode)
            let ring = SCNTorus(ringRadius: 0.026, pipeRadius: 0.0022)
            ring.firstMaterial = Self.glow(ice)
            let ringNode = Self.node(ring, SIMD3(0.1255 * side, 0, 0))
            ringNode.simdEulerAngles = SIMD3<Float>(0, 0, Float.pi / 2)
            head.addChildNode(ringNode)
        }
        let mast = SCNCylinder(radius: 0.0028, height: 0.05)
        mast.firstMaterial = Self.lit(UIColor(white: 0.25, alpha: 1), metal: 0.9, rough: 0.25)
        head.addChildNode(Self.node(mast, SIMD3(0, 0.14, 0)))
        tip.geometry = SCNSphere(radius: 0.0095)
        tip.geometry?.firstMaterial = Self.glow(ice)
        tip.simdPosition = SIMD3(0, 0.168, 0)
        head.addChildNode(tip)

        // the face: LED eyes, brows, a mouth of two light rows, cheeks that show when it smiles
        let led = Self.glow(ice)
        for at in Self.eyeAt {
            let eye = SCNCapsule(capRadius: 0.0115, height: 0.036)
            eye.firstMaterial = led
            let n = Self.node(eye, SIMD3(at.x, at.y, Self.faceZ(at.x, at.y)))
            head.addChildNode(n)
            eyes.append(n)
        }
        for side in [Float(-1), Float(1)] {
            let brow = SCNCapsule(capRadius: 0.0035, height: 0.03)
            brow.firstMaterial = led
            let n = Self.node(brow, SIMD3(0.036 * side, 0.058, Self.faceZ(0.036 * side, 0.058)))
            n.simdEulerAngles = SIMD3<Float>(0, 0, Float.pi / 2)
            head.addChildNode(n)
            brows.append(n)
        }
        let dot = SCNSphere(radius: 0.0042)
        dot.firstMaterial = led
        for _ in 0..<9 {
            let a = SCNNode(geometry: dot)
            let b = SCNNode(geometry: dot)
            head.addChildNode(a)
            head.addChildNode(b)
            upper.append(a)
            lower.append(b)
        }
        for side in [Float(-1), Float(1)] {
            let cheek = SCNPlane(width: 0.034, height: 0.018)
            cheek.cornerRadius = 0.009
            cheek.firstMaterial = Self.glow(ice.withAlphaComponent(0.55))
            let n = Self.node(cheek, SIMD3(0.058 * side, -0.012, Self.faceZ(0.058 * side, -0.012)))
            n.opacity = 0
            head.addChildNode(n)
            cheeks.append(n)
        }

        // the body: neck, shoulders, a glowing collar and a core light on the chest
        let neck = SCNCylinder(radius: 0.036, height: 0.07)
        neck.firstMaterial = Self.lit(UIColor(white: 0.12, alpha: 1), metal: 0.8, rough: 0.3)
        torso.addChildNode(Self.node(neck, SIMD3(0, -0.14, 0)))
        let chest = SCNSphere(radius: 1)
        chest.segmentCount = 72
        chest.firstMaterial = Self.lit(UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1), metal: 0.3, rough: 0.55)
        let chestNode = Self.node(chest, SIMD3(0, -0.33, 0))
        chestNode.simdScale = SIMD3<Float>(0.2, 0.16, 0.12)
        torso.addChildNode(chestNode)
        let collar = SCNTorus(ringRadius: 0.05, pipeRadius: 0.005)
        collar.firstMaterial = Self.glow(ice)
        torso.addChildNode(Self.node(collar, SIMD3(0, -0.172, 0)))
        core.geometry = SCNTorus(ringRadius: 0.014, pipeRadius: 0.0022)
        core.geometry?.firstMaterial = Self.glow(ice)
        core.simdPosition = SIMD3(0, -0.25, 0.107)
        core.simdEulerAngles = SIMD3<Float>(Float.pi / 2, 0, 0)
        torso.addChildNode(core)
        root.addChildNode(torso)
        root.addChildNode(head)

        // light: a warm key, an ice rim from behind, a cool fill
        let key = SCNLight()
        key.type = .omni
        key.intensity = 900
        key.color = UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.simdPosition = SIMD3(-0.5, 0.55, 0.9)
        root.addChildNode(keyNode)
        let rim = SCNLight()
        rim.type = .omni
        rim.intensity = 1100
        rim.color = ice
        let rimNode = SCNNode()
        rimNode.light = rim
        rimNode.simdPosition = SIMD3(0.35, 0.25, -0.45)
        root.addChildNode(rimNode)
        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = 220
        fill.color = UIColor(red: 0.35, green: 0.42, blue: 0.55, alpha: 1)
        let fillNode = SCNNode()
        fillNode.light = fill
        root.addChildNode(fillNode)

        // the camera: head and shoulders in a tall frame, the LEDs glow
        let cam = SCNCamera()
        cam.projectionDirection = .horizontal
        cam.fieldOfView = 21
        cam.zNear = 0.05
        cam.zFar = 10
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.bloomIntensity = 1.1
        cam.bloomThreshold = 0.6
        cam.bloomBlurRadius = 10
        cameraNode.camera = cam
        cameraNode.simdPosition = SIMD3(0, -0.1, 1.2)
        root.addChildNode(cameraNode)
    }
}

/// The character's stage: a SceneKit view the rig draws into every frame.
struct AvatarStage: UIViewRepresentable {
    let rig: AvatarRig

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        v.scene = rig.scene
        v.pointOfView = rig.cameraNode
        v.delegate = rig
        v.rendersContinuously = true
        v.preferredFramesPerSecond = 60
        v.antialiasingMode = .multisampling4X
        v.backgroundColor = .black
        v.isPlaying = true
        return v
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}

/// Takes, recording and this week's episode.
@MainActor
final class AvatarShow: ObservableObject {
    struct Take: Identifiable, Equatable {
        let url: URL
        let seconds: Double
        var id: String { url.lastPathComponent }
    }

    static let limit = 45                        // seconds a take: keeps each one well under the PC's 95 MB upload cap
    private static let jobKey = "orbit.show.job"
    private static let maxBytes: Int64 = 90_000_000

    @Published private(set) var takes: [Take] = []
    @Published private(set) var recording = false
    @Published private(set) var starting = false
    @Published private(set) var countdown = 0
    @Published private(set) var elapsed = 0
    @Published private(set) var busy = false
    @Published private(set) var step = ""
    @Published private(set) var episode: StudioJob?
    @Published var problem: String?
    private var ticker: Task<Void, Never>?
    private var stopping = false
    private var away = false

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let f = base.appendingPathComponent("avatar", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    func load() async {
        let files: [URL] = ((try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil))
                            ?? []).filter { (u: URL) -> Bool in u.pathExtension == "mov" }
        var list: [Take] = []
        for u in files.sorted(by: { (a: URL, b: URL) -> Bool in a.lastPathComponent < b.lastPathComponent }) {
            let d = (try? await AVURLAsset(url: u).load(.duration))?.seconds ?? 0
            list.append(Take(url: u, seconds: d.isFinite ? d : 0))
        }
        takes = list
        await refresh()
    }

    func refresh() async {
        let id = UserDefaults.standard.string(forKey: Self.jobKey) ?? ""
        guard !id.isEmpty, let r = try? await StudioAPI.job(id) else { return }
        if r.job.id.isEmpty { return }
        episode = r.job
    }

    /// Checks on the episode while the PC is cutting it.
    func watch() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            if episode?.working == true { await refresh() }
        }
    }

    func record() async {
        guard !recording, !starting, countdown == 0, AvatarRig.supported else { return }
        problem = nil
        away = false
        for n in stride(from: 3, through: 1, by: -1) {
            countdown = n
            Haptics.select()
            try? await Task.sleep(for: .seconds(1))
            if away { break }
        }
        countdown = 0
        if away { return }
        let r = RPScreenRecorder.shared()
        guard r.isAvailable else {
            problem = "Recording isn't available right now. Try again in a moment."
            return
        }
        r.isMicrophoneEnabled = true
        starting = true                              // the controls leave first, so the take opens on the character
        let failed: String? = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            r.startRecording { (e: Error?) in c.resume(returning: e?.localizedDescription) }
        }
        starting = false
        if let failed {
            problem = "It didn't start recording: \(failed)"
            return
        }
        recording = true
        elapsed = 0
        if away {                                    // the screen closed while it was starting
            await stop(keep: false)
            return
        }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.recording, !self.stopping else { return }
                self.elapsed += 1
                if self.elapsed >= AvatarShow.limit {
                    Task { await self.stop() }       // in its own task: this one ends here
                    return
                }
            }
        }
    }

    /// The screen closed: a countdown stops, and a take being recorded is kept.
    func leave() async {
        away = true
        await stop()
    }

    func stop(keep: Bool = true) async {
        guard recording, !stopping else { return }
        stopping = true
        ticker?.cancel()
        ticker = nil
        let stamp = Int(Date().timeIntervalSince1970)
        let url = Self.folder.appendingPathComponent("take-\(stamp).mov")
        let failed: String? = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            RPScreenRecorder.shared().stopRecording(withOutput: url) { (e: Error?) in
                c.resume(returning: e?.localizedDescription)
            }
        }
        recording = false                            // the controls come back once the take has ended
        stopping = false
        if !keep {
            try? FileManager.default.removeItem(at: url)
        } else if let failed {
            problem = "The take didn't save: \(failed)"
        }
        Haptics.select()
        await load()
    }

    func delete(_ take: Take) {
        try? FileManager.default.removeItem(at: take.url)
        takes.removeAll { $0.id == take.id }
    }

    /// Sends the takes to Rose's PC and starts this week's episode; the takes then live on the PC.
    func make() async {
        guard !busy, !takes.isEmpty else { return }
        busy = true
        problem = nil
        defer {
            busy = false
            step = ""
        }
        for (i, t) in takes.enumerated() {
            let attrs: [FileAttributeKey: Any] = (try? FileManager.default.attributesOfItem(atPath: t.url.path)) ?? [:]
            let size: Int64 = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if size > Self.maxBytes {
                problem = "Take \(i + 1) is too big to send. Delete it and record a shorter one."
                return
            }
        }
        do {
            step = "Starting the episode on your PC…"
            let started: [String: Any] = try await StudioAPI.op(["op": "new", "kind": "show"])
            let id = EarsAPI.str(started["id"])
            if id.isEmpty { throw EarsAPI.Failure(message: "Rose's PC didn't start the episode.") }
            for (i, t) in takes.enumerated() {
                step = "Sending take \(i + 1) of \(takes.count)…"
                try await StudioAPI.upload(id, name: String(format: "take-%02d.mov", i + 1), file: t.url,
                                           type: "video/quicktime")
            }
            step = "Rose is cutting it…"
            try await StudioAPI.make(id)
            UserDefaults.standard.set(id, forKey: Self.jobKey)
            for t in takes { try? FileManager.default.removeItem(at: t.url) }
            takes = []
            Haptics.select()
            await refresh()
        } catch {
            problem = EarsAPI.message(error)
        }
    }
}

struct AvatarView: View {
    private struct Ref: Identifiable {
        let id: String
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var rig = AvatarRig(accent: UIColor(Color.chromeIce))
    @StateObject private var show = AvatarShow()
    @State private var playing: AvatarShow.Take?
    @State private var open: Ref?

    var body: some View {
        ZStack {
            AvatarStage(rig: rig)
                .ignoresSafeArea()
            if show.recording || show.starting {
                recordingLayer
            } else if show.countdown > 0 {
                Text("\(show.countdown)")
                    .font(.system(size: 96, weight: .thin))
                    .foregroundStyle(Color.chromeText)
                    .accessibilityIdentifier("avatar.countdown")
            } else {
                controls
            }
        }
        .statusBarHidden(show.recording || show.starting)
        .preferredColorScheme(.dark)
        .onAppear { rig.start() }
        .onDisappear {
            rig.stop()
            Task { await show.leave() }
        }
        .task {
            await show.load()
            await show.watch()
        }
        .sheet(item: $playing) { t in
            AvatarTakePlayer(url: t.url)
        }
        .fullScreenCover(item: $open) { r in
            StudioJobView(id: r.id)
        }
    }

    private var takeLine: String {
        let n = show.takes.count
        if n == 0 { return "Record a take" }
        return n == 1 ? "1 take this week" : "\(n) takes this week"
    }

    private var status: String {
        if !AvatarRig.supported { return "Face tracking needs an iPhone with Face ID. The character just idles here." }
        if let p = rig.problem { return p }
        return rig.tracking ? "It's copying you. Talk, smile, raise your eyebrows."
                            : "Look at the phone: the character copies your face, never shows it."
    }

    /// While recording: only the character (tap anywhere to stop). The dot and timer sit in the strip the PC crops off.
    private var recordingLayer: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { Task { await show.stop() } }
                .accessibilityLabel("Stop recording")
                .accessibilityIdentifier("avatar.stop")
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                Text(String(format: "%d:%02d · tap to stop", show.elapsed / 60, show.elapsed % 60))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .padding(.top, 4)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            EarsHeader(caps: "Avatar + The Show", title: "On camera, no face") { dismiss() }
                .padding(.horizontal, 18)
            Text(status)
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)
                .padding(.top, 4)
                .accessibilityIdentifier("avatar.status")
            Spacer(minLength: 0)
            panel
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = show.problem { EarsNote(text: p, warn: true) }
            HStack(spacing: 14) {
                Button {
                    Task { await show.record() }
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.85), lineWidth: 3)
                            .frame(width: 62, height: 62)
                        Circle()
                            .fill(Color.red)
                            .frame(width: 50, height: 50)
                    }
                }
                .disabled(!AvatarRig.supported || show.busy)
                .opacity(AvatarRig.supported ? 1 : 0.35)
                .accessibilityLabel("Record a take")
                .accessibilityIdentifier("avatar.record")
                VStack(alignment: .leading, spacing: 3) {
                    Text(takeLine)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                    Text("Up to 45 seconds each. Say what you built and what happened; Rose adds the screens.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !show.takes.isEmpty { takeList }
            if !show.step.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().tint(Color.chromeIce)
                    Text(show.step)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                }
            }
            ChromePill(title: "Make this week's episode", trailing: "film.stack", height: 44, fontSize: 15) {
                Task { await show.make() }
            }
            .disabled(show.takes.isEmpty || show.busy)
            .opacity(show.takes.isEmpty ? 0.5 : 1)
            .accessibilityIdentifier("avatar.make")
            if let e = show.episode { episodeRow(e) }
            Text("Rose cuts your takes with this week's real screens and numbers into a vertical episode on your PC. Nothing is posted: you watch it and post it yourself.")
                .font(.system(size: 11))
                .foregroundStyle(Color.chromeText3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .chromeGlass(radius: 18)
    }

    private var takeList: some View {
        VStack(spacing: 6) {
            ForEach(Array(show.takes.enumerated()), id: \.element.id) { i, t in
                HStack(spacing: 10) {
                    Button {
                        playing = t
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.circle")
                                .font(.system(size: 18))
                                .foregroundStyle(Color.chromeIce)
                            Text(String(format: "Take %d · %d:%02d", i + 1, Int(t.seconds) / 60, Int(t.seconds) % 60))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(Color.chromeText)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        show.delete(t)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText3)
                            .frame(width: 44, height: 36)
                    }
                    .accessibilityLabel("Delete take \(i + 1)")
                    .disabled(show.busy)
                }
            }
        }
    }

    private func episodeRow(_ e: StudioJob) -> some View {
        let title: String = e.ready ? "Ready: \(e.title)" : (e.failed ? "The episode didn't finish" : "Rose is cutting this week's episode")
        return Button {
            open = Ref(id: e.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: e.ready ? "play.rectangle.fill" : (e.failed ? "exclamationmark.triangle" : "film"))
                    .font(.system(size: 18))
                    .foregroundStyle(e.failed ? Color.chromeWarm : Color.chromeIce)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(2)
                    Text(e.ready ? "Watch it, then save or share it" : e.note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if e.working { ProgressView().tint(Color.chromeIce) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.chromeText3)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("avatar.episode")
    }
}

/// A take, played on the phone before it goes anywhere.
struct AvatarTakePlayer: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let p = player { VideoPlayer(player: p) }
        }
        .onAppear {
            if player == nil {
                let p = AVPlayer(url: url)
                player = p
                p.play()
            }
        }
        .onDisappear { player?.pause() }
    }
}
