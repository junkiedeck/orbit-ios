import SceneKit
import SwiftUI
import UIKit
import simd

// MARK: - ORBIT's home: Earth at night (NASA Black Marble city lights, public domain) under a soft key light, a two-layer
// atmosphere, the ORBIT ring of flowing light with its gold money satellite, money arcs flowing home to Roseburg, a swarm
// of equations, glowing beacons where the money is, and a deep sky with drifting stars and the odd shooting star.
// First frame: the equations converge from deep space, the planet forms with a shockwave, then the ring and arcs draw in.
// ORBIT HOLO (mood board panel 5): the planet is a violet-blue hologram floating over a glowing pedestal, inside three
// thin tilted orbit lines with a small moon riding one of them.
//
// 60 fps on an iPhone 16e: each family of lines (grid, arcs, ring) is one tube geometry and one draw call, the bright
// stars are one point cloud, and everything that moves on its own (flow, pulses, twinkle) runs in a shader off scn_frame.time.
// The pedestal and the orbit lines add ~15 small nodes; the only thing they ask of the CPU is a few SCNAction rotations.
// ORBIT HOLO cinema (2026-11-28): HDR bloom (2 iterations, a touch of colour fringe and vignette), emissive pieces lit
// at 2-4x so they bloom, a glossy black floor (SCNFloor, half-res reflection of only the planet, rings and pedestal),
// SceneKit-simulated star dust, MSAA 2x. The resting camera looks a little down so the planet sits high with its
// pedestal and the floor above the dock; the pitch eases to level as a dive falls in, so dives still land square.

struct GlobeMarker: Hashable {
    var lat: Double
    var lon: Double
    var color: UIColor
    var size: Float = 0.012
    var pulse: Bool = false
}

/// lat/lon in degrees -> a point on a sphere of radius r. Lon 0 faces +Z (the camera), east is +X, north is +Y.
/// EarthGeometry builds its texture coordinates from the same formula, so markers always sit on the right city.
func globePoint(lat: Double, lon: Double, r: Float) -> SCNVector3 {
    let la = lat * .pi / 180, lo = lon * .pi / 180
    return SCNVector3(Float(cos(la) * sin(lo)) * r, Float(sin(la)) * r, Float(cos(la) * cos(lo)) * r)
}

enum EarthGeometry {
    /// A UV sphere whose texture mapping we control (u = longitude, v = latitude, equirectangular).
    static func make(rings: Int = 72, segments: Int = 144) -> SCNGeometry {
        var pos: [SCNVector3] = []
        var uv: [CGPoint] = []
        pos.reserveCapacity((rings + 1) * (segments + 1))
        for i in 0...rings {
            let v = Double(i) / Double(rings)
            for j in 0...segments {
                let u = Double(j) / Double(segments)
                pos.append(globePoint(lat: 90 - v * 180, lon: u * 360 - 180, r: 1))
                uv.append(CGPoint(x: u, y: v))
            }
        }
        var idx: [UInt32] = []
        idx.reserveCapacity(rings * segments * 6)
        let w = UInt32(segments + 1)
        for i in 0..<UInt32(rings) {
            for j in 0..<UInt32(segments) {
                let a = i * w + j, b = a + w
                idx += [a, b, a + 1, b, b + 1, a + 1]          // counter-clockwise seen from outside
            }
        }
        let el = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: pos),
                                     SCNGeometrySource(textureCoordinates: uv)], elements: [el])
    }
}

/// Thin glowing tubes (the ORBIT ring, money arcs, the grid, the home beam) built into ONE geometry, so a whole family
/// of lines costs one draw call. Texture u runs 0...1 along each tube; v carries a per-tube value (an arc's pulse phase).
struct GlobeTubeMesh {
    private var pos: [SCNVector3] = []
    private var nrm: [SCNVector3] = []
    private var uv: [CGPoint] = []
    private var idx: [UInt32] = []

    init() {}

    /// One tube through `path` (2+ points). For a closed loop, repeat the first point at the end and pass closed: true.
    /// `width(u)` is the pipe radius at u in 0...1.
    mutating func add(_ path: [simd_float3], closed: Bool = false, sides: Int = 5, v: Float = 0, width: (Float) -> Float) {
        let n = path.count
        guard n >= 2, sides >= 3 else { return }
        let base = UInt32(pos.count)
        let ring = UInt32(sides + 1)
        for i in 0..<n {
            let u = Float(i) / Float(n - 1)
            let prev: simd_float3 = i > 0 ? path[i - 1] : (closed ? path[n - 2] : path[i])
            let next: simd_float3 = i < n - 1 ? path[i + 1] : (closed ? path[1] : path[i])
            var t: simd_float3 = next - prev
            if simd_length(t) < 1e-6 { t = simd_float3(0, 0, 1) }
            t = simd_normalize(t)
            let p = path[i]
            let radial: simd_float3 = simd_length(p) > 1e-5 ? simd_normalize(p) : simd_float3(0, 1, 0)
            var side: simd_float3 = simd_cross(t, radial)
            if simd_length(side) < 1e-4 { side = simd_cross(t, simd_float3(0, 1, 0)) }
            if simd_length(side) < 1e-4 { side = simd_cross(t, simd_float3(1, 0, 0)) }
            side = simd_normalize(side)
            let up: simd_float3 = simd_cross(t, side)
            let w = width(u)
            for k in 0...sides {
                let a = Float(k) / Float(sides) * 2 * Float.pi
                let d: simd_float3 = side * cos(a) + up * sin(a)
                let q: simd_float3 = p + d * w
                pos.append(SCNVector3(q.x, q.y, q.z))
                nrm.append(SCNVector3(d.x, d.y, d.z))
                uv.append(CGPoint(x: CGFloat(u), y: CGFloat(v)))
            }
        }
        for i in 0..<UInt32(n - 1) {
            for k in 0..<UInt32(sides) {
                let a = base + i * ring + k, b = a + ring
                idx += [a, a + 1, b, b, a + 1, b + 1]
            }
        }
    }

    func geometry() -> SCNGeometry {
        let el = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm),
                                     SCNGeometrySource(textureCoordinates: uv)], elements: [el])
    }
}

/// Lets SwiftUI drive the camera (dive into a town before Scout's map opens, rise back after).
final class GlobeController: ObservableObject {
    weak var rig: GlobeView.Rig?
    func dive(lat: Double, lon: Double, then: @escaping () -> Void) {
        guard let rig else { then(); return }
        rig.dive(lat: lat, lon: lon, then: then)
    }
    func rise() { rig?.rise() }
    /// Stop drawing the planet while a full-screen screen covers it (battery + frame time for that screen).
    func setPaused(_ paused: Bool) { rig?.setPaused(paused) }

    /// A one-shot effect (GlobeFX) on the planet: it rides the surface with the markers and turns with it.
    func play(_ node: SCNNode) { rig?.play(node) }

    /// The money moment: the planet turns home and a gold meteor lands on Roseburg with "+$amount".
    func celebrate(amount: Double) {
        guard let rig else { return }
        rig.turnHome()
        rig.play(GlobeFX.meteor(lat: GlobeView.Rig.home.lat, lon: GlobeView.Rig.home.lon, amount: amount))
        GlobeFX.meteorSound()
    }
}

struct GlobeView: UIViewRepresentable {
    var markers: [GlobeMarker]
    var controller: GlobeController? = nil
    var onLaunched: () -> Void = {}
    var onPick: (Double, Double) -> Void = { _, _ in }

    func makeCoordinator() -> Rig { Rig() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling2X       // 4x cost a third of the frame with HDR bloom and the floor
        v.preferredFramesPerSecond = 60
        v.isPlaying = true
        v.rendersContinuously = true
        v.scene = context.coordinator.build()
        v.pointOfView = context.coordinator.camNode
        context.coordinator.attach(v)
        controller?.rig = context.coordinator
        context.coordinator.onPick = onPick
        context.coordinator.launch(onLaunched)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.onPick = onPick
        context.coordinator.setMarkers(markers)
    }

    final class Rig: NSObject {
        let camNode = SCNNode()
        private let tilt = SCNNode()           // pitch (around X)
        private let spin = SCNNode()           // yaw (around Y); holds the planet and everything on it
        private let earth = SCNNode()
        private let atmosphere = SCNNode()     // inner layer: a shell that lights up at the limb
        private let halo = SCNNode()           // outer layer: a soft glow behind the limb
        private let swarm = SCNNode()
        private let markerRoot = SCNNode()
        private let living = LivingEarthLayer()
        private let arcs = SCNNode()           // money flowing home to Roseburg
        private let beam = SCNNode()           // gold light standing out of home
        private let ringRoot = SCNNode()       // the ORBIT ring and its money satellite, and the holo orbit lines
        private let pedestal = SCNNode()       // the holographic stand under the planet (stays still while it turns)
        private let satPivot = SCNNode()
        private let satellite = SCNNode()
        private let farSky = SCNNode()         // slow auto drift
        private let farSkyPan = SCNNode()      // follows your finger a little (parallax)
        private let nearSky = SCNNode()
        private let nearSkyPan = SCNNode()
        private let fx = SCNNode()             // one-shot effects (the launch shockwave)
        private let floorNode = SCNNode()      // the glossy black floor under the pedestal
        private let dust = SCNNode()           // star dust drifting around the planet
        private var dustSystem: SCNParticleSystem?
        private var ringMat: SCNMaterial?
        private var arcMat: SCNMaterial?
        private var arcDots: [SCNNode] = []    // the cities the arcs land on
        private var shown: [GlobeMarker] = []
        private weak var view: SCNView?

