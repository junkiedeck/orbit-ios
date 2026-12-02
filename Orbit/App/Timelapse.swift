import QuartzCore
import ReplayKit
import SceneKit
import SwiftUI
import UIKit
import simd

// MARK: - EMPIRE TIMELAPSE: a 20-second cinematic replay of everything done with ORBIT. Towns scouted, sites built,
// calls, YESes, money and walk-ins land as light on the night Earth in the order they happened, while the camera orbits
// in from deep space and settles over Oregon. Counters and a date ticker run in sync, then a title card. Built to be
// screen-recorded (ReplayKit, "Record & share") and posted to TikTok.

// MARK: - The log (kept on the phone)

/// What happened. The raw values are stored on the phone, so never rename a case.
enum TimelapseKind: String, Codable, CaseIterable {
    case scout, site, call, yes, money, walkin
}

struct TimelapseEvent: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: TimelapseKind
    var time = Date()
    var lat: Double?
    var lon: Double?
    var label: String
    var amount: Double = 0
}

/// Every ORBIT milestone, oldest first (UserDefaults JSON, the newest 2,000 kept).
enum TimelapseLog {
    static let cap = 2000
    private static let key = "orbit.timelapse.log"
    private static let lock = NSLock()

    /// Everything logged, sorted by time. Until the first event is logged, the towns Scout already visited stand in.
    static var all: [TimelapseEvent] {
        lock.lock()
        defer { lock.unlock() }
        let saved = stored()
        return (saved.isEmpty ? seed(skippingNear: nil) : saved).sorted { $0.time < $1.time }
    }

    static func add(_ kind: TimelapseKind, lat: Double?, lon: Double?, label: String, amount: Double = 0) {
        lock.lock()
        defer { lock.unlock() }
        var list = stored()
        if list.isEmpty {
            // The first real event keeps the towns scouted before the log existed (minus this one when it's a scan).
            var near: (lat: Double, lon: Double)?
            if kind == .scout, let lat, let lon { near = (lat: lat, lon: lon) }
            list = seed(skippingNear: near)
        }
        let safeAmount = amount.isFinite ? max(0, amount) : 0
        list.append(TimelapseEvent(kind: kind, lat: lat, lon: lon, label: label, amount: safeAmount))
        list.sort { $0.time < $1.time }
        if list.count > cap { list.removeFirst(list.count - cap) }
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }

    private static func stored() -> [TimelapseEvent] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([TimelapseEvent].self, from: d) else { return [] }
        return list
    }

    /// ScoutHistory keeps no dates, so its towns are spaced 20 minutes apart, ending now, in the order they were scouted.
    private static func seed(skippingNear p: (lat: Double, lon: Double)?) -> [TimelapseEvent] {
        var towns = ScoutHistory.all
        if let p { towns.removeAll { abs($0.lat - p.lat) <= 0.02 && abs($0.lon - p.lon) <= 0.02 } }
        let now = Date()
        let n = towns.count
        return towns.enumerated().map { i, t in
            TimelapseEvent(kind: .scout, time: now.addingTimeInterval(-Double(n - i) * 1200), lat: t.lat, lon: t.lon,
                           label: t.hot > 0 ? "\(t.name) · \(t.hot) hot" : t.name)
        }
    }
}

extension TimelapseKind {
    var icon: String {
        switch self {
        case .scout: return "scope"
        case .site: return "macwindow"
        case .call: return "phone.fill"
        case .yes: return "checkmark.seal.fill"
        case .money: return "dollarsign.circle.fill"
        case .walkin: return "figure.walk"
        }
    }

    var verb: String {
        switch self {
        case .scout: return "SCOUTED"
        case .site: return "SITE BUILT"
        case .call: return "CALLED"
        case .yes: return "THEY SAID YES"
        case .money: return "PAID"
        case .walkin: return "WALKED IN"
        }
    }

    var tint: Color {
        switch self {
        case .scout, .site: return .holoBlue
        case .call: return .holoLilac
        case .yes, .money: return .roseGold
        case .walkin: return .holoMagenta
        }
    }

    /// The same colours for SceneKit (bright enough to bloom): ORBIT HOLO electric blue, lilac and magenta; gold for money.
    var glow: UIColor {
        switch self {
        case .scout, .site: return UIColor(red: 0.36, green: 0.58, blue: 1.0, alpha: 1)
        case .call: return UIColor(red: 0.78, green: 0.70, blue: 1.0, alpha: 1)
        case .yes, .money: return UIColor(red: 1.0, green: 0.8, blue: 0.45, alpha: 1)
        case .walkin: return UIColor(red: 0.88, green: 0.40, blue: 1.0, alpha: 1)
        }
    }
}

extension TimelapseEvent {
    var headline: String {
        kind == .money && amount.isFinite && amount > 0 ? "PAID $" + Int(amount.rounded()).formatted() : kind.verb
    }
}

// MARK: - The timeline and the camera path (pure functions of playback time, so SceneKit and the HUD stay in sync)

enum TimelapsePath {
    static let duration: Double = 20          // the camera flight
    static let eventsStart: Double = 1.0      // events play from here...
    static let eventsSpan: Double = 18.0      // ...across this many seconds
    static let finaleAt: Double = 19.6        // swell, beam, title card
    static let endAt: Double = 23.4           // the recording stops after the title card has been read
    static let home = (lat: 43.2165, lon: -123.3417)   // Roseburg: events without a place land here

    private static let start = (lat: 14.0, lon: -57.0, dist: 5.4)   // deep space, Oregon rising on the left
    private static let end = (lat: 40.4, lon: -122.8, dist: 1.55)   // low over Oregon
    private static let lookUp: Double = 0.24                        // tilt toward the horizon at the end

    /// Camera sub-point (lat, lon in degrees), distance from the planet's centre, and the final look-up tilt (radians).
    static func camera(at t: Double) -> (lat: Double, lon: Double, dist: Double, look: Double) {
        let k = max(0, min(1, t / duration))
        let e = k * k * k * (k * (k * 6 - 15) + 10)         // smootherstep: a slow start and a soft landing
        let z = k * k * (3 - 2 * k)
        let alt = (start.dist - 1) * pow((end.dist - 1) / (start.dist - 1), z)   // altitude falls geometrically
        return (lat: start.lat + (end.lat - start.lat) * e,
                lon: start.lon + (end.lon - start.lon) * e,
                dist: 1 + alt,
                look: lookUp * e * e)
    }

    /// Effects scale with the camera's altitude so they read the same size on screen all the way down.
    static func size(at t: Double) -> Float {
        Float(pow((camera(at: t).dist - 1) / (end.dist - 1), 0.85))
    }
}

// MARK: - Painted glow textures