        func setPaused(_ paused: Bool) {
            living.paused = paused
            guard let v = view else { return }
            v.rendersContinuously = !paused
            v.isPlaying = !paused
        }
        var onPick: (Double, Double) -> Void = { _, _ in }

        static let restZ: Float = 5.0          // a little further out: room for the pedestal and the floor under the planet
        private var camZ: Float = Rig.restZ
        private var pinchStart: Float = Rig.restZ

        /// How far the resting camera looks down (radians). It scales with the distance (aim()), so it is 0 at a dive's end.
        private static let lookDown: Float = 0.16
        /// Where a dive's fall stops (just above the surface).
        private static let diveZ: Float = 1.08
        /// The glossy floor's height: just under the pedestal (-1.28), so the pedestal's light pool sits on it.
        private static let floorY: Float = -1.295
        /// categoryBitMask bit for what the floor mirrors (LivingEarth's sun light uses bit 3).
        static let reflectMask = 1 << 5
        /// Star dust births per second (about 110 alive at once).
        private static let dustRate: CGFloat = 24

        // Home: Roseburg, Oregon. The globe turns to face it after the launch sequence.
        static let home = (lat: 43.2165, lon: -123.3417)

        /// Where the money arcs land: Portland, Seattle, San Francisco, Los Angeles, Boise, Denver, Austin, Chicago,
        /// New York, London.
        private static let cities: [(lat: Double, lon: Double)] = [
            (45.5152, -122.6784), (47.6062, -122.3321), (37.7749, -122.4194), (34.0522, -118.2437), (43.6150, -116.2023),
            (39.7392, -104.9903), (30.2672, -97.7431), (41.8781, -87.6298), (40.7128, -74.0060), (51.5074, -0.1278)]

        private static let gold = UIColor(red: 1.0, green: 0.8, blue: 0.45, alpha: 1)

        // ORBIT HOLO: HoloKit's violet, electric blue, lilac and ice, as UIColors for SceneKit
        private static let violet = UIColor(red: 0.56, green: 0.40, blue: 1.0, alpha: 1)
        private static let electric = UIColor(red: 0.36, green: 0.50, blue: 1.0, alpha: 1)
        private static let lilac = UIColor(red: 0.77, green: 0.68, blue: 1.0, alpha: 1)
        private static let ice = UIColor(red: 0.80, green: 0.89, blue: 1.0, alpha: 1)

        func build() -> SCNScene {
            let scene = SCNScene()
            scene.background.contents = UIColor.black

            let cam = SCNCamera()
            cam.fieldOfView = 38
            cam.projectionDirection = .horizontal     // portrait phone: the planet fits the width with room around it
            cam.zNear = 0.05
            cam.zFar = 120
            cam.wantsHDR = true                    // city lights, rings, moons and pulses are lit past 1.0 and bloom for real
            cam.bloomIntensity = 1.2
            cam.bloomThreshold = 0.55
            cam.bloomBlurRadius = 12
            cam.bloomIterationCount = 2
            cam.colorFringeStrength = 0.35         // a subtle lens fringe at the edges
            cam.colorFringeIntensity = 0.5
            cam.wantsExposureAdaptation = false
            cam.vignettingIntensity = 0.7
            cam.vignettingPower = 0.9
            camNode.camera = cam
            camNode.position = SCNVector3(0, 0, camZ)
            aim()
            scene.rootNode.addChildNode(camNode)

            scene.rootNode.addChildNode(sky())
            scene.rootNode.addChildNode(shootingStars())
            buildFloor()
            scene.rootNode.addChildNode(floorNode)
            scene.rootNode.addChildNode(tilt)
            tilt.addChildNode(spin)

            // The planet: night lights that breathe, a soft key light from the upper left, a sun glint and a blue rim.
            earth.geometry = EarthGeometry.make()
            earth.geometry?.materials = [earthMaterial()]
            spin.addChildNode(earth)
            spin.addChildNode(living.build())       // the real sun, live quakes, the live ISS

            // Atmosphere, inner layer: a slightly larger shell that glows just outside the limb, brighter on the lit side.
            let shell = SCNSphere(radius: 1.07)
            shell.segmentCount = 96
            shell.materials = [shaded(Self.atmosphereShader, texcoords: false)]
            atmosphere.geometry = shell
            atmosphere.renderingOrder = 10
            tilt.addChildNode(atmosphere)          // doesn't need to turn with the planet

            // Atmosphere, outer layer: a soft halo that fades into space.
            let glowPlane = SCNPlane(width: 3.8, height: 3.8)
            glowPlane.materials = [sprite(Self.haloImage, glow: 0.75)]
            halo.geometry = glowPlane
            halo.constraints = [SCNBillboardConstraint()]
            halo.renderingOrder = 9
            tilt.addChildNode(halo)

            spin.addChildNode(grid())
            spin.addChildNode(arcs)
            buildArcs()
            spin.addChildNode(markerRoot)
            markerRoot.addChildNode(beacon(lat: Self.home.lat, lon: Self.home.lon))

            scene.rootNode.addChildNode(pedestal)
            buildPedestal()
            scene.rootNode.addChildNode(ringRoot)
            buildRing()
            buildOrbits()
            scene.rootNode.addChildNode(swarm)
            buildSwarm()
            scene.rootNode.addChildNode(dust)
            buildDust()
            scene.rootNode.addChildNode(fx)

            // what the glossy floor mirrors: the planet, its atmosphere, the rings and the pedestal (not the sky, the
            // equations or the dust, which would only cost a second render)
            // (the geometry-less parents carry the bit too, so it holds even if a filter looked up the tree)
            for n in [earth, atmosphere, halo, tilt, spin, scene.rootNode] { n.categoryBitMask |= Rig.reflectMask }
            Rig.markReflective(pedestal)
            Rig.markReflective(ringRoot)
            return scene
        }

        private static func markReflective(_ n: SCNNode) {
            n.categoryBitMask |= Rig.reflectMask
            for c in n.childNodes { Rig.markReflective(c) }
        }

        /// The resting camera looks down a little, so the planet sits high on screen with its pedestal and the glossy
        /// floor between it and the dock. The pitch scales with the distance: a dive (falling to diveZ) ends level and
        /// square on its town, a rise brings the pitch back, and a pinch in flattens it.
        private func aim() {
            let k: Float = max(0, min(1, (camZ - Rig.diveZ) / (Rig.restZ - Rig.diveZ)))
            camNode.eulerAngles = SCNVector3(-Rig.lookDown * k, 0, 0)
        }

        /// The glossy black floor (mood board): a dark mirror at half resolution that reflects only `reflectMask`
        /// nodes, fading with height, so the rings and the pedestal glow twice and the planet hangs over its reflection.
        private func buildFloor() {
            let f = SCNFloor()
            f.reflectivity = 0.25
            f.reflectionResolutionScaleFactor = 0.5
            f.reflectionFalloffStart = 0
            f.reflectionFalloffEnd = 2.4
            f.reflectionCategoryBitMask = Rig.reflectMask
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = UIColor(red: 0.010, green: 0.010, blue: 0.026, alpha: 1)
            f.materials = [m]
            floorNode.geometry = f
            floorNode.position = SCNVector3(0, Rig.floorY, 0)
            floorNode.renderingOrder = -50         // after the sky (it hides the stars below the horizon), before the rest
        }