enum TimelapseArt {
    static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }

    static func paint(_ w: Int, _ h: Int, opaque: Bool = false, _ draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = opaque
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { ctx in draw(ctx.cgContext) }
    }

    /// A square radial gradient: stops are (radius 0...1 of the half-width, colour).
    static func radial(_ px: Int, _ stops: [(CGFloat, UIColor)]) -> UIImage {
        TimelapseArt.paint(px, px) { cg in
            let colors = stops.map { $0.1.cgColor } as CFArray
            let locations: [CGFloat] = stops.map { $0.0 }
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
            let half = CGFloat(px) / 2
            let c = CGPoint(x: half, y: half)
            cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: half, options: [])
        }
    }

    /// The same gradient stretched into a w x h ellipse (an anamorphic lens streak).
    static func lens(_ w: Int, _ h: Int, _ stops: [(CGFloat, UIColor)]) -> UIImage {
        TimelapseArt.paint(w, h) { cg in
            let colors = stops.map { $0.1.cgColor } as CFArray
            let locations: [CGFloat] = stops.map { $0.0 }
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
            let half = CGFloat(h) / 2
            cg.translateBy(x: CGFloat(w) / 2, y: half)
            cg.scaleBy(x: CGFloat(w) / CGFloat(h), y: 1)
            cg.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: half, options: [])
        }
    }

    /// Outer atmosphere: starts at the limb (0.526 of the half-width) and fades into space.
    static let halo: UIImage = TimelapseArt.radial(512, [
        (0, TimelapseArt.rgba(0.3, 0.65, 1, 0)), (0.5, TimelapseArt.rgba(0.3, 0.65, 1, 0)),
        (0.535, TimelapseArt.rgba(0.3, 0.65, 1, 0.55)), (0.6, TimelapseArt.rgba(0.25, 0.6, 1, 0.24)),
        (0.72, TimelapseArt.rgba(0.2, 0.5, 1, 0.09)), (0.86, TimelapseArt.rgba(0.2, 0.45, 1, 0.03)),
        (1, TimelapseArt.rgba(0.2, 0.45, 1, 0))])

    static let flareGold: UIImage = TimelapseArt.radial(128, [
        (0, TimelapseArt.rgba(1, 0.97, 0.88, 1)), (0.12, TimelapseArt.rgba(1, 0.85, 0.5, 0.8)),
        (0.35, TimelapseArt.rgba(1, 0.75, 0.35, 0.22)), (0.7, TimelapseArt.rgba(1, 0.7, 0.3, 0.05)),
        (1, TimelapseArt.rgba(1, 0.7, 0.3, 0))])

    static let flareCyan: UIImage = TimelapseArt.radial(128, [
        (0, TimelapseArt.rgba(0.9, 0.94, 1, 1)), (0.14, TimelapseArt.rgba(0.42, 0.6, 1, 0.75)),
        (0.4, TimelapseArt.rgba(0.32, 0.5, 1, 0.18)), (1, TimelapseArt.rgba(0.3, 0.45, 1, 0))])

    static let flareGreen: UIImage = TimelapseArt.radial(128, [
        (0, TimelapseArt.rgba(0.96, 0.94, 1, 1)), (0.14, TimelapseArt.rgba(0.78, 0.7, 1, 0.75)),
        (0.4, TimelapseArt.rgba(0.7, 0.6, 1, 0.16)), (1, TimelapseArt.rgba(0.65, 0.55, 1, 0))])

    static let flareViolet: UIImage = TimelapseArt.radial(128, [
        (0, TimelapseArt.rgba(1, 0.95, 1, 1)), (0.14, TimelapseArt.rgba(0.76, 0.56, 1, 0.75)),
        (0.4, TimelapseArt.rgba(0.62, 0.42, 1, 0.18)), (1, TimelapseArt.rgba(0.55, 0.35, 1, 0))])

    static let lensGold: UIImage = TimelapseArt.lens(512, 24, [
        (0, TimelapseArt.rgba(1, 0.97, 0.9, 1)), (0.25, TimelapseArt.rgba(1, 0.84, 0.52, 0.55)),
        (0.6, TimelapseArt.rgba(1, 0.76, 0.38, 0.12)), (1, TimelapseArt.rgba(1, 0.75, 0.35, 0))])

    /// A soft dot for the meteor's particle trail (tinted by the particle colour).
    static let dot: UIImage = TimelapseArt.radial(64, [
        (0, TimelapseArt.rgba(1, 1, 1, 1)), (0.35, TimelapseArt.rgba(1, 1, 1, 0.55)), (1, TimelapseArt.rgba(1, 1, 1, 0))])

    /// The far sky: dust, a faint blue-violet Milky Way along a wave, and a field of small stars.
    static func sky() -> UIImage {
        let w = 2048, h = 1024
        return TimelapseArt.paint(w, h, opaque: true) { cg in
            let W = CGFloat(w), H = CGFloat(h)
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let space = CGColorSpaceCreateDeviceRGB()
            func band(_ x: CGFloat) -> CGFloat {
                let phase = x / W * 6.2832 + 0.8
                return H * (0.5 + 0.17 * sin(phase))
            }
            for _ in 0..<28 {
                let x = CGFloat.random(in: 0...W)
                let y = band(x) + CGFloat.random(in: -35...35)
                let r = CGFloat.random(in: 45...140)
                let tint = Bool.random() ? TimelapseArt.rgba(0.32, 0.45, 1, 0.05) : TimelapseArt.rgba(0.55, 0.38, 0.95, 0.035)
                let colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor] as CFArray
                let locations: [CGFloat] = [0, 1]
                guard let g = CGGradient(colorsSpace: space, colors: colors, locations: locations) else { continue }
                for dx in [-W, 0, W] {                     // wrap around the seam
                    let c = CGPoint(x: x + dx, y: y)
                    cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
                }
            }
            for _ in 0..<2200 {
                let x = CGFloat.random(in: 0...W)
                let spread = (CGFloat.random(in: -1...1) + CGFloat.random(in: -1...1) + CGFloat.random(in: -1...1)) * 38
                let r = CGFloat.random(in: 0.6...1.2)
                cg.setFillColor(UIColor(white: 1, alpha: CGFloat.random(in: 0.06...0.34)).cgColor)
                cg.fillEllipse(in: CGRect(x: x, y: band(x) + spread, width: r, height: r))
            }
            for _ in 0..<1500 {
                let r = CGFloat.random(in: 0.7...1.6)
                let a = CGFloat.random(in: 0.15...0.85)
                let roll = Int.random(in: 0..<12)
                let c: UIColor = roll == 0 ? TimelapseArt.rgba(0.8, 0.89, 1, a)
                    : (roll == 1 ? TimelapseArt.rgba(0.77, 0.68, 1, a) : UIColor(white: 1, alpha: a))
                cg.setFillColor(c.cgColor)
                cg.fillEllipse(in: CGRect(x: CGFloat.random(in: 0...W), y: CGFloat.random(in: 0...H), width: r, height: r))
            }
        }
    }
}

// MARK: - The 3D stage: night Earth (built the way Globe.swift builds it), HDR bloom, the camera rig and the effects

final class TimelapseStage {
    let camNode = SCNNode()
    private let yaw = SCNNode()            // camera longitude (around Y)
    private let pitch = SCNNode()          // camera latitude (around X); the camera sits on its +Z axis
    private let fx = SCNNode()             // one-shot effects
    private let markers = SCNNode()        // what stays lit: the empire so far
    private let home = SCNNode()           // Roseburg beacon
    private let beamRise = SCNNode()       // the finale's gold beam (grows along Y)
    private let homeFlare = SCNNode()
    private let flashNode = SCNNode()      // runs the bloom flashes
    private var scene: SCNScene?
    private var markerKeys: [String: SCNNode] = [:]
    private var shownScale: Float = -1

    private static let baseBloom: CGFloat = 1.15
    private static let markerCap = 320
    private static let cyan = TimelapseKind.scout.glow
    private static let green = TimelapseKind.call.glow
    private static let gold = TimelapseKind.money.glow
    private static let violet = TimelapseKind.walkin.glow