        /// Star dust: soft sparks born in a ball around the planet that drift, twinkle out and are replaced, additive
        /// so the bright ones bloom. SceneKit simulates them (no Swift per frame); the ball turns once every 140 s.
        private func buildDust() {
            let p = SCNParticleSystem()
            p.particleImage = Rig.sparkImage
            p.emitterShape = SCNSphere(radius: 2.0)
            p.birthLocation = .volume
            p.birthRate = Rig.dustRate
            p.warmupDuration = 4
            p.loops = true
            p.birthDirection = .random
            p.particleVelocity = 0.03
            p.particleVelocityVariation = 0.025
            p.particleLifeSpan = 4.5
            p.particleLifeSpanVariation = 1.5
            p.particleSize = 0.016
            p.particleSizeVariation = 0.012
            p.particleColor = Rig.ice
            p.particleColorVariation = SCNVector4(0.08, 0.25, 0.2, 0.3)
            p.blendMode = .additive
            p.isLightingEnabled = false
            p.isLocal = true
            let twinkle = CAKeyframeAnimation()
            let levels: [NSNumber] = [NSNumber(value: 0.0), NSNumber(value: 1.0), NSNumber(value: 0.35),
                                      NSNumber(value: 0.95), NSNumber(value: 0.0)]
            let times: [NSNumber] = [NSNumber(value: 0.0), NSNumber(value: 0.18), NSNumber(value: 0.5),
                                     NSNumber(value: 0.72), NSNumber(value: 1.0)]
            twinkle.values = levels
            twinkle.keyTimes = times
            p.propertyControllers = [.opacity: SCNParticlePropertyController(animation: twinkle)]
            dust.addParticleSystem(p)
            dustSystem = p
            dust.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 140)))
        }

        // MARK: launch sequence

        func launch(_ done: @escaping () -> Void) {
            tilt.scale = SCNVector3(0.001, 0.001, 0.001)
            // Hidden layers stay a hair above zero so their shaders compile on the first (black) frames, not mid-show.
            atmosphere.opacity = 0.001
            halo.opacity = 0.001
            ringRoot.opacity = 0.001
            pedestal.opacity = 0.001
            satellite.opacity = 0.001
            ringMat?.setValue(NSNumber(value: Float(0)), forKey: "orbitReveal")
            arcMat?.setValue(NSNumber(value: Float(0)), forKey: "orbitReveal")
            spin.eulerAngles.y = Float(Self.home.lon * .pi / 180) * -1 + .pi * 0.9   // start turned away, sweep in

            let grow = SCNAction.sequence([.wait(duration: 1.1),
                                           .customAction(duration: 1.5) { n, t in
                                               let k = Float(t / 1.5)
                                               let e = 1 - pow(1 - k, 3)
                                               n.scale = SCNVector3(e, e, e)
                                           }])
            tilt.runAction(grow)
            atmosphere.runAction(.sequence([.wait(duration: 1.9), .fadeIn(duration: 1.2)]))
            halo.runAction(.sequence([.wait(duration: 1.5), .fadeIn(duration: 1.6)]))
            pedestal.runAction(.sequence([.wait(duration: 1.5), .fadeIn(duration: 1.4)]))    // the stand lights up under it
            // turn to face home: lon L sits at the front when spin.y = -L; lift it to the centre with tilt.x = lat
            spin.runAction(.sequence([.wait(duration: 1.4),
                                      .rotateTo(x: 0, y: CGFloat(-Self.home.lon * .pi / 180), z: 0, duration: 2.6, usesShortestUnitArc: true)]))
            tilt.runAction(.sequence([.wait(duration: 1.4), .rotateTo(x: CGFloat(Self.home.lat * .pi / 180) * 0.75, y: 0, z: 0, duration: 2.6)]))

            // The equations converge from deep space. Each starts far out but never in front of the lens.
            for (i, orbit) in swarm.childNodes.enumerated() {
                guard let eq = orbit.childNodes.first else { continue }
                let rest = eq.simdPosition
                var start = orbit.simdConvertPosition(rest * 6, to: nil)
                start.y += Float.random(in: -2...2)
                start.z = min(start.z, -1.5)
                eq.simdPosition = orbit.simdConvertPosition(start, from: nil)
                eq.opacity = 0
                let fly = SCNAction.move(to: SCNVector3(rest.x, rest.y, rest.z), duration: 2.2)
                fly.timingMode = .easeOut
                eq.runAction(.sequence([.wait(duration: 0.05 * Double(i)), .group([fly, .fadeOpacity(to: 0.8, duration: 1.2)])]))
            }

            // The planet ignites: a white-violet shockwave, a bloom flash, a hit you can feel.
            shockwave(after: 1.25, to: 4.4, duration: 1.3, peak: 1.0)
            shockwave(after: 1.42, to: 3.0, duration: 1.7, peak: 0.45)
            bloomFlash(after: 1.25)

            // Then the ORBIT ring draws itself around the planet, the satellite lights, and the money arcs reach out.
            ringRoot.runAction(.sequence([.wait(duration: 2.15), .fadeIn(duration: 0.3)]))
            reveal(ringMat, on: ringRoot, after: 2.2, duration: 1.1)
            satellite.runAction(.sequence([.wait(duration: 2.9), .fadeIn(duration: 0.7)]))
            reveal(arcMat, on: arcs, after: 2.6, duration: 1.5)
            for d in arcDots {                     // each city lights up as its arc lands
                d.opacity = 0
                d.runAction(.sequence([.wait(duration: 3.5), .fadeIn(duration: 0.5)]))
            }

            SoundFX.shared.play(.swell, volume: 0.7)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { Haptics.ignite() }      // .power + the haptic hit
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { SoundFX.shared.play(.whoosh, volume: 0.35) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) { done() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.7) { SoundFX.shared.play(.coin, volume: 0.35) }
        }

        /// A camera-facing ring of light that bursts out of the planet's centre and fades.
        private func shockwave(after delay: TimeInterval, to size: CGFloat, duration: TimeInterval, peak: CGFloat) {
            let plane = SCNPlane(width: 2, height: 2)
            plane.materials = [sprite(Self.shockImage, glow: 1.0)]
            let n = SCNNode(geometry: plane)
            n.constraints = [SCNBillboardConstraint()]
            n.renderingOrder = 30
            n.scale = SCNVector3(0.25, 0.25, 0.25)
            n.opacity = 0
            fx.addChildNode(n)
            let grow = SCNAction.scale(to: size, duration: duration)
            grow.timingMode = .easeOut
            n.runAction(.sequence([.wait(duration: delay), .fadeOpacity(to: peak, duration: 0.06),
                                   .group([grow, .fadeOut(duration: duration)]), .removeFromParentNode()]))
        }

        /// Bloom spikes with the shockwave, then settles back.
        private func bloomFlash(after delay: TimeInterval) {
            guard let cam = camNode.camera else { return }
            let base = cam.bloomIntensity
            let flash = SCNAction.customAction(duration: 1.0) { _, t in
                let k = min(1, Float(t))
                let attack = min(1, k * 10)
                let fall = (1 - k) * (1 - k)
                cam.bloomIntensity = base + CGFloat(1.8 * attack * fall)
            }
            fx.runAction(.sequence([.wait(duration: delay), flash, .run { _ in cam.bloomIntensity = base }]))
        }

        /// Draws a ring/arc material in along its length (the shader's orbitReveal goes 0 -> 1.1).
        private func reveal(_ m: SCNMaterial?, on n: SCNNode, after delay: TimeInterval, duration: TimeInterval) {
            guard let m else { return }
            let span = Float(duration)
            let draw = SCNAction.customAction(duration: duration) { _, t in
                let k = min(1, Float(t) / span)
                let e = 1 - (1 - k) * (1 - k)
                m.setValue(NSNumber(value: e * 1.1), forKey: "orbitReveal")
            }
            let finish = SCNAction.run { _ in m.setValue(NSNumber(value: Float(1.1)), forKey: "orbitReveal") }
            n.runAction(.sequence([.wait(duration: delay), draw, finish]), forKey: "orbitReveal")
        }

        // MARK: dive

        /// Turn the planet so (lat, lon) faces you, then fall toward it; `then` runs as the surface fills the screen.
        func dive(lat: Double, lon: Double, then: @escaping () -> Void) {
            spin.removeAllActions()
            tilt.removeAllActions()
            let turn = SCNAction.rotateTo(x: 0, y: CGFloat(-lon * .pi / 180), z: 0, duration: 0.9, usesShortestUnitArc: true)
            turn.timingMode = .easeInEaseOut
            let lift = SCNAction.rotateTo(x: CGFloat(lat * .pi / 180), y: 0, z: 0, duration: 0.9)
            lift.timingMode = .easeInEaseOut
            spin.runAction(turn)
            tilt.runAction(lift)
            markerRoot.addChildNode(ripple(lat: lat, lon: lon))
            SoundFX.shared.play(.whoosh, volume: 0.8)
            // everything that floats above the surface fades as you fall, so nothing streaks past the lens
            // (the orbit lines ride ringRoot; the pedestal goes too, so only the planet is left in frame)
            for n in [ringRoot, swarm, arcs, beam, pedestal, dust] {
                n.runAction(.sequence([.wait(duration: 0.55), .fadeOut(duration: 0.45)]), forKey: "fade")
            }
            // no new dust; what is left is cleared before the camera reaches the dust ball (it would fill the lens)
            dustSystem?.birthRate = 0
            dust.runAction(.sequence([.wait(duration: 0.95), .run { [weak self] _ in self?.dustSystem?.reset() }]), forKey: "dustOff")
            // the pitch rides camZ (aim), so the camera levels out as it falls and ends looking straight at the town
            let fall = SCNAction.customAction(duration: 1.1) { [weak self] _, t in
                guard let self else { return }
                let k = Float(t / 1.1)
                let e = k * k * k                                  // slow start, fast finish
                self.camZ = Rig.restZ + (Rig.diveZ - Rig.restZ) * e
                self.camNode.position.z = self.camZ
                self.aim()
            }
            camNode.runAction(.sequence([.wait(duration: 0.75), fall]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.75) {
                Haptics.ignite()
                then()
            }
        }

        /// Back out to the whole planet (after Scout's map closes).
        func rise() {
            let from = camZ
            camNode.removeAllActions()
            camNode.runAction(.customAction(duration: 1.4) { [weak self] _, t in
                guard let self else { return }
                let k = Float(t / 1.4)
                let e = 1 - pow(1 - k, 3)
                self.camZ = from + (Rig.restZ - from) * e
                self.camNode.position.z = self.camZ
                self.aim()
            })
            for n in [ringRoot, swarm, arcs, beam, pedestal, dust] {
                n.runAction(.sequence([.wait(duration: 0.45), .fadeIn(duration: 0.9)]), forKey: "fade")
            }
            dust.removeAction(forKey: "dustOff")
            dustSystem?.birthRate = Rig.dustRate      // the dust is born again around the planet as you rise
        }

        // MARK: effects (GlobeFX hooks)

        /// Effects live next to the markers (setMarkers only clears nodes named "lead"), so they stay on their city.
        func play(_ node: SCNNode) { markerRoot.addChildNode(node) }

        /// Back to the resting view with Roseburg up front, as after the launch (e.g. before a money meteor lands).
        func turnHome(duration: TimeInterval = 0.9) {
            let turn = SCNAction.rotateTo(x: 0, y: CGFloat(-Self.home.lon * .pi / 180), z: 0, duration: duration, usesShortestUnitArc: true)
            turn.timingMode = .easeInEaseOut
            let lift = SCNAction.rotateTo(x: CGFloat(Self.home.lat * .pi / 180) * 0.75, y: 0, z: 0, duration: duration)
            lift.timingMode = .easeInEaseOut
            spin.runAction(turn, forKey: "turnHome")
            tilt.runAction(lift, forKey: "turnHome")
        }

        // MARK: interaction

        func attach(_ v: SCNView) {
            view = v
            v.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
            v.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
            v.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        }

        @objc private func pan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let d = g.translation(in: v)
            g.setTranslation(.zero, in: v)
            let k = Float(0.004) * camZ / Rig.restZ      // slower when zoomed in
            let dx = Float(d.x) * k, dy = Float(d.y) * k
            spin.eulerAngles.y += dx
            tilt.eulerAngles.x = max(-1.25, min(1.25, tilt.eulerAngles.x + dy))
            // the sky follows a little, the near stars more than the far ones: depth without moving the camera
            farSkyPan.eulerAngles.y += dx * 0.035
            nearSkyPan.eulerAngles.y += dx * 0.09
            farSkyPan.eulerAngles.x = max(-0.12, min(0.12, farSkyPan.eulerAngles.x + dy * 0.035))
            nearSkyPan.eulerAngles.x = max(-0.3, min(0.3, nearSkyPan.eulerAngles.x + dy * 0.09))
        }

        @objc private func pinch(_ g: UIPinchGestureRecognizer) {
            if g.state == .began { pinchStart = camZ }
            camZ = max(1.6, min(7, pinchStart / Float(g.scale)))
            camNode.position.z = camZ
            aim()
            // the ring, the equations and the dust float above the surface: fade them out before they reach the lens
            let f = CGFloat(max(0, min(1, (camZ - 2.0) / 1.1)))
            ringRoot.opacity = f
            swarm.opacity = f
            dust.opacity = f
            dustSystem?.birthRate = f > 0.5 ? Rig.dustRate : 0
            if f == 0 { dustSystem?.reset() }
        }

        @objc private func tap(_ g: UITapGestureRecognizer) {
            guard let v = view else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
            guard let h = hits.first(where: { $0.node === earth }) else { return }
            let p = h.localCoordinates
            let r = sqrt(p.x * p.x + p.y * p.y + p.z * p.z)
            guard r > 0 else { return }
            let lat = Double(asin(p.y / r)) * 180 / .pi
            let lon = Double(atan2(p.x, p.z)) * 180 / .pi
            Haptics.select()
            markerRoot.addChildNode(ripple(lat: lat, lon: lon))
            onPick(lat, lon)
        }

        // MARK: markers

        func setMarkers(_ ms: [GlobeMarker]) {
            guard ms != shown else { return }
            shown = ms
            markerRoot.childNodes.filter { $0.name == "lead" }.forEach { $0.removeFromParentNode() }
            for m in ms {
                let n = SCNNode(geometry: SCNSphere(radius: CGFloat(m.size)))
                n.geometry?.firstMaterial = glow(m.color, 3.0)
                n.position = globePoint(lat: m.lat, lon: m.lon, r: 1.004)
                n.name = "lead"
                n.renderingOrder = 20
                if m.pulse {
                    let pulseRing = SCNNode(geometry: SCNTorus(ringRadius: CGFloat(m.size) * 1.4, pipeRadius: CGFloat(m.size) * 0.12))
                    pulseRing.geometry?.firstMaterial = glow(m.color, 2.4)
                    pulseRing.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: simd_normalize(n.simdPosition))
                    pulseRing.renderingOrder = 20
                    pulseRing.runAction(.repeatForever(.sequence([.group([.scale(to: 2.6, duration: 1.6), .fadeOut(duration: 1.6)]),
                                                                  .group([.scale(to: 1, duration: 0), .fadeIn(duration: 0)])])))
                    n.addChildNode(pulseRing)
                }
                markerRoot.addChildNode(n)
            }
        }

        private func glow(_ c: UIColor, _ power: CGFloat) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = c
            m.emission.contents = c
            m.emission.intensity = power
            m.blendMode = .add
            m.writesToDepthBuffer = false
            return m
        }

        /// An additive glow from a painted image (halo, flare, shockwave, shooting star).
        private func sprite(_ img: UIImage, glow power: CGFloat) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = img
            m.emission.contents = img
            m.emission.intensity = power
            m.blendMode = .add
            m.writesToDepthBuffer = false
            return m
        }

        /// An additive glow whose colour comes from a fragment shader. With `texcoords` the diffuse is a (white) texture,
        /// which is what makes SceneKit hand the shader _surface.diffuseTexcoord.
        private func shaded(_ shader: String, texcoords: Bool = true, reveal: Bool = false, doubleSided: Bool = false) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .constant
            if texcoords {
                m.diffuse.contents = Self.white
            } else {
                m.diffuse.contents = UIColor.white
            }
            m.blendMode = .add
            m.writesToDepthBuffer = false
            m.isDoubleSided = doubleSided
            m.shaderModifiers = [.fragment: shader]
            if reveal { m.setValue(NSNumber(value: Float(0)), forKey: "orbitReveal") }
            return m
        }

        private func earthMaterial() -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .constant
            var lights = "float oTw = 1.0;"
            if let url = Bundle.main.url(forResource: "earth-night", withExtension: "jpg"), let img = UIImage(contentsOfFile: url.path) {
                m.diffuse.contents = img
                m.emission.contents = img
                m.emission.intensity = 2.0            // HDR: the earthShader keeps the dim lights dim, the cities bloom
                lights = Self.cityTwinkle          // reads the map's texture coordinates, so only with the real map
            } else {
                m.diffuse.contents = UIColor(red: 0.02, green: 0.04, blue: 0.09, alpha: 1)
            }
            m.diffuse.mipFilter = .linear
            m.emission.mipFilter = .linear
            m.shaderModifiers = [.fragment: "#pragma body\n" + lights + "\n" + Self.earthShader]
            return m
        }

        /// Home beacon: a gold point with a beam of light standing out of the planet and a ring that keeps pulsing.
        private func beacon(lat: Double, lon: Double) -> SCNNode {
            let root = SCNNode()
            let p = globePoint(lat: lat, lon: lon, r: 1)
            let up = simd_normalize(simd_float3(p.x, p.y, p.z))

            let dot = SCNNode(geometry: SCNSphere(radius: 0.011))
            dot.geometry?.firstMaterial = glow(Self.gold, 3.6)
            dot.simdPosition = up * 1.004
            dot.renderingOrder = 21
            root.addChildNode(dot)

            var mesh = GlobeTubeMesh()
            mesh.add([up * 1.002, up * 1.06, up * 1.16], sides: 6) { u in 0.0024 * (1 - 0.55 * u) }
            beam.geometry = mesh.geometry()
            beam.geometry?.materials = [shaded(Self.beamShader, doubleSided: true)]
            beam.renderingOrder = 21
            root.addChildNode(beam)

            let ring = SCNNode(geometry: SCNTorus(ringRadius: 0.014, pipeRadius: 0.0014))
            ring.geometry?.firstMaterial = glow(Self.gold, 3.0)
            ring.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: up)
            ring.simdPosition = up * 1.003
            ring.renderingOrder = 21
            ring.runAction(.repeatForever(.sequence([.group([.scale(to: 2.8, duration: 2.0), .fadeOut(duration: 2.0)]),
                                                     .group([.scale(to: 1, duration: 0), .fadeIn(duration: 0)])])))
            root.addChildNode(ring)
            return root
        }

        /// A one-shot ripple where you tapped the planet.
        private func ripple(lat: Double, lon: Double) -> SCNNode {
            let p = globePoint(lat: lat, lon: lon, r: 1)
            let up = simd_normalize(simd_float3(p.x, p.y, p.z))
            let ring = SCNNode(geometry: SCNTorus(ringRadius: 0.015, pipeRadius: 0.0016))
            ring.geometry?.firstMaterial = glow(Self.lilac, 3.0)
            ring.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: up)
            ring.simdPosition = up * 1.003
            ring.renderingOrder = 22
            ring.runAction(.sequence([.group([.scale(to: 5, duration: 1.1), .fadeOut(duration: 1.1)]), .removeFromParentNode()]))
            return ring
        }

        // MARK: the ORBIT ring

        /// The brand moment (the app icon): a tilted ring of flowing violet-blue light around the planet, with a gold money
        /// satellite riding it and a soft gold trail behind.
        private func buildRing() {
            let r: Float = 1.42
            let slant = SCNNode()                  // leans the ring on screen, like the icon
            slant.eulerAngles = SCNVector3(0, 0, 0.30)
            let tiltUp = SCNNode()                 // opens it toward you: you see the ring from just above
            tiltUp.eulerAngles = SCNVector3(0.36, 0, 0)
            ringRoot.addChildNode(slant)
            slant.addChildNode(tiltUp)

            var mesh = GlobeTubeMesh()
            mesh.add(Rig.circle(r, from: 0, to: 2 * Float.pi, steps: 360), closed: true, sides: 6) { _ in 0.0042 }
            let ring = SCNNode(geometry: mesh.geometry())
            let m = shaded(Self.ringShader, reveal: true, doubleSided: true)
            ring.geometry?.materials = [m]
            ring.renderingOrder = 15
            ringMat = m
            tiltUp.addChildNode(ring)

            tiltUp.addChildNode(satPivot)
            satPivot.addChildNode(satellite)
            let body = SCNNode()
            body.position = SCNVector3(r, 0, 0)
            satellite.addChildNode(body)
            let core = SCNNode(geometry: SCNSphere(radius: 0.017))
            core.geometry?.firstMaterial = glow(Self.gold, 3.6)
            core.renderingOrder = 16
            body.addChildNode(core)
            let flare = SCNNode(geometry: SCNPlane(width: 0.24, height: 0.24))
            flare.geometry?.firstMaterial = sprite(Self.flareImage, glow: 1.4)
            flare.constraints = [SCNBillboardConstraint()]
            flare.renderingOrder = 16
            body.addChildNode(flare)

            // the trail rides the ring just behind the satellite (it turns with the same pivot)
            var tail = GlobeTubeMesh()
            tail.add(Rig.circle(r, from: -0.62, to: 0, steps: 48), sides: 6) { u in 0.0016 + 0.0064 * u * u }
            let trail = SCNNode(geometry: tail.geometry())
            trail.geometry?.materials = [shaded(Self.trailShader, doubleSided: true)]
            trail.renderingOrder = 16
            satellite.addChildNode(trail)

            satPivot.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 16)))
        }

        // MARK: ORBIT HOLO: orbit lines and the pedestal

        /// Three thin orbit lines around the planet at different tilts (mood board: the crystal inside tilted rings),
        /// each opened toward you so its front passes under the planet and its back hides behind it. Something rides
        /// each one: a small glowing moon on the first, sparks on the others (a turning torus looks still on its own).
        /// They live under ringRoot, so they draw in at launch, fade out of a dive and fade when you pinch in.
        private func buildOrbits() {
            let lines: [(r: CGFloat, tip: Float, lean: Float, color: UIColor, power: CGFloat, period: TimeInterval)] = [
                (1.5, 0.70, -0.38, Self.violet.withAlphaComponent(0.6), 2.8, 34),
                (1.3, 1.02, 0.62, Self.ice.withAlphaComponent(0.42), 2.6, -26),
                (1.8, 0.42, 0.06, Self.electric.withAlphaComponent(0.5), 2.6, 52)]
            for (i, l) in lines.enumerated() {
                // tip the ring toward you (around X), then lean it on screen (around the view axis)
                let tipQ = simd_quatf(angle: l.tip, axis: simd_float3(1, 0, 0))
                let leanQ = simd_quatf(angle: l.lean, axis: simd_float3(0, 0, 1))
                let holder = SCNNode()
                holder.simdOrientation = leanQ * tipQ
                ringRoot.addChildNode(holder)

                let torus = SCNTorus(ringRadius: l.r, pipeRadius: 0.0028)
                torus.ringSegmentCount = 144
                torus.pipeSegmentCount = 5
                torus.firstMaterial = glow(l.color, l.power)
                let line = SCNNode(geometry: torus)
                line.renderingOrder = 15
                holder.addChildNode(line)

                // the moon is bright enough (emission > 1) for the camera's HDR bloom to give it its halo
                let isMoon = i == 0
                let riderShape = SCNSphere(radius: isMoon ? 0.03 : 0.011)
                riderShape.segmentCount = 16
                riderShape.firstMaterial = glow(isMoon ? Self.lilac : Self.ice, isMoon ? 3.6 : 3.4)
                let rider = SCNNode(geometry: riderShape)
                rider.position = SCNVector3(Float(l.r), 0, 0)
                rider.renderingOrder = 16
                line.addChildNode(rider)
                let lap: CGFloat = l.period > 0 ? .pi * 2 : -.pi * 2
                line.runAction(.repeatForever(.rotateBy(x: 0, y: lap, z: 0, duration: abs(l.period))))
            }
        }

        /// The holographic stand the planet floats over (mood board panel 5): a violet pool of light on the floor, a bright
        /// inner rim and a wide outer one, two segmented rings turning against each other, and a projector glow with a
        /// soft beam rising into the planet. It sits under the scene root, not the planet, so it stays still while the
        /// planet turns. The cards face +Z, which is always the camera (it only dollies along Z), so no billboards.
        private func buildPedestal() {
            pedestal.position = SCNVector3(0, -1.28, 0)

            let floorCard = SCNPlane(width: 3.0, height: 3.0)
            let floorMat = sprite(Self.pedestalImage, glow: 0.9)
            floorMat.isDoubleSided = true
            floorCard.materials = [floorMat]
            let floorNode = SCNNode(geometry: floorCard)
            floorNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)      // lie flat, facing up
            floorNode.renderingOrder = 8
            pedestal.addChildNode(floorNode)

            let rims: [(r: CGFloat, pipe: CGFloat, color: UIColor, power: CGFloat)] = [
                (0.52, 0.0055, Self.ice, 3.4),
                (1.32, 0.0042, Self.violet.withAlphaComponent(0.75), 2.8)]
            for rim in rims {
                let torus = SCNTorus(ringRadius: rim.r, pipeRadius: rim.pipe)
                torus.ringSegmentCount = 120
                torus.pipeSegmentCount = 5
                torus.firstMaterial = glow(rim.color, rim.power)
                let n = SCNNode(geometry: torus)
                n.renderingOrder = 8
                pedestal.addChildNode(n)
            }

            // segmented, so you can see them turn
            let bands: [(r: Float, count: Int, color: UIColor, power: CGFloat, period: TimeInterval)] = [
                (0.8, 3, Self.electric, 3.0, 46),
                (1.06, 5, Self.lilac.withAlphaComponent(0.8), 2.6, -64)]
            for b in bands {
                var mesh = GlobeTubeMesh()
                let step = 2 * Float.pi / Float(b.count)
                for k in 0..<b.count {
                    let a0 = Float(k) * step
                    mesh.add(Rig.circle(b.r, from: a0, to: a0 + step * 0.78, steps: 36), sides: 4) { _ in 0.0034 }
                }
                let n = SCNNode(geometry: mesh.geometry())
                n.geometry?.materials = [glow(b.color, b.power)]
                n.renderingOrder = 8
                let lap: CGFloat = b.period > 0 ? .pi * 2 : -.pi * 2
                n.runAction(.repeatForever(.rotateBy(x: 0, y: lap, z: 0, duration: abs(b.period))))
                pedestal.addChildNode(n)
            }

            // concentric hairlines across the stand (mood board: the glowing concentric pedestal rings), one draw call
            var hair = GlobeTubeMesh()
            let hairRadii: [Float] = [0.3, 0.41, 0.66, 0.93, 1.19, 1.46]
            for r in hairRadii {
                hair.add(Rig.circle(r, from: 0, to: 2 * Float.pi, steps: 120), closed: true, sides: 4) { _ in 0.0016 }
            }
            let hairNode = SCNNode(geometry: hair.geometry())
            hairNode.geometry?.materials = [glow(Self.lilac.withAlphaComponent(0.5), 2.4)]
            hairNode.renderingOrder = 8
            pedestal.addChildNode(hairNode)

            // a ring of light keeps rising out of the projector and running out over the stand
            let pulseShape = SCNTorus(ringRadius: 0.5, pipeRadius: 0.0045)
            pulseShape.ringSegmentCount = 96
            pulseShape.pipeSegmentCount = 4
            pulseShape.firstMaterial = glow(Self.ice, 3.2)
            let pulse = SCNNode(geometry: pulseShape)
            pulse.renderingOrder = 8
            pulse.scale = SCNVector3(0.4, 0.4, 0.4)
            let spread = SCNAction.scale(to: 2.9, duration: 2.6)
            spread.timingMode = .easeOut
            let wave = SCNAction.group([spread, .fadeOut(duration: 2.6)])
            let restart = SCNAction.group([.scale(to: 0.4, duration: 0), .fadeIn(duration: 0)])
            pulse.runAction(.repeatForever(.sequence([wave, restart])))
            pedestal.addChildNode(pulse)

            // the projector: a glow on the floor (squashed into perspective) and a soft beam up into the planet
            let coreCard = SCNPlane(width: 0.7, height: 0.7)
            coreCard.materials = [sprite(Self.projectorImage, glow: 2.2)]
            let core = SCNNode(geometry: coreCard)
            core.scale = SCNVector3(1, 0.45, 1)
            core.position = SCNVector3(0, 0.05, 0)          // mostly above the glossy floor, which would clip its lower half
            core.renderingOrder = 8
            pedestal.addChildNode(core)

            let beamCard = SCNPlane(width: 0.95, height: 0.6)
            beamCard.materials = [sprite(Self.upBeamImage, glow: 1.2)]
            let upBeam = SCNNode(geometry: beamCard)
            upBeam.position = SCNVector3(0, 0.3, 0)
            upBeam.renderingOrder = 8
            pedestal.addChildNode(upBeam)
        }

        /// Points on a circle of radius r in the XZ plane. Angle a runs the same way a +Y rotation turns a node.
        private static func circle(_ r: Float, from a0: Float, to a1: Float, steps: Int) -> [simd_float3] {
            (0...steps).map { i -> simd_float3 in
                let a = a0 + (a1 - a0) * Float(i) / Float(steps)
                return simd_float3(r * cos(a), 0, -r * sin(a))
            }
        }

        // MARK: money arcs

        /// Great-circle arcs from Roseburg to real cities, lifted off the surface; gold pulses run home along them.
        private func buildArcs() {
            let hp = globePoint(lat: Self.home.lat, lon: Self.home.lon, r: 1)
            let start = simd_normalize(simd_float3(hp.x, hp.y, hp.z))
            let dotShape = SCNSphere(radius: 0.0055)
            dotShape.segmentCount = 12
            dotShape.materials = [glow(Self.gold, 3.0)]
            var mesh = GlobeTubeMesh()
            for (i, c) in Self.cities.enumerated() {
                let cp = globePoint(lat: c.lat, lon: c.lon, r: 1)
                let dest = simd_normalize(simd_float3(cp.x, cp.y, cp.z))
                let theta = acos(max(-1, min(1, simd_dot(start, dest))))
                guard theta > 0.002 else { continue }
                let sinT = sin(theta)
                let lift: Float = 0.02 + 0.2 * theta
                let steps = max(18, Int(theta * 110))
                let path = (0...steps).map { j -> simd_float3 in
                    let t = Float(j) / Float(steps)
                    let wa = sin((1 - t) * theta) / sinT
                    let wb = sin(t * theta) / sinT
                    let height: Float = 1.003 + lift * sin(Float.pi * t)
                    let dir: simd_float3 = start * wa + dest * wb
                    return dir * height
                }
                let phase = (Float(i) * 0.381966).truncatingRemainder(dividingBy: 1)
                mesh.add(path, sides: 5, v: phase) { u in 0.0011 + 0.0016 * sin(Float.pi * u) }
                let dot = SCNNode(geometry: dotShape)
                dot.simdPosition = dest * 1.004
                dot.renderingOrder = 14
                arcs.addChildNode(dot)
                arcDots.append(dot)
            }
            let tubes = SCNNode(geometry: mesh.geometry())
            let m = shaded(Self.arcShader, reveal: true, doubleSided: true)
            tubes.geometry?.materials = [m]
            tubes.renderingOrder = 14
            arcMat = m
            arcs.addChildNode(tubes)
        }

        // MARK: scenery

        /// Thin glowing latitude/longitude lines every 30°: the "math" look, and a sense of the planet turning.
        /// One geometry (it used to be 11 torus nodes).
        private func grid() -> SCNNode {
            var mesh = GlobeTubeMesh()
            let r: Float = 1.004
            for lat in stride(from: -60.0, through: 60.0, by: 30.0) {
                let la = Float(lat * .pi / 180)
                let y = sin(la) * r, rr = cos(la) * r
                let path = Rig.circle(rr, from: 0, to: 2 * Float.pi, steps: 144).map { simd_float3($0.x, y, $0.z) }
                mesh.add(path, closed: true, sides: 4) { _ in 0.0012 }
            }
            for lon in stride(from: 0.0, to: 180.0, by: 30.0) {
                let lo = Float(lon * .pi / 180)
                let path = (0...144).map { j -> simd_float3 in
                    let a = Float(j) / 144 * 2 * Float.pi
                    return simd_float3(cos(a) * sin(lo), sin(a), cos(a) * cos(lo)) * r
                }
                mesh.add(path, closed: true, sides: 4) { _ in 0.0012 }
            }
            let n = SCNNode(geometry: mesh.geometry())
            n.geometry?.materials = [glow(UIColor(red: 0.55, green: 0.5, blue: 1, alpha: 0.16), 1)]
            n.renderingOrder = 12
            return n
        }

        /// Equations of money, math and physics on tilted orbits around the planet.
        private func buildSwarm() {
            let eqs = ["A = P(1 + r/n)^nt", "E = mc²", "e^iπ + 1 = 0", "∑ cash flow / (1+r)^t", "φ = (1 + √5) / 2",
                       "∫ e^(−x²) dx = √π", "ROI = (gain − cost) / cost", "∇ · E = ρ / ε₀", "F = ma", "a² + b² = c²",
                       "dS = dQ / T", "P(win) = wins / tries", "x = −b ± √(b² − 4ac) / 2a", "Δp Δx ≥ ħ/2",
                       "MRR × 12 = ARR", "λ = h / p"]
            let iceText = UIColor(red: 0.74, green: 0.80, blue: 1, alpha: 1)
            let lilacText = UIColor(red: 0.70, green: 0.58, blue: 1, alpha: 1)
            let gold = UIColor(red: 1, green: 0.82, blue: 0.5, alpha: 1)
            for (i, s) in eqs.enumerated() {
                let orbit = SCNNode()
                orbit.eulerAngles = SCNVector3(Float.random(in: -0.9...0.9), Float.random(in: 0...(2 * .pi)), Float.random(in: -0.6...0.6))
                let text = SCNText(string: s, extrusionDepth: 0)
                text.font = UIFont.monospacedSystemFont(ofSize: 10, weight: .light)
                text.flatness = 0.25
                let money = s.contains("ROI") || s.contains("MRR") || s.contains("P(1") || s.contains("cash")
                let tint: UIColor = money ? gold : (i % 3 == 0 ? lilacText : iceText)
                text.firstMaterial = glow(tint, money ? 2.6 : 2.0)
                text.firstMaterial?.isDoubleSided = true
                let n = SCNNode(geometry: text)
                let (lo, hi) = n.boundingBox
                n.pivot = SCNMatrix4MakeTranslation((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, 0)
                let scale = Float.random(in: 0.0042...0.006)
                n.scale = SCNVector3(scale, scale, scale)
                n.opacity = 0.8
                n.position = SCNVector3(Float.random(in: 1.2...1.42), Float.random(in: -0.08...0.08), 0)   // stays inside the screen width
                n.constraints = [SCNBillboardConstraint()]
                n.renderingOrder = 20
                orbit.addChildNode(n)
                let speed = Double.random(in: 50...110) * (i % 2 == 0 ? 1 : -1)
                orbit.runAction(.repeatForever(.rotateBy(x: 0, y: speed < 0 ? -.pi * 2 : .pi * 2, z: 0, duration: abs(speed))))
                swarm.addChildNode(orbit)
            }
        }

        /// Two star layers: far dust with a faint Milky Way (painted once), and near bright stars (one point cloud) that
        /// twinkle and drift faster, so the sky has depth.
        private func sky() -> SCNNode {
            let root = SCNNode()
            let shell = SCNSphere(radius: 60)
            shell.segmentCount = 48
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = Rig.paintSky()
            m.cullMode = .front
            m.writesToDepthBuffer = false
            shell.materials = [m]
            let far = SCNNode(geometry: shell)
            far.renderingOrder = -100
            farSkyPan.addChildNode(far)
            farSky.addChildNode(farSkyPan)
            farSky.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 900)))
            root.addChildNode(farSky)

            let near = SCNNode(geometry: Rig.starPoints())
            near.renderingOrder = -90
            nearSkyPan.addChildNode(near)
            nearSky.addChildNode(nearSkyPan)
            nearSky.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 420)))
            root.addChildNode(nearSky)
            return root
        }

        /// Now and then a shooting star crosses the sky far behind the planet.
        private func shootingStars() -> SCNNode {
            let root = SCNNode()
            for i in 0..<2 {
                let lane = SCNNode()
                let plane = SCNPlane(width: 3.4, height: 0.055)
                plane.materials = [sprite(Self.streak, glow: 1.2)]
                let streak = SCNNode(geometry: plane)
                streak.opacity = 0
                streak.renderingOrder = 5
                lane.addChildNode(streak)
                root.addChildNode(lane)
                let fly = SCNAction.sequence([
                    .wait(duration: 7 + Double(i) * 4, withRange: 8),
                    .run { n in
                        guard let lane = n.parent else { return }
                        let lean = Float.random(in: 0.22...0.62)
                        lane.position = SCNVector3(Float.random(in: -5...5), Float.random(in: -6...18), Float.random(in: -34 ... -24))
                        lane.eulerAngles = SCNVector3(0, 0, Bool.random() ? Float.pi - lean : lean)   // falls left or right
                        n.position = SCNVector3(9, 0, 0)
                    },
                    .group([.moveBy(x: -18, y: 0, z: 0, duration: 1.15),
                            .sequence([.fadeOpacity(to: 0.95, duration: 0.12), .wait(duration: 0.7), .fadeOut(duration: 0.33)])])
                ])
                streak.runAction(.repeatForever(fly))
            }
            return root
        }

        // MARK: painted textures (scale 1: the old 3x star map was a 6144 px texture)

        private static func paint(_ w: Int, _ h: Int, opaque: Bool = false, _ draw: (CGContext) -> Void) -> UIImage {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            f.opaque = opaque
            f.preferredRange = .standard           // 8-bit, not the 16-bit wide-colour default
            return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { ctx in draw(ctx.cgContext) }
        }

        private static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> UIColor {
            UIColor(red: r, green: g, blue: b, alpha: a)
        }

        /// A square image with a radial gradient: stops are (radius 0...1 of the half-width, colour).
        private static func radial(_ px: Int, _ stops: [(CGFloat, UIColor)]) -> UIImage {
            Rig.paint(px, px) { cg in
                let colors = stops.map { $0.1.cgColor } as CFArray
                let locations: [CGFloat] = stops.map { $0.0 }
                guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
                let half = CGFloat(px) / 2
                let c = CGPoint(x: half, y: half)
                cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: half, options: [])
            }
        }

        private static let white: UIImage = Rig.paint(4, 4) { cg in
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }

        /// Outer atmosphere: starts at the limb (0.526 of the half-width), violet-blue, going more violet as it fades
        /// into space.
        private static let haloImage: UIImage = Rig.radial(512, [
            (0, Rig.rgba(0.42, 0.44, 1, 0)), (0.5, Rig.rgba(0.42, 0.44, 1, 0)), (0.535, Rig.rgba(0.44, 0.44, 1, 0.55)),
            (0.6, Rig.rgba(0.46, 0.4, 1, 0.25)), (0.72, Rig.rgba(0.5, 0.36, 1, 0.1)), (0.86, Rig.rgba(0.52, 0.34, 1, 0.035)),
            (1, Rig.rgba(0.52, 0.34, 1, 0))])

        private static let shockImage: UIImage = Rig.radial(512, [
            (0, Rig.rgba(0.66, 0.66, 1, 0)), (0.78, Rig.rgba(0.66, 0.66, 1, 0)), (0.9, Rig.rgba(0.58, 0.52, 1, 0.55)),
            (0.95, Rig.rgba(1, 1, 1, 1)), (0.975, Rig.rgba(0.66, 0.66, 1, 0.45)), (1, Rig.rgba(0.66, 0.66, 1, 0))])

        /// The pedestal's floor: a violet pool of light with a faint brighter band where the outer rim sits (0.88 of 1.5).
        private static let pedestalImage: UIImage = Rig.radial(512, [
            (0, Rig.rgba(0.62, 0.52, 1, 0.5)), (0.2, Rig.rgba(0.5, 0.44, 1, 0.3)), (0.5, Rig.rgba(0.4, 0.4, 1, 0.12)),
            (0.82, Rig.rgba(0.42, 0.38, 1, 0.1)), (0.88, Rig.rgba(0.6, 0.55, 1, 0.22)), (0.93, Rig.rgba(0.42, 0.38, 1, 0.05)),
            (1, Rig.rgba(0.4, 0.36, 1, 0))])

        /// Ice-white into violet: the pedestal's projector glow.
        private static let projectorImage: UIImage = Rig.radial(128, [
            (0, Rig.rgba(1, 1, 1, 1)), (0.12, Rig.rgba(0.82, 0.86, 1, 0.85)), (0.35, Rig.rgba(0.56, 0.42, 1, 0.28)),
            (0.7, Rig.rgba(0.5, 0.38, 1, 0.06)), (1, Rig.rgba(0.5, 0.38, 1, 0))])

        /// The pedestal's beam: soft across, bright at the bottom (the projector), gone at the top (inside the planet).
        private static let upBeamImage: UIImage = Rig.paint(64, 256) { cg in
            let space = CGColorSpaceCreateDeviceRGB()
            let across = [Rig.rgba(0.55, 0.45, 1, 0).cgColor, Rig.rgba(0.6, 0.5, 1, 0.3).cgColor, Rig.rgba(0.85, 0.88, 1, 0.9).cgColor,
                          Rig.rgba(0.6, 0.5, 1, 0.3).cgColor, Rig.rgba(0.55, 0.45, 1, 0).cgColor] as CFArray
            let acrossAt: [CGFloat] = [0, 0.32, 0.5, 0.68, 1]
            if let g = CGGradient(colorsSpace: space, colors: across, locations: acrossAt) {
                cg.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 64, y: 0), options: [])
            }
            // keep what is there, scaled by a top-to-bottom ramp (UIKit context: y = 0 is the top of the image)
            cg.setBlendMode(.destinationIn)
            let along = [Rig.rgba(1, 1, 1, 0).cgColor, Rig.rgba(1, 1, 1, 0.3).cgColor, Rig.rgba(1, 1, 1, 1).cgColor] as CFArray
            let alongAt: [CGFloat] = [0, 0.6, 1]
            if let g = CGGradient(colorsSpace: space, colors: along, locations: alongAt) {
                cg.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 256), options: [])
            }
        }

        /// Star dust: a soft white spark (tinted by the particle colour).
        private static let sparkImage: UIImage = Rig.radial(64, [
            (0, Rig.rgba(1, 1, 1, 1)), (0.18, Rig.rgba(1, 1, 1, 0.85)), (0.45, Rig.rgba(1, 1, 1, 0.22)),
            (0.75, Rig.rgba(1, 1, 1, 0.05)), (1, Rig.rgba(1, 1, 1, 0))])

        private static let flareImage: UIImage = Rig.radial(128, [
            (0, Rig.rgba(1, 0.97, 0.88, 1)), (0.12, Rig.rgba(1, 0.85, 0.5, 0.8)), (0.35, Rig.rgba(1, 0.75, 0.35, 0.22)),
            (0.7, Rig.rgba(1, 0.7, 0.3, 0.05)), (1, Rig.rgba(1, 0.7, 0.3, 0))])

        /// Shooting star: a bright head on the left (the way it flies) and an ice-to-violet tail.
        private static let streak: UIImage = Rig.paint(256, 8) { cg in
            let colors = [Rig.rgba(1, 1, 1, 1).cgColor, Rig.rgba(0.8, 0.82, 1, 0.85).cgColor,
                          Rig.rgba(0.55, 0.46, 1, 0.25).cgColor, Rig.rgba(0.45, 0.38, 1, 0).cgColor] as CFArray
            let locations: [CGFloat] = [0, 0.06, 0.4, 1]
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
            cg.drawLinearGradient(g, start: CGPoint(x: 0, y: 4), end: CGPoint(x: 256, y: 4), options: [])
        }

        /// The far sky: dust, a faint blue-violet Milky Way along a wave, and a field of small stars.
        private static func paintSky() -> UIImage {
            let w = 4096, h = 2048
            return Rig.paint(w, h, opaque: true) { cg in
                let W = CGFloat(w), H = CGFloat(h)
                cg.setFillColor(UIColor.black.cgColor)
                cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
                let space = CGColorSpaceCreateDeviceRGB()
                func band(_ x: CGFloat) -> CGFloat {
                    let phase = x / W * 6.2832 + 0.8
                    return H * (0.5 + 0.17 * sin(phase))
                }
                for _ in 0..<36 {
                    let x = CGFloat.random(in: 0...W)
                    let y = band(x) + CGFloat.random(in: -70...70)
                    let r = CGFloat.random(in: 90...280)
                    let tint = Bool.random() ? Rig.rgba(0.34, 0.42, 1, 0.05) : Rig.rgba(0.56, 0.36, 1, 0.045)
                    let colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor] as CFArray
                    let locations: [CGFloat] = [0, 1]
                    guard let g = CGGradient(colorsSpace: space, colors: colors, locations: locations) else { continue }
                    for dx in [-W, 0, W] {                     // wrap around the seam
                        let c = CGPoint(x: x + dx, y: y)
                        cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
                    }
                }
                for _ in 0..<4200 {
                    let x = CGFloat.random(in: 0...W)
                    let spread = (CGFloat.random(in: -1...1) + CGFloat.random(in: -1...1) + CGFloat.random(in: -1...1)) * 75
                    let r = CGFloat.random(in: 0.6...1.3)
                    cg.setFillColor(UIColor(white: 1, alpha: CGFloat.random(in: 0.06...0.34)).cgColor)
                    cg.fillEllipse(in: CGRect(x: x, y: band(x) + spread, width: r, height: r))
                }
                for _ in 0..<2800 {
                    let r = CGFloat.random(in: 0.7...1.8)
                    let a = CGFloat.random(in: 0.15...0.85)
                    let roll = Int.random(in: 0..<12)
                    let c: UIColor = roll == 0 ? Rig.rgba(0.72, 0.74, 1, a) : (roll == 1 ? Rig.rgba(1, 0.86, 0.62, a) : UIColor(white: 1, alpha: a))
                    cg.setFillColor(c.cgColor)
                    cg.fillEllipse(in: CGRect(x: CGFloat.random(in: 0...W), y: CGFloat.random(in: 0...H), width: r, height: r))
                }
            }
        }

        /// The near sky: 1,400 bright stars as one point cloud (a few gold, a few blue, a few bright enough to bloom).
        private static func starPoints() -> SCNGeometry {
            let count = 1400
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
                    : (roll % 3 == 0 ? SIMD3<Float>(0.74, 0.76, 1.0) : SIMD3<Float>(1, 1, 1))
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

        // MARK: shaders (Metal snippets; locals start with "o" so they never shadow SceneKit's own names)

        /// Each small patch of city lights twinkles on its own beat (a hash of its texture cell).
        private static let cityTwinkle = """
        float2 oCell = floor(_surface.diffuseTexcoord * float2(1440.0, 720.0));
        float3 oH3 = fract(float3(oCell.x, oCell.y, oCell.x) * 0.1031);
        oH3 = oH3 + dot(oH3, oH3.yzx + 33.33);
        float oHash = fract((oH3.x + oH3.y) * oH3.z);
        float oTw = 0.88 + 0.12 * sin(scn_frame.time * (0.7 + 2.3 * oHash) + oHash * 6.2831);
        """

        /// Night lights (twinkling, breathing), a faint blue day side under a key light from the upper left,
        /// a soft gold sun glint, and a violet-blue holo rim that is brighter on the lit side (the terminator gives depth).
        private static let earthShader = """
        float3 oN = normalize(_surface.normal);
        float3 oV = normalize(_surface.view);
        float oNdv = saturate(dot(oN, oV));
        float3 oKey = normalize(float3(-0.55, 0.45, 0.70));
        float oDay = smoothstep(-0.20, 0.60, dot(oN, oKey));
        float oBreathe = 0.94 + 0.06 * sin(scn_frame.time * 0.6);
        float3 oBase = _output.color.rgb;
        float oLum = dot(oBase, float3(0.299, 0.587, 0.114));
        float oHot = smoothstep(0.6, 2.4, oLum);
        float3 oLights = oBase * (0.6 + 0.55 * oHot) * oTw * oBreathe * (1.0 - 0.22 * oDay);
        float oGlint = pow(saturate(dot(reflect(-oV, oN), oKey)), 40.0) * oDay;
        float oRim = pow(1.0 - oNdv, 2.6);
        float3 oCol = oLights + float3(0.016, 0.024, 0.085) * oDay + float3(1.0, 0.85, 0.60) * oGlint * 0.36
            + float3(0.32, 0.36, 1.0) * oRim * (0.55 + 0.85 * oDay);
        _output.color = float4(oCol, 1.0);
        """

        /// Inner atmosphere: peaks just outside the limb, fades to nothing at the shell's own edge (no hard line),
        /// plus a thin bright limb line; brighter on the key-lit side.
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
        float3 oCol = (float3(0.30, 0.34, 1.0) * oGlow * 4.8 + float3(0.80, 0.82, 1.0) * oLimb * 1.5) * oLit;
        float oK = _output.color.a;
        _output.color = float4(oCol * oK, oK);
        """

        /// The ORBIT ring: a faint steady line with fine moving dashes and three comets of light chasing around it.
        /// orbitReveal draws it in (with a bright tip) at launch.
        private static let ringShader = """
        #pragma arguments
        float orbitReveal;
        #pragma body
        float oU = _surface.diffuseTexcoord.x;
        float oK = _output.color.a;
        float oFace = abs(dot(normalize(_surface.normal), normalize(_surface.view)));
        float oCore = 0.55 + 0.45 * oFace;
        float oComet = pow(fract(oU * 3.0 - scn_frame.time * 0.25), 12.0);
        float oDash = 0.5 + 0.5 * sin(fract(oU * 150.0 - scn_frame.time * 2.4) * 6.2831);
        float oShown = 1.0 - smoothstep(orbitReveal - 0.03, orbitReveal, oU);
        float oT = (oU - orbitReveal) * 60.0;
        float oTip = exp(-oT * oT) * step(0.001, orbitReveal) * (1.0 - step(1.04, orbitReveal));
        float3 oHue = float3(0.42, 0.44, 1.0);
        float3 oCol = (oHue * (0.42 + 0.2 * oDash + oComet * 3.0) + float3(0.86, 0.88, 1.0) * oComet * oComet * 2.2) * oCore * oShown
            + float3(0.86, 0.88, 1.0) * oTip * 3.0;
        _output.color = float4(oCol * oK, oK);
        """

        /// The satellite's trail: gold, brightest at the satellite (u = 1), gone at the tail.
        private static let trailShader = """
        #pragma body
        float oU = _surface.diffuseTexcoord.x;
        float oK = _output.color.a;
        float oA = oU * oU * oU;
        float3 oCol = float3(1.0, 0.76, 0.36) * oA * 2.4 + float3(1.0, 0.95, 0.85) * pow(oU, 14.0) * 1.4;
        _output.color = float4(oCol * oK, oK);
        """

        /// Money arcs: a faint violet line, and a gold pulse with a tail running from the city (u = 1) home to
        /// Roseburg (u = 0). Texture v is each arc's phase, so the pulses are staggered. orbitReveal draws them in.
        private static let arcShader = """
        #pragma arguments
        float orbitReveal;
        #pragma body
        float oU = _surface.diffuseTexcoord.x;
        float oLane = _surface.diffuseTexcoord.y;
        float oK = _output.color.a;
        float oSpeed = 0.15 + 0.12 * fract(oLane * 7.31);
        float oHead = 1.0 - fract(scn_frame.time * oSpeed + oLane);
        float oD = oU - oHead;
        float oPulse = oD >= 0.0 ? exp(-oD * 10.0) : exp(oD * 140.0);
        float oEnds = smoothstep(0.0, 0.05, oU) * (1.0 - smoothstep(0.95, 1.0, oU));
        float oShown = 1.0 - smoothstep(orbitReveal - 0.04, orbitReveal, oU);
        float oT = (oU - orbitReveal) * 36.0;
        float oTip = exp(-oT * oT) * step(0.001, orbitReveal) * (1.0 - step(1.04, orbitReveal));
        float3 oCol = (float3(0.42, 0.42, 1.0) * 0.40 + float3(1.0, 0.80, 0.42) * oPulse * 3.0) * oEnds * oShown
            + float3(0.85, 0.86, 1.0) * oTip * 2.2;
        _output.color = float4(oCol * oK, oK);
        """

        /// Home beam: gold, fading upward, with a slow flicker.
        private static let beamShader = """
        #pragma body
        float oU = _surface.diffuseTexcoord.x;
        float oK = _output.color.a;
        float oFade = (1.0 - oU) * (1.0 - oU);
        float oFlick = 0.85 + 0.15 * sin(scn_frame.time * 3.1) * sin(scn_frame.time * 1.7 + 1.3);
        float3 oCol = float3(1.0, 0.80, 0.45) * oFade * oFlick * 2.6;
        _output.color = float4(oCol * oK, oK);
        """

        /// Near stars twinkle; the phase comes from each star's position, so neighbours never pulse together.
        private static let starTwinkle = """
        #pragma body
        float3 oP = _surface.position;
        float oPh = sin(oP.x * 1.3) + sin(oP.y * 1.7) + sin(oP.z * 1.1);
        float oTw = 0.60 + 0.40 * sin(scn_frame.time * (1.2 + 0.5 * sin(oPh * 2.0)) + oPh * 2.7);
        _output.color = float4(_output.color.rgb * oTw, _output.color.a);
        """
    }
}