    // Shared geometry (each node scales its own copy of the transform, never the geometry).
    private lazy var ringCyan: SCNGeometry = TimelapseStage.torus(0.012, 0.0011, TimelapseStage.cyan, 2.6)
    private lazy var discCyan: SCNGeometry = TimelapseStage.card(0.07, 0.07, TimelapseArt.flareCyan, 1.2)
    private lazy var spire: SCNGeometry = TimelapseStage.rod(0.0016, 0.11, TimelapseStage.cyan, 3.2)
    private lazy var tipCyan: SCNGeometry = TimelapseStage.card(0.05, 0.05, TimelapseArt.flareCyan, 1.5)
    private lazy var ringGreen: SCNGeometry = TimelapseStage.torus(0.007, 0.0009, TimelapseStage.green, 2.4)
    private lazy var flashGreen: SCNGeometry = TimelapseStage.card(0.035, 0.035, TimelapseArt.flareGreen, 1.2)
    private lazy var flareGold: SCNGeometry = TimelapseStage.card(0.14, 0.14, TimelapseArt.flareGold, 1.3)
    private lazy var lensGold: SCNGeometry = TimelapseStage.card(0.5, 0.024, TimelapseArt.lensGold, 1.1)
    private lazy var ringGold: SCNGeometry = TimelapseStage.torus(0.02, 0.0016, TimelapseStage.gold, 2.6)
    private lazy var headGold: SCNGeometry = TimelapseStage.ball(0.0055, TimelapseStage.gold, 4)
    private lazy var glowGold: SCNGeometry = TimelapseStage.card(0.06, 0.06, TimelapseArt.flareGold, 1.2)
    private lazy var ringViolet: SCNGeometry = TimelapseStage.torus(0.01, 0.0011, TimelapseStage.violet, 2.6)
    private lazy var flashViolet: SCNGeometry = TimelapseStage.card(0.05, 0.05, TimelapseArt.flareViolet, 1.2)
    private lazy var dotCyan: SCNGeometry = TimelapseStage.ball(0.0042, TimelapseStage.cyan, 2.4)
    private lazy var stubCyan: SCNGeometry = TimelapseStage.rod(0.0011, 0.04, TimelapseStage.cyan, 2.4)
    private lazy var topCyan: SCNGeometry = TimelapseStage.ball(0.0026, TimelapseStage.cyan, 3)
    private lazy var dotGreen: SCNGeometry = TimelapseStage.ball(0.0026, TimelapseStage.green, 2.2)
    private lazy var dotGold: SCNGeometry = TimelapseStage.ball(0.006, TimelapseStage.gold, 3)
    private lazy var haloGold: SCNGeometry = TimelapseStage.torus(0.009, 0.0009, TimelapseStage.gold, 2.2)
    private lazy var stubGold: SCNGeometry = TimelapseStage.rod(0.0012, 0.05, TimelapseStage.gold, 2.6)
    private lazy var dotViolet: SCNGeometry = TimelapseStage.ball(0.0036, TimelapseStage.violet, 2.4)

    // MARK: build

    func build() -> SCNScene {
        if let existing = scene { return existing }
        let s = SCNScene()
        s.background.contents = UIColor.black

        let cam = SCNCamera()
        cam.fieldOfView = 40
        cam.projectionDirection = .horizontal
        cam.zNear = 0.02
        cam.zFar = 140
        cam.wantsHDR = true
        cam.bloomIntensity = Self.baseBloom
        cam.bloomThreshold = 0.7
        cam.bloomBlurRadius = 12
        cam.wantsExposureAdaptation = false
        cam.vignettingIntensity = 0.7
        cam.vignettingPower = 0.9
        camNode.camera = cam
        s.rootNode.addChildNode(yaw)
        yaw.addChildNode(pitch)
        pitch.addChildNode(camNode)

        s.rootNode.addChildNode(Self.sky())

        // The planet, exactly as Globe.swift builds it: our UV sphere, NASA night lights, twinkle, rim and atmosphere.
        let earth = SCNNode(geometry: EarthGeometry.make())
        earth.geometry?.materials = [earthMaterial()]
        s.rootNode.addChildNode(earth)

        let shell = SCNSphere(radius: 1.07)
        shell.segmentCount = 96
        shell.materials = [Self.shaded(Self.atmosphereShader)]
        let atmosphere = SCNNode(geometry: shell)
        atmosphere.renderingOrder = 10
        s.rootNode.addChildNode(atmosphere)

        let halo = SCNNode(geometry: Self.card(3.8, 3.8, TimelapseArt.halo, 0.6))
        halo.constraints = [SCNBillboardConstraint()]
        halo.renderingOrder = 9
        s.rootNode.addChildNode(halo)

        s.rootNode.addChildNode(markers)
        s.rootNode.addChildNode(fx)
        buildHome()
        s.rootNode.addChildNode(home)
        s.rootNode.addChildNode(flashNode)

        apply(0)
        setScale(TimelapsePath.size(at: 0))
        scene = s
        return s
    }

    private func buildHome() {
        place(home, TimelapsePath.home.lat, TimelapsePath.home.lon, lift: 0.002)
        home.addChildNode(node(dotGold, order: 21))
        let ring = node(Self.torus(0.014, 0.0014, Self.gold, 2.4), order: 21)
        ring.runAction(.repeatForever(.sequence([.group([.scale(to: 2.8, duration: 2.0), .fadeOut(duration: 2.0)]),
                                                 .group([.scale(to: 1, duration: 0), .fadeIn(duration: 0)])])))
        home.addChildNode(ring)

        let cone = SCNCone(topRadius: 0, bottomRadius: 0.0034, height: 0.22)
        cone.materials = [Self.glow(Self.gold, 3)]
        let beam = node(cone, order: 22)
        beam.position = SCNVector3(0, 0.11, 0)
        beamRise.addChildNode(beam)
        beamRise.scale = SCNVector3(1, 0.001, 1)
        beamRise.opacity = 0
        home.addChildNode(beamRise)

        homeFlare.geometry = Self.card(0.09, 0.09, TimelapseArt.flareGold, 1.4)
        homeFlare.constraints = [SCNBillboardConstraint()]
        homeFlare.renderingOrder = 22
        homeFlare.opacity = 0
        home.addChildNode(homeFlare)
    }

    private func earthMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        var lights = "float oTw = 1.0;"
        if let url = Bundle.main.url(forResource: "earth-night", withExtension: "jpg"), let img = UIImage(contentsOfFile: url.path) {
            m.diffuse.contents = img
            m.emission.contents = img
            m.emission.intensity = 0.85
            lights = Self.cityTwinkle
        } else {
            m.diffuse.contents = UIColor(red: 0.02, green: 0.04, blue: 0.09, alpha: 1)
        }
        m.diffuse.mipFilter = .linear
        m.emission.mipFilter = .linear
        m.shaderModifiers = [.fragment: "#pragma body\n" + lights + "\n" + Self.earthShader]
        return m
    }

    private static func sky() -> SCNNode {
        let root = SCNNode()
        let shell = SCNSphere(radius: 60)
        shell.segmentCount = 48
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = TimelapseArt.sky()
        m.cullMode = .front
        m.writesToDepthBuffer = false
        shell.materials = [m]
        let far = SCNNode(geometry: shell)
        far.renderingOrder = -100
        root.addChildNode(far)

        let near = SCNNode(geometry: stars())
        near.renderingOrder = -90
        near.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 300)))
        root.addChildNode(near)
        return root
    }

    /// 1,100 bright stars as one point cloud (a few gold, a few blue, a few bright enough to bloom).
    private static func stars() -> SCNGeometry {
        let count = 1100
        var pts: [SCNVector3] = []
        var rgbaData: [Float] = []
        pts.reserveCapacity(count)
        rgbaData.reserveCapacity(count * 4)
        for _ in 0..<count {
            let z = Float.random(in: -1...1)
            let a = Float.random(in: 0...(2 * Float.pi))
            let ring = (1 - z * z).squareRoot()
            let d = Float.random(in: 34...46)
            pts.append(SCNVector3(ring * cos(a) * d, z * d, ring * sin(a) * d))
            let roll = Int.random(in: 0..<24)
            let b: Float = roll == 0 ? Float.random(in: 1.1...1.7) : Float.random(in: 0.22...0.8)
            let tint: SIMD3<Float> = roll % 8 == 1 ? SIMD3<Float>(1.0, 0.84, 0.58)
                : (roll % 3 == 0 ? SIMD3<Float>(0.68, 0.85, 1.0) : SIMD3<Float>(1, 1, 1))
            rgbaData += [tint.x * b, tint.y * b, tint.z * b, 1]
        }
        let colorData = rgbaData.withUnsafeBufferPointer { Data(buffer: $0) }
        let colors = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: count, usesFloatComponents: true,
                                       componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
                                       dataOffset: 0, dataStride: MemoryLayout<Float>.size * 4)
        let el = SCNGeometryElement(indices: Array(0..<UInt32(count)), primitiveType: .point)
        el.pointSize = 0.07
        el.minimumPointScreenSpaceRadius = 1.0
        el.maximumPointScreenSpaceRadius = 2.2
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pts), colors], elements: [el])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: Self.starTwinkle]
        g.materials = [m]
        return g
    }

    // MARK: camera

    /// Fly the whole path (runs on SceneKit's clock, so it stays smooth).
    func startCamera() {
        yaw.removeAction(forKey: "path")
        apply(0)
        let total = TimelapsePath.duration
        let path = SCNAction.customAction(duration: total) { [weak self] _, t in
            self?.apply(Double(t))
        }
        let land = SCNAction.run { [weak self] _ in
            self?.apply(total)
        }
        yaw.runAction(.sequence([path, land]), forKey: "path")
    }

    private func apply(_ t: Double) {
        let c = TimelapsePath.camera(at: t)
        yaw.eulerAngles = SCNVector3(0, Float(c.lon * .pi / 180), 0)
        pitch.eulerAngles = SCNVector3(Float(-c.lat * .pi / 180), 0, 0)
        camNode.position = SCNVector3(0, 0, Float(c.dist))
        camNode.eulerAngles = SCNVector3(Float(c.look), 0, 0)
    }

    /// Back to the first frame: no effects, no markers, camera in deep space, beam down.
    func reset() {
        for n in fx.childNodes { n.removeFromParentNode() }
        for n in markers.childNodes { n.removeFromParentNode() }
        for n in home.childNodes where n.name == "wave" { n.removeFromParentNode() }
        markerKeys.removeAll()
        shownScale = -1
        beamRise.removeAllActions()
        beamRise.scale = SCNVector3(1, 0.001, 1)
        beamRise.opacity = 0
        homeFlare.removeAllActions()
        homeFlare.opacity = 0
        homeFlare.scale = SCNVector3(1, 1, 1)
        flashNode.removeAllActions()
        camNode.camera?.bloomIntensity = Self.baseBloom
        yaw.removeAllActions()
        apply(0)
        setScale(TimelapsePath.size(at: 0))
    }

    /// Markers and the home beacon keep the same on-screen size as the camera descends.
    func setScale(_ s: Float) {
        guard abs(s - shownScale) > 0.0005 else { return }
        shownScale = s
        let v = simd_float3(repeating: s)
        for n in markers.childNodes { n.simdScale = v }
        home.simdScale = v
    }

    // MARK: effects

    func spawn(_ kind: TimelapseKind, lat: Double, lon: Double, size s: Float, visual: Bool) {
        if visual {
            switch kind {
            case .scout: scout(lat, lon, s)
            case .site: site(lat, lon, s)
            case .call: call(lat, lon, s)
            case .yes: yes(lat, lon, s)
            case .money: money(lat, lon, s)
            case .walkin: walkin(lat, lon, s)
            }
        }
        mark(kind, lat, lon, s, delay: kind == .money ? 0.6 : 0)
    }

    /// Scout: a cyan flash on the ground and three rings rolling out across the land.
    private func scout(_ lat: Double, _ lon: Double, _ s: Float) {
        let n = pad(lat, lon, s)
        fx.addChildNode(n)
        let disc = node(discCyan, order: 30)
        disc.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)          // lie flat on the ground
        disc.scale = SCNVector3(0.4, 0.4, 0.4)
        disc.runAction(.group([.scale(to: 2.6, duration: 0.9), .sequence([.wait(duration: 0.15), .fadeOut(duration: 0.75)])]))
        n.addChildNode(disc)
        for (i, delay) in [0.0, 0.2, 0.42].enumerated() {
            let ring = node(ringCyan, order: 31)
            ring.opacity = 0
            let grow = SCNAction.scale(to: CGFloat(5.5 - Double(i) * 1.2), duration: 1.5)
            grow.timingMode = .easeOut
            ring.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: 0.04), .group([grow, .fadeOut(duration: 1.5)])]))
            n.addChildNode(ring)
        }
        n.runAction(.sequence([.wait(duration: 2.2), .removeFromParentNode()]))
    }

    /// Site built: a spire of cyan light shoots out of the ground with a flare riding its tip.
    private func site(_ lat: Double, _ lon: Double, _ s: Float) {
        let n = pad(lat, lon, s)
        fx.addChildNode(n)
        let rise = SCNNode()
        rise.scale = SCNVector3(1, 0.001, 1)
        let beam = node(spire, order: 32)
        beam.position = SCNVector3(0, 0.055, 0)
        rise.addChildNode(beam)
        n.addChildNode(rise)
        let tip = node(tipCyan, order: 33)
        tip.constraints = [SCNBillboardConstraint()]
        n.addChildNode(tip)
        let grow = SCNAction.customAction(duration: 0.55) { _, t in
            let k = min(1, Float(t) / 0.55)
            let e = 1 - (1 - k) * (1 - k) * (1 - k)
            rise.scale = SCNVector3(1, max(0.001, e), 1)
            tip.position = SCNVector3(0, 0.11 * e, 0)
        }
        rise.runAction(.sequence([grow, .wait(duration: 0.6), .fadeOut(duration: 0.9)]))
        tip.runAction(.sequence([.wait(duration: 0.55), .scale(to: 1.9, duration: 0.12), .scale(to: 1, duration: 0.4),
                                 .fadeOut(duration: 0.8)]))
        let ring = node(ringCyan, order: 31)
        let wave = SCNAction.scale(to: 3.2, duration: 1.0)
        wave.timingMode = .easeOut
        ring.runAction(.group([wave, .fadeOut(duration: 1.0)]))
        n.addChildNode(ring)
        n.runAction(.sequence([.wait(duration: 2.4), .removeFromParentNode()]))
    }

    /// Call: a small green ping.
    private func call(_ lat: Double, _ lon: Double, _ s: Float) {
        let n = pad(lat, lon, s)
        fx.addChildNode(n)
        let ring = node(ringGreen, order: 30)
        let ping = SCNAction.scale(to: 3.4, duration: 0.8)
        ping.timingMode = .easeOut
        ring.runAction(.group([ping, .fadeOut(duration: 0.8)]))
        n.addChildNode(ring)
        let spark = node(flashGreen, order: 30)
        spark.constraints = [SCNBillboardConstraint()]
        spark.runAction(.sequence([.scale(to: 1.6, duration: 0.1), .group([.scale(to: 0.6, duration: 0.55), .fadeOut(duration: 0.55)])]))
        n.addChildNode(spark)
        n.runAction(.sequence([.wait(duration: 1.0), .removeFromParentNode()]))
    }

    /// YES: a big gold flare with a lens streak, two shockwaves and a bloom flash.
    private func yes(_ lat: Double, _ lon: Double, _ s: Float) {
        let n = pad(lat, lon, s, lift: 0.006)
        fx.addChildNode(n)
        let flare = node(flareGold, order: 40)
        flare.constraints = [SCNBillboardConstraint()]
        flare.scale = SCNVector3(0.15, 0.15, 0.15)
        let pop = SCNAction.scale(to: 1.5, duration: 0.3)
        pop.timingMode = .easeOut
        flare.runAction(.sequence([pop, .group([.scale(to: 2.1, duration: 1.5), .fadeOut(duration: 1.5)])]))
        n.addChildNode(flare)
        let lens = node(lensGold, order: 41)
        lens.constraints = [SCNBillboardConstraint()]
        lens.scale = SCNVector3(0.3, 0.3, 0.3)
        let stretch = SCNAction.scale(to: 1.25, duration: 0.35)
        stretch.timingMode = .easeOut
        lens.runAction(.sequence([stretch, .fadeOut(duration: 1.2)]))
        n.addChildNode(lens)
        for (i, delay) in [0.0, 0.18].enumerated() {
            let ring = node(ringGold, order: 41)
            ring.opacity = 0
            let wave = SCNAction.scale(to: i == 0 ? 7 : 4.5, duration: 1.6)
            wave.timingMode = .easeOut
            ring.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: 0.02), .group([wave, .fadeOut(duration: 1.6)])]))
            n.addChildNode(ring)
        }
        n.runAction(.sequence([.wait(duration: 2.2), .removeFromParentNode()]))
        flash(after: 0, power: 1.6)
    }

    /// Money: a gold meteor with a sparkling trail falls out of the sky and hits (impact at +0.6 s).
    private func money(_ lat: Double, _ lon: Double, _ s: Float) {
        let p = globePoint(lat: lat, lon: lon, r: 1)
        let up = simd_normalize(simd_float3(p.x, p.y, p.z))
        var east = simd_cross(simd_float3(0, 1, 0), up)
        east = simd_length(east) < 1e-4 ? simd_float3(1, 0, 0) : simd_normalize(east)
        let target = up * 1.004
        let origin = target + (up * 0.42 + east * 0.3) * s

        let meteor = SCNNode()
        meteor.simdPosition = origin
        fx.addChildNode(meteor)
        let head = node(headGold, order: 42)
        head.simdScale = simd_float3(repeating: s)
        meteor.addChildNode(head)
        let headGlow = node(glowGold, order: 42)
        headGlow.constraints = [SCNBillboardConstraint()]
        headGlow.simdScale = simd_float3(repeating: s)
        meteor.addChildNode(headGlow)
        meteor.addParticleSystem(Self.trail(s))
        let fall = SCNAction.move(to: SCNVector3(target.x, target.y, target.z), duration: 0.6)
        fall.timingMode = .easeIn
        meteor.runAction(.sequence([fall, .wait(duration: 0.6), .removeFromParentNode()]))
        head.runAction(.sequence([.wait(duration: 0.6), .fadeOut(duration: 0.05)]))
        headGlow.runAction(.sequence([.wait(duration: 0.6), .fadeOut(duration: 0.05)]))

        let hit = pad(lat, lon, s, lift: 0.004)
        fx.addChildNode(hit)
        let burst = node(flareGold, order: 40)
        burst.constraints = [SCNBillboardConstraint()]
        burst.opacity = 0
        burst.scale = SCNVector3(0.2, 0.2, 0.2)
        let pop = SCNAction.scale(to: 1.3, duration: 0.22)
        pop.timingMode = .easeOut
        burst.runAction(.sequence([.wait(duration: 0.6), .fadeIn(duration: 0.02), pop,
                                   .group([.scale(to: 1.9, duration: 1.1), .fadeOut(duration: 1.1)])]))
        hit.addChildNode(burst)
        let ring = node(ringGold, order: 41)
        ring.opacity = 0
        let wave = SCNAction.scale(to: 6, duration: 1.3)
        wave.timingMode = .easeOut
        ring.runAction(.sequence([.wait(duration: 0.6), .fadeIn(duration: 0.02), .group([wave, .fadeOut(duration: 1.3)])]))
        hit.addChildNode(ring)
        hit.runAction(.sequence([.wait(duration: 2.3), .removeFromParentNode()]))
        flash(after: 0.6, power: 1.4)
    }

    /// Walk-in: a violet double pulse.
    private func walkin(_ lat: Double, _ lon: Double, _ s: Float) {
        let n = pad(lat, lon, s)
        fx.addChildNode(n)
        let glowCard = node(flashViolet, order: 30)
        glowCard.constraints = [SCNBillboardConstraint()]
        glowCard.scale = SCNVector3(0.5, 0.5, 0.5)
        glowCard.runAction(.sequence([.scale(to: 1.6, duration: 0.18), .group([.scale(to: 1, duration: 0.9), .fadeOut(duration: 0.9)])]))
        n.addChildNode(glowCard)
        for delay in [0.0, 0.35] {
            let ring = node(ringViolet, order: 31)
            ring.opacity = 0
            let grow = SCNAction.scale(to: 3.6, duration: 1.0)
            grow.timingMode = .easeOut
            ring.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: 0.03), .group([grow, .fadeOut(duration: 1.0)])]))
            n.addChildNode(ring)
        }
        n.runAction(.sequence([.wait(duration: 1.6), .removeFromParentNode()]))
    }

    /// What stays lit after the effect: one marker per kind per ~5 km cell; a repeat makes the old one pulse.
    private func mark(_ kind: TimelapseKind, _ lat: Double, _ lon: Double, _ s: Float, delay: TimeInterval) {
        let key = "\(kind.rawValue)|\(Int((lat * 20).rounded()))|\(Int((lon * 20).rounded()))"
        if let old = markerKeys[key] {
            old.childNodes.first?.runAction(.sequence([.wait(duration: delay), .scale(to: 1.9, duration: 0.12),
                                                       .scale(to: 1, duration: 0.5)]), forKey: "pulse")
            return
        }
        guard markerKeys.count < Self.markerCap else { return }
        let n = pad(lat, lon, s)
        let body = SCNNode()
        n.addChildNode(body)
        switch kind {
        case .scout:
            body.addChildNode(node(dotCyan, order: 20))
        case .site:
            let stem = node(stubCyan, order: 20)
            stem.position = SCNVector3(0, 0.02, 0)
            body.addChildNode(stem)
            let top = node(topCyan, order: 20)
            top.position = SCNVector3(0, 0.04, 0)
            body.addChildNode(top)
        case .call:
            body.addChildNode(node(dotGreen, order: 20))
        case .yes:
            body.addChildNode(node(dotGold, order: 21))
            let halo = node(haloGold, order: 21)
            halo.runAction(.repeatForever(.sequence([.group([.scale(to: 2.6, duration: 1.6), .fadeOut(duration: 1.6)]),
                                                     .group([.scale(to: 1, duration: 0), .fadeIn(duration: 0)])])))
            body.addChildNode(halo)
        case .money:
            body.addChildNode(node(dotGold, order: 21))
            let stem = node(stubGold, order: 21)
            stem.position = SCNVector3(0, 0.025, 0)
            body.addChildNode(stem)
        case .walkin:
            body.addChildNode(node(dotViolet, order: 20))
        }
        n.opacity = 0
        n.runAction(.sequence([.wait(duration: delay + 0.2), .fadeIn(duration: 0.4)]))
        markers.addChildNode(n)
        markerKeys[key] = n
    }

    /// The end: a gold beam stands out of Roseburg, two shockwaves roll out, the bloom flares.
    func finale() {
        beamRise.removeAllActions()
        beamRise.opacity = 1
        beamRise.runAction(.customAction(duration: 1.4) { n, t in
            let k = min(1, Float(t) / 1.4)
            let e = 1 - (1 - k) * (1 - k) * (1 - k)
            n.scale = SCNVector3(1, max(0.001, e), 1)
        })
        homeFlare.removeAllActions()
        homeFlare.runAction(.sequence([.fadeIn(duration: 0.15), .scale(to: 2.2, duration: 0.25), .scale(to: 1.2, duration: 0.8)]))
        for (i, delay) in [0.0, 0.25].enumerated() {
            let ring = node(ringGold, order: 41)
            ring.name = "wave"
            ring.opacity = 0
            let wave = SCNAction.scale(to: i == 0 ? 9 : 6, duration: 1.8)
            wave.timingMode = .easeOut
            ring.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: 0.02), .group([wave, .fadeOut(duration: 1.8)]),
                                      .removeFromParentNode()]))
            home.addChildNode(ring)
        }
        flash(after: 0, power: 2.2)
    }

    /// The bloom spikes and settles.
    private func flash(after delay: TimeInterval, power: CGFloat) {
        guard let cam = camNode.camera else { return }
        let base = Self.baseBloom
        let spike = SCNAction.customAction(duration: 0.9) { _, t in
            let k = min(1, Float(t) / 0.9)
            let rise = min(1, k * 8)
            let fall = (1 - k) * (1 - k)
            cam.bloomIntensity = base + power * CGFloat(rise * fall)
        }
        flashNode.runAction(.sequence([.wait(duration: delay), spike, .run { _ in cam.bloomIntensity = base }]), forKey: "flash")
    }

    // MARK: helpers

    /// A node standing on the surface at (lat, lon): +Y points out of the planet; scaled by s.
    private func pad(_ lat: Double, _ lon: Double, _ s: Float, lift: Float = 0.0015) -> SCNNode {
        let n = SCNNode()
        place(n, lat, lon, lift: lift * s)
        n.simdScale = simd_float3(repeating: s)
        return n
    }

    private func place(_ n: SCNNode, _ lat: Double, _ lon: Double, lift: Float) {
        let p = globePoint(lat: lat, lon: lon, r: 1)
        let up = simd_normalize(simd_float3(p.x, p.y, p.z))
        n.simdPosition = up * (1 + lift)
        n.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: up)
    }

    private func node(_ g: SCNGeometry, order: Int) -> SCNNode {
        let n = SCNNode(geometry: g)
        n.renderingOrder = order
        return n
    }

    private static func trail(_ s: Float) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.loops = false
        ps.emissionDuration = 0.6
        ps.birthRate = 420
        ps.particleLifeSpan = 0.34
        ps.particleLifeSpanVariation = 0.1
        ps.particleVelocity = 0
        ps.particleSize = CGFloat(0.0085 * s)
        ps.particleSizeVariation = CGFloat(0.003 * s)
        ps.particleColor = TimelapseStage.gold
        ps.particleImage = TimelapseArt.dot
        ps.blendMode = .additive
        ps.isLightingEnabled = false
        ps.isAffectedByGravity = false
        let fade = CAKeyframeAnimation()
        fade.values = [1.0, 0.45, 0.0]
        ps.propertyControllers = [SCNParticleSystem.ParticleProperty.opacity: SCNParticlePropertyController(animation: fade)]
        return ps
    }

    private static func glow(_ c: UIColor, _ power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.emission.contents = c
        m.emission.intensity = power
        m.blendMode = .add
        m.writesToDepthBuffer = false
        return m
    }

    private static func sprite(_ img: UIImage, _ power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = power
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    private static func shaded(_ shader: String) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: shader]
        return m
    }

    private static func torus(_ r: CGFloat, _ pipe: CGFloat, _ c: UIColor, _ power: CGFloat) -> SCNGeometry {
        let g = SCNTorus(ringRadius: r, pipeRadius: pipe)
        g.materials = [glow(c, power)]
        return g
    }

    private static func ball(_ r: CGFloat, _ c: UIColor, _ power: CGFloat) -> SCNGeometry {
        let g = SCNSphere(radius: r)
        g.segmentCount = 16
        g.materials = [glow(c, power)]
        return g
    }

    private static func rod(_ r: CGFloat, _ h: CGFloat, _ c: UIColor, _ power: CGFloat) -> SCNGeometry {
        let g = SCNCylinder(radius: r, height: h)
        g.materials = [glow(c, power)]
        return g
    }

    private static func card(_ w: CGFloat, _ h: CGFloat, _ img: UIImage, _ power: CGFloat) -> SCNGeometry {
        let g = SCNPlane(width: w, height: h)
        g.materials = [sprite(img, power)]
        return g
    }

    // MARK: shaders (the planet's, copied from Globe.swift; locals start with "o")

    private static let cityTwinkle = """
        float2 oCell = floor(_surface.diffuseTexcoord * float2(1440.0, 720.0));
        float3 oH3 = fract(float3(oCell.x, oCell.y, oCell.x) * 0.1031);
        oH3 = oH3 + dot(oH3, oH3.yzx + 33.33);
        float oHash = fract((oH3.x + oH3.y) * oH3.z);
        float oTw = 0.88 + 0.12 * sin(scn_frame.time * (0.7 + 2.3 * oHash) + oHash * 6.2831);
        """

    private static let earthShader = """
        float3 oN = normalize(_surface.normal);
        float3 oV = normalize(_surface.view);
        float oNdv = saturate(dot(oN, oV));
        float3 oKey = normalize(float3(-0.55, 0.45, 0.70));
        float oDay = smoothstep(-0.20, 0.60, dot(oN, oKey));
        float oBreathe = 0.94 + 0.06 * sin(scn_frame.time * 0.6);
        float3 oLights = _output.color.rgb * oTw * oBreathe * (1.0 - 0.22 * oDay);
        float oGlint = pow(saturate(dot(reflect(-oV, oN), oKey)), 40.0) * oDay;
        float oRim = pow(1.0 - oNdv, 2.6);
        float3 oCol = oLights + float3(0.010, 0.032, 0.080) * oDay + float3(1.0, 0.85, 0.60) * oGlint * 0.30
            + float3(0.10, 0.42, 1.0) * oRim * (0.45 + 0.65 * oDay);
        _output.color = float4(oCol, 1.0);
        """

    private static let atmosphereShader = """
        #pragma body
        float3 oN = normalize(_surface.normal);
        float3 oV = normalize(_surface.view);
        float oNdv = saturate(dot(oN, oV));
        float3 oKey = normalize(float3(-0.55, 0.45, 0.70));
        float oLit = 0.40 + 0.60 * saturate(dot(oN, oKey) * 0.5 + 0.5);
        float oGlow = smoothstep(0.0, 0.32, oNdv) * pow(1.0 - oNdv, 4.0);
        float oL = (oNdv - 0.33) * 30.0;
        float oLimb = exp(-oL * oL);
        float3 oCol = (float3(0.16, 0.52, 1.0) * oGlow * 4.0 + float3(0.55, 0.85, 1.0) * oLimb * 0.5) * oLit;
        float oK = _output.color.a;
        _output.color = float4(oCol * oK, oK);
        """

    private static let starTwinkle = """
        #pragma body
        float3 oP = _surface.position;
        float oPh = sin(oP.x * 1.3) + sin(oP.y * 1.7) + sin(oP.z * 1.1);
        float oTw = 0.60 + 0.40 * sin(scn_frame.time * (1.2 + 0.5 * sin(oPh * 2.0)) + oPh * 2.7);
        _output.color = float4(_output.color.rgb * oTw, _output.color.a);
        """
}

// MARK: - The director: one clock for the scene, the HUD, the sounds, the haptics and the recording

enum TimelapsePhase { case ready, playing, finale }

struct TimelapseShot {
    let at: Double              // playback second
    let event: TimelapseEvent
    let lat: Double
    let lon: Double
}

@MainActor
final class TimelapseDirector: NSObject, ObservableObject, RPPreviewViewControllerDelegate {
    let stage = TimelapseStage()

    @Published private(set) var phase: TimelapsePhase = .ready
    @Published private(set) var recording = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var dateText = ""
    @Published private(set) var timeText = ""
    @Published private(set) var towns = 0
    @Published private(set) var sites = 0
    @Published private(set) var calls = 0
    @Published private(set) var yeses = 0
    @Published private(set) var walkins = 0
    @Published private(set) var money: Double = 0           // what the HUD shows (counts up to moneyTarget)
    @Published private(set) var latest: TimelapseEvent? = nil
    @Published private(set) var events: [TimelapseEvent] = []
    @Published private(set) var firstDate = ""

    private var shots: [TimelapseShot] = []
    private var keys: [(at: Double, date: Date)] = []       // playback second -> calendar date, for the ticker
    private var keyIndex = 0
    private var cursor = 0
    private var impacts: [(at: Double, amount: Double)] = []
    private var moneyTarget: Double = 0
    private var link: CADisplayLink?
    private var startedAt: CFTimeInterval = 0
    private var finaled = false
    private var alive = false
    private var loaded = false
    private var lastTick: CFTimeInterval = 0
    private var lastBig: CFTimeInterval = 0
    private var lastCoin: CFTimeInterval = 0
    private var lastCaption: CFTimeInterval = 0

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "h:mm a"
        return f
    }()

    private static let shortDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMM d"
        return f
    }()

    var moneyText: String { "$" + Int(money.rounded()).formatted() }
    var titleLine: String { events.isEmpty ? "ORBIT · day one" : "ORBIT · \(firstDate) to today" }
    var noMoneyYet: Bool { !events.contains(where: { $0.kind == .money && $0.amount > 0 }) }

    // MARK: lifecycle

    func appear() {
        alive = true
        guard !loaded else { return }
        loaded = true
        loadLog()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)     // let the first frames (and shaders) settle, then roll
            guard let self, self.alive, self.phase == .ready, !self.recording else { return }
            self.play()
        }
    }

    func stop() {
        alive = false
        link?.invalidate()
        link = nil
        let rec = RPScreenRecorder.shared()
        if rec.isRecording { rec.stopRecording { _, _ in } }
        recording = false
    }

    func play() {
        guard alive else { return }
        link?.invalidate()
        link = nil
        rewind()
        stage.startCamera()
        withAnimation(.easeOut(duration: 0.4)) { phase = .playing }
        startedAt = CACurrentMediaTime()
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        SoundFX.shared.play(.whoosh, volume: 0.5)
    }

    /// Hide the buttons, start ReplayKit, play; when the title card has been up a few seconds, hand over the video.
    func recordAndShare() {
        guard alive, !recording else { return }
        let rec = RPScreenRecorder.shared()
        guard rec.isAvailable else { play(); return }
        link?.invalidate()
        link = nil
        recording = true                       // the buttons leave before the first recorded frame
        rewind()
        withAnimation(.easeOut(duration: 0.3)) { phase = .ready }
        rec.isMicrophoneEnabled = false
        rec.startRecording { @Sendable [weak self] error in
            let ok = error == nil
            Task { @MainActor in
                guard let self else { return }
                if !ok { self.recording = false }    // declined or failed: just play
                self.play()
            }
        }
    }

    private func finishRecording() {
        RPScreenRecorder.shared().stopRecording { @Sendable [weak self] preview, _ in
            Task { @MainActor in
                guard let self else { return }
                self.recording = false
                guard let preview, self.alive else { return }
                preview.previewControllerDelegate = self
                TimelapseDirector.topController()?.present(preview, animated: true)
            }
        }
    }

    nonisolated func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
        Task { @MainActor in previewController.dismiss(animated: true) }
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        var top = scene?.keyWindow?.rootViewController
        while let shown = top?.presentedViewController { top = shown }
        return top
    }

    // MARK: schedule

    /// Events get a playback second: half by order (no dead air), half by real time (bursts still read as bursts).
    private func loadLog() {
        let list = TimelapseLog.all
        events = list
        var out: [TimelapseShot] = []
        let n = list.count
        if n > 0 {
            let t0 = list[0].time.timeIntervalSince1970
            let span = list[n - 1].time.timeIntervalSince1970 - t0
            var spare = 0
            for (i, e) in list.enumerated() {
                let rank = n > 1 ? Double(i) / Double(n - 1) : 0
                let tf = span > 0 ? (e.time.timeIntervalSince1970 - t0) / span : rank
                let f = n > 1 ? 0.55 * rank + 0.45 * tf : 0.25
                var lat = TimelapsePath.home.lat
                var lon = TimelapsePath.home.lon
                if let a = e.lat, let b = e.lon, a.isFinite, b.isFinite, abs(a) <= 90, abs(b) <= 180 {
                    lat = a
                    lon = b
                } else {
                    // No place: Roseburg, fanned out in a sunflower spiral so the pings don't stack on one pixel.
                    let r = 0.09 * Double(spare % 48).squareRoot()
                    let ang = Double(spare) * 2.39996
                    lat += r * sin(ang)
                    lon += r * cos(ang) / cos(lat * .pi / 180)
                    spare += 1
                }
                out.append(TimelapseShot(at: TimelapsePath.eventsStart + TimelapsePath.eventsSpan * f, event: e, lat: lat, lon: lon))
            }
        }
        shots = out
        keys = out.map { (at: $0.at, date: $0.event.time) }
        let today = max(Date(), list.last?.time ?? Date())
        keys.append((at: TimelapsePath.finaleAt, date: today))
        if let f = list.first?.time {
            let cal = Calendar.current
            let sameYear = cal.component(.year, from: f) == cal.component(.year, from: Date())
            firstDate = (sameYear ? Self.shortDay : Self.dayFormat).string(from: f)
        } else {
            firstDate = ""
        }
        keyIndex = 0
        let d = dateAt(0)
        dateText = Self.dayFormat.string(from: d).uppercased()
        timeText = Self.timeFormat.string(from: d)
    }

    private func rewind() {
        stage.reset()
        cursor = 0
        keyIndex = 0
        impacts.removeAll()
        finaled = false
        towns = 0
        sites = 0
        calls = 0
        yeses = 0
        walkins = 0
        money = 0
        moneyTarget = 0
        latest = nil
        progress = 0
        let d = dateAt(0)
        dateText = Self.dayFormat.string(from: d).uppercased()
        timeText = Self.timeFormat.string(from: d)
    }

    private func dateAt(_ t: Double) -> Date {
        guard let first = keys.first else { return Date() }
        if t <= first.at { return first.date }
        if keyIndex >= keys.count { keyIndex = 0 }
        while keyIndex + 1 < keys.count && keys[keyIndex + 1].at <= t { keyIndex += 1 }
        guard keyIndex + 1 < keys.count else { return keys[keys.count - 1].date }
        let a = keys[keyIndex], b = keys[keyIndex + 1]
        let k = b.at > a.at ? (t - a.at) / (b.at - a.at) : 1
        return a.date.addingTimeInterval(b.date.timeIntervalSince(a.date) * k)
    }

    // MARK: the clock

    @objc private func tick(_ l: CADisplayLink) {
        let t = CACurrentMediaTime() - startedAt
        var fired = 0
        while cursor < shots.count && shots[cursor].at <= t {
            fire(shots[cursor], at: t, visual: fired < 4)      // a burst still counts every event, draws at most 4 a frame
            fired += 1
            cursor += 1
        }
        while let hit = impacts.first, hit.at <= t {
            impacts.removeFirst()
            moneyTarget += hit.amount
            let now = CACurrentMediaTime()
            if now - lastCoin > 0.15 {
                lastCoin = now
                SoundFX.shared.play(.coin, volume: 0.85)
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        }
        if money < moneyTarget {
            let gap = moneyTarget - money
            money = gap < 1 ? moneyTarget : money + max(1, gap * 0.12)
        }
        let p = min(1, t / TimelapsePath.finaleAt)
        if p != progress { progress = p }
        let d = dateAt(t)
        let day = Self.dayFormat.string(from: d).uppercased()
        if day != dateText { withAnimation(.easeOut(duration: 0.25)) { dateText = day } }
        let clock = Self.timeFormat.string(from: d)
        if clock != timeText { timeText = clock }
        stage.setScale(TimelapsePath.size(at: t))
        if !finaled && t >= TimelapsePath.finaleAt { finale() }
        if t >= TimelapsePath.endAt { end() }
    }

    private func fire(_ shot: TimelapseShot, at t: Double, visual: Bool) {
        let e = shot.event
        stage.spawn(e.kind, lat: shot.lat, lon: shot.lon, size: TimelapsePath.size(at: t), visual: visual)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
            switch e.kind {
            case .scout: towns += 1
            case .site: sites += 1
            case .call: calls += 1
            case .yes: yeses += 1
            case .walkin: walkins += 1
            case .money: break
            }
        }
        if e.kind == .money { impacts.append((at: shot.at + 0.6, amount: e.amount.isFinite ? max(0, e.amount) : 0)) }
        let now = CACurrentMediaTime()
        if now - lastCaption > 0.16 || e.kind == .yes || e.kind == .money {
            lastCaption = now
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { latest = e }
        }
        switch e.kind {
        case .yes:
            if now - lastBig > 0.25 {
                lastBig = now
                SoundFX.shared.play(.success, volume: 0.85)
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        case .money:
            break                                  // the coin lands with the meteor (see tick)
        default:
            if now - lastTick > 0.055 {
                lastTick = now
                let rise = Float(0.9 + 0.7 * min(1, t / TimelapsePath.finaleAt))   // ticks climb as the empire grows
                SoundFX.shared.play(e.kind == .call ? .tap : .tick, volume: e.kind == .site ? 0.6 : 0.45,
                                    pitch: e.kind == .walkin ? rise * 0.8 : rise)
                UIImpactFeedbackGenerator(style: e.kind == .site ? .medium : .light).impactOccurred(intensity: 0.6)
            }
        }
    }

    private func finale() {
        finaled = true
        for hit in impacts { moneyTarget += hit.amount }
        impacts.removeAll()
        stage.finale()
        SoundFX.shared.play(.swell, volume: 0.9)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeOut(duration: 0.9)) { phase = .finale }
    }

    private func end() {
        link?.invalidate()
        link = nil
        money = moneyTarget
        if recording { finishRecording() }
    }
}

// MARK: - The screen

/// Full-screen Empire Timelapse. Plays itself on open; "Record & share" records a clean take with ReplayKit.
struct TimelapseView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var director = TimelapseDirector()

    init() {}

    var body: some View {
        ZStack {
            TimelapseSceneView(stage: director.stage)
                .ignoresSafeArea()
            TimelapseOverlay(director: director) { dismiss() }
        }
        .background(Color.holoVoid.ignoresSafeArea())
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .onAppear { director.appear() }
        .onDisappear { director.stop() }
    }
}

struct TimelapseSceneView: UIViewRepresentable {
    let stage: TimelapseStage

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(red: 0.012, green: 0.012, blue: 0.035, alpha: 1)      // holo void
        v.antialiasingMode = .multisampling4X
        v.preferredFramesPerSecond = 60
        v.rendersContinuously = true
        v.isPlaying = true
        v.isUserInteractionEnabled = false
        v.scene = stage.build()
        v.pointOfView = stage.camNode
        return v
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}

struct TimelapseOverlay: View {
    @ObservedObject var director: TimelapseDirector
    var close: () -> Void

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                counters
                    .padding(.top, 14)
                    .opacity(director.phase == .finale ? 0 : 1)
                Spacer(minLength: 0)
                ticker
                    .opacity(director.phase == .finale ? 0 : 1)
                progressLine
                if !director.recording {
                    controls.transition(.opacity)
                }
            }
            if director.phase == .finale {
                card
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 108)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.35), value: director.recording)
        .animation(.easeOut(duration: 0.6), value: director.phase)
    }

    // MARK: HUD

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HoloLabel("Empire timelapse", tint: .holoIce)
                // the date ticks every frame of the replay: gradient light, no shadow on it
                Text(director.dateText.isEmpty ? " " : director.dateText)
                    .font(.system(size: 31, weight: .ultraLight, design: .rounded))
                    .monospacedDigit()
                    .tracking(2)
                    .foregroundStyle(Holo.title)
                    .contentTransition(.numericText())
                Text(director.timeText)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.holoLilac.opacity(0.7))
            }
            Spacer()
            if !director.recording {
                VerticalsOrbClose(label: "Close the timelapse", action: close)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var counters: some View {
        HStack(spacing: 6) {
            chip("TOWNS", "\(director.towns)", .holoBlue)
            chip("SITES", "\(director.sites)", .holoBlue)
            chip("CALLS", "\(director.calls)", .holoLilac)
            chip("YES", "\(director.yeses)", .roseGold)
            chip("EARNED", director.moneyText, .roseGold)
        }
        .padding(.horizontal, 14)
    }

    private func chip(_ label: String, _ value: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(c)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Color.holoLilac.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .holoGlass(14, tint: c)
    }

    @ViewBuilder private var ticker: some View {
        if let e = director.latest {
            HStack(spacing: 12) {
                Image(systemName: e.kind.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background {
                        ZStack {
                            Circle().fill(Holo.orbFill(e.kind.tint, active: true))
                            Circle().strokeBorder(Holo.rim, lineWidth: 0.8)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.headline)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(2)
                        .foregroundStyle(e.kind.tint)
                    Text(e.label.isEmpty ? "Roseburg" : e.label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .holoGlass(18, tint: e.kind.tint)
            .padding(.horizontal, 16)
            .id(e.id)
            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
        } else if director.events.isEmpty {
            Text("Scout your first town. It lands here.")
                .font(.callout)
                .foregroundStyle(Color.holoIce.opacity(0.8))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .holoGlass(18)
        }
    }

    private var progressLine: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.holoViolet.opacity(0.2))
                Capsule()
                    .fill(LinearGradient(colors: [Color.holoViolet, Color.holoLilac, Color.holoIce], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(2, g.size.width * CGFloat(director.progress)))
            }
        }
        .frame(height: 2)
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, director.recording ? 26 : 12)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                director.play()
            } label: {
                Label("Replay", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .holoGlass(24)
            }
            .buttonStyle(PressScale())
            Button {
                Haptics.tap()
                director.recordAndShare()
            } label: {
                Label("Record & share", systemImage: "record.circle")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .verticalsCrystalCapsule()
            }
            .buttonStyle(PressScale())
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    // MARK: title card

    private var card: some View {
        VStack(spacing: 16) {
            HoloLabel("Empire timelapse", tint: .holoIce)
            Text(director.titleLine)
                .font(.system(size: 25, weight: .ultraLight))
                .tracking(1.5)
                .foregroundStyle(Holo.title)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            HStack(spacing: 6) {
                total("TOWNS", "\(director.towns)", .holoBlue)
                total("SITES", "\(director.sites)", .holoBlue)
                total("CALLS", "\(director.calls)", .holoLilac)
            }
            HStack(spacing: 6) {
                total("YES", "\(director.yeses)", .roseGold)
                total("EARNED", director.moneyText, .roseGold)
                if director.walkins > 0 {
                    total("WALK-INS", "\(director.walkins)", TimelapseKind.walkin.tint)
                }
            }
            Rectangle()
                .fill(LinearGradient(colors: [.clear, Color.holoLilac.opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing))
                .frame(height: 0.7)
            Text("See the money around you.")
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(Holo.title)
            if director.noMoneyYet {
                Text("Next: the first $500 site.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.roseGold.opacity(0.85))
            }
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .holoGlass(28, tint: .holoViolet)
        .padding(.horizontal, 20)
    }

    private func total(_ label: String, _ value: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(c)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(Color.holoLilac.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
    }
}
