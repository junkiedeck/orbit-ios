import SceneKit
import UIKit
import simd

// ORBIT HOLO STAGE world (2026-11-28): one SceneKit scene per hero, built once and cached. The glossy reflective
// floor, the stacked pedestal with glowing rings, the volumetric beam, star dust and sparkles, the hero, and a
// camera rig (drift -> phone-tilt parallax -> camera). Everything that moves is an SCNAction or a particle system;
// energy only changes heroRoot.speed, a particle birth rate and a few emission intensities, so nothing jumps.
// Budget: ~60-90 nodes per scene, < 700 particles alive.

final class HoloStageWorld {
    static let floorY: Float = -1.25
    /// Category of everything the floor reflects (star dust and sparkles are left out of the reflection pass).
    private static let reflected = 1
    private static let unreflected = 4

    let hero: HoloHero
    let scene = SCNScene()
    let rig = SCNNode()          // slow drift (yaw)
    let parallax = SCNNode()     // phone tilt
    let camNode = SCNNode()
    let heroRoot = SCNNode()     // energy drives its speed
    var inUse = false

    private let beamZ: Float
    private var tintEmission: [SCNMaterial] = []    // emission colour follows the tint
    private var tintMultiply: [SCNMaterial] = []    // multiply follows the tint (painted / vertex-coloured glows)
    private var tintSoft: [SCNMaterial] = []        // multiply follows a lightened tint (the nebula)
    private var energyGlow: [(SCNMaterial, CGFloat)] = []
    private var nebula: [SCNMaterial] = []          // pairs: outer, inner
    private var sparkles: SCNParticleSystem?
    private var lastTint: SIMD4<Float>?
    private var lastEnergy: CGFloat = -1

    // MARK: cache

    private static var cache: [HoloHero: HoloStageWorld] = [:]

    /// The cached world for this hero (built once). If that one is already on screen, a fresh uncached one.
    static func acquire(_ hero: HoloHero) -> HoloStageWorld {
        if let w = cache[hero], !w.inUse {
            w.inUse = true
            return w
        }
        let w = HoloStageWorld(hero: hero)
        if cache[hero] == nil { cache[hero] = w }
        w.inUse = true
        return w
    }

    static func release(_ w: HoloStageWorld) {
        w.inUse = false
    }

    // MARK: build

    init(hero: HoloHero, still: Bool = false) {
        self.hero = hero
        beamZ = hero == .portal ? -3.0 : 0
        buildCamera()
        buildWorld(pedestal: hero != .portal)
        scene.rootNode.addChildNode(heroRoot)
        switch hero {
        case .orb: buildOrb(scale: 1, orbitRings: true)
        case .diamond: buildDiamond()
        case .lotus: buildLotus()
        case .brain: buildBrain()
        case .galaxy: buildGalaxy()
        case .portal: buildPortal()
        case .mic: buildMic()
        case .none: break
        }
        loadNebula(still: still)
        apply(energy: 0, tint: HoloStageArt.violet)
        setCamera(.standard, animated: false)
    }

    private func buildCamera() {
        let cam = SCNCamera()
        cam.fieldOfView = 32
        cam.projectionDirection = .horizontal
        cam.zNear = 0.05
        cam.zFar = 140
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = -0.6             // ORBIT 2.0: a dim obsidian backdrop, never glare behind text
        cam.bloomIntensity = 0.9
        cam.bloomThreshold = 0.7
        cam.bloomBlurRadius = 14
        cam.bloomIterationCount = 2
        cam.colorFringeStrength = 0.8
        cam.colorFringeIntensity = 0.6
        cam.vignettingIntensity = 0.7
        cam.vignettingPower = 1.2
        cam.saturation = 1.08
        camNode.camera = cam
        scene.rootNode.addChildNode(rig)
        rig.addChildNode(parallax)
        parallax.addChildNode(camNode)
    }

    private func buildWorld(pedestal: Bool) {
        let root = scene.rootNode
        scene.background.contents = HoloStageArt.voidBlack
        scene.lightingEnvironment.contents = HoloStageArt.environment
        scene.lightingEnvironment.intensity = 2.2
        scene.fogColor = HoloStageArt.voidBlack
        scene.fogStartDistance = 12           // subtle: the floor fades into the void, far stars stay visible
        scene.fogEndDistance = 70
        scene.fogDensityExponent = 1.4

        // one key light for the glossy highlights (everything glowing is unlit)
        let key = SCNLight()
        key.type = .omni
        key.color = UIColor(red: 0.88, green: 0.92, blue: 1.0, alpha: 1)
        key.intensity = 650
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.position = SCNVector3(-2.4, 3.6, 3.8)
        root.addChildNode(keyNode)

        // the glossy black reflective floor
        let floor = SCNFloor()
        floor.reflectivity = 0.3
        floor.reflectionFalloffStart = 0
        floor.reflectionFalloffEnd = 5
        floor.reflectionResolutionScaleFactor = 0.5
        floor.reflectionCategoryBitMask = HoloStageWorld.reflected
        let fm = SCNMaterial()
        fm.lightingModel = .blinn
        fm.diffuse.contents = UIColor(red: 0.006, green: 0.006, blue: 0.008, alpha: 1)
        fm.specular.contents = UIColor(red: 0.26, green: 0.28, blue: 0.32, alpha: 1)
        floor.materials = [fm]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position = SCNVector3(0, HoloStageWorld.floorY, 0)
        root.addChildNode(floorNode)

        // a violet pool of light on the floor
        let pool = flatGlow(7.0, HoloStageArt.violet, 0.8, tint: true)
        pool.position = SCNVector3(0, HoloStageWorld.floorY + 0.004, beamZ)
        pool.renderingOrder = 18
        root.addChildNode(pool)

        // concentric circles drawn on the floor
        let floorRings: [(r: CGFloat, c: UIColor, p: CGFloat)] = [(2.6, HoloStageArt.blue, 1.6), (3.4, HoloStageArt.violet, 1.0)]
        for fr in floorRings {
            let t = SCNTorus(ringRadius: fr.r, pipeRadius: 0.006)
            t.ringSegmentCount = 160
            t.pipeSegmentCount = 4
            t.materials = [HoloStageArt.glow(fr.c, fr.p)]
            let n = SCNNode(geometry: t)
            n.position = SCNVector3(0, HoloStageWorld.floorY + 0.006, beamZ)
            n.renderingOrder = 19
            root.addChildNode(n)
        }

        if pedestal { buildPedestal(root) }
        buildBeam(root)
        buildParticles(root)
    }

    /// Stacked dark glossy discs, glowing rims, two segmented rings turning against each other, a lens of light
    /// and two pulse rings that expand and fade.
    private func buildPedestal(_ root: SCNNode) {
        let base = SCNNode()
        base.position = SCNVector3(0, HoloStageWorld.floorY, 0)
        root.addChildNode(base)

        let glossy = HoloStageArt.glossy()
        let discs: [(r: CGFloat, h: CGFloat, y: Float)] = [(1.55, 0.10, 0.05), (1.22, 0.08, 0.14), (0.88, 0.06, 0.21)]
        for d in discs {
            let cyl = SCNCylinder(radius: d.r, height: d.h)
            cyl.radialSegmentCount = 96
            cyl.materials = [glossy]
            let n = SCNNode(geometry: cyl)
            n.position = SCNVector3(0, d.y, 0)
            base.addChildNode(n)
        }

        let rims: [(r: CGFloat, y: Float, c: UIColor, p: CGFloat, tint: Bool)] = [
            (1.55, 0.10, HoloStageArt.violet, 2.6, true),
            (1.22, 0.18, HoloStageArt.ice, 3.2, false),
            (0.88, 0.24, HoloStageArt.blue, 3.6, false)]
        for rim in rims {
            let t = SCNTorus(ringRadius: rim.r, pipeRadius: 0.0085)
            t.ringSegmentCount = 144
            t.pipeSegmentCount = 6
            let m = HoloStageArt.glow(rim.c, rim.p)
            if rim.tint { tintEmission.append(m) }
            t.materials = [m]
            let n = SCNNode(geometry: t)
            n.position = SCNVector3(0, rim.y, 0)
            n.renderingOrder = 20
            base.addChildNode(n)
        }

        // the projector lens on top
        let lens = flatGlow(1.9, HoloStageArt.lilac, 1.5, tint: false)
        lens.position = SCNVector3(0, 0.245, 0)
        lens.renderingOrder = 21
        base.addChildNode(lens)

        // segmented rings, so you can see them turn (comet-bright heads)
        var meshA = HoloStageMesh()
        for k in 0..<3 {
            let a0: Float = Float(k) * 2 * Float.pi / 3
            meshA.arc(radius: 1.85, pipe: 0.007, from: a0, to: a0 + 1.5, steps: 60, sides: 5,
                      color: SIMD3<Float>(1, 1, 1), tail: 0.05)
        }
        let ringA = SCNNode(geometry: meshA.geometry())
        let mA = HoloStageArt.vertexGlow(2.6)
        tintMultiply.append(mA)
        ringA.geometry?.materials = [mA]
        ringA.position = SCNVector3(0, 0.3, 0)
        ringA.renderingOrder = 20
        ringA.runAction(.repeatForever(.rotateBy(x: 0, y: -2 * .pi, z: 0, duration: 40)))
        base.addChildNode(ringA)

        var meshB = HoloStageMesh()
        for k in 0..<5 {
            let a0: Float = Float(k) * 2 * Float.pi / 5
            meshB.arc(radius: 2.2, pipe: 0.005, from: a0, to: a0 + 0.8, steps: 32, sides: 4,
                      color: SIMD3<Float>(0.80, 0.89, 1.0), tail: 0.08, headAtStart: true)
        }
        let ringB = SCNNode(geometry: meshB.geometry())
        ringB.geometry?.materials = [HoloStageArt.vertexGlow(2.4)]
        ringB.position = SCNVector3(0, 0.12, 0)
        ringB.renderingOrder = 20
        ringB.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 64)))
        base.addChildNode(ringB)

        // pulse rings: expand and fade, staggered
        for i in 0..<2 {
            let t = SCNTorus(ringRadius: 0.9, pipeRadius: 0.006)
            t.ringSegmentCount = 120
            t.pipeSegmentCount = 5
            t.materials = [HoloStageArt.glow(HoloStageArt.ice, 3.0)]
            let n = SCNNode(geometry: t)
            n.position = SCNVector3(0, 0.25, 0)
            n.opacity = 0
            n.renderingOrder = 21
            base.addChildNode(n)
            let grow = SCNAction.scale(to: 2.8, duration: 2.6)
            grow.timingMode = .easeOut
            let cycle = SCNAction.sequence([.scale(to: 1, duration: 0), .fadeOpacity(to: 0.9, duration: 0.2),
                                            .group([grow, .fadeOpacity(to: 0, duration: 2.6)])])
            n.runAction(.sequence([.wait(duration: Double(i) * 1.4), .repeatForever(cycle)]))
        }
    }

    /// The vertical light beam: a narrow bright shaft and a wide soft halo (both turn to face the camera around Y)
    /// and a thin white-hot core line.
    private func buildBeam(_ root: SCNNode) {
        let base = SCNNode()
        base.position = SCNVector3(0, HoloStageWorld.floorY + 0.24, beamZ)
        root.addChildNode(base)
        let height: CGFloat = 10
        let mid = Float(height) / 2
        let shafts: [(w: CGFloat, c: UIColor, p: CGFloat, tint: Bool)] = [
            (0.45, HoloStageArt.ice, 0.9, false), (2.2, HoloStageArt.violet, 0.25, true)]
        for s in shafts {
            let plane = SCNPlane(width: s.w, height: height)
            let m = HoloStageArt.sprite(HoloStageArt.beam, s.c, s.p)
            if s.tint { tintMultiply.append(m) }
            plane.materials = [m]
            let n = SCNNode(geometry: plane)
            n.position = SCNVector3(0, mid, 0)
            let face = SCNBillboardConstraint()
            face.freeAxes = .Y
            n.constraints = [face]
            n.renderingOrder = 25
            base.addChildNode(n)
        }
        let core = SCNCylinder(radius: 0.005, height: height)
        core.radialSegmentCount = 8
        core.materials = [HoloStageArt.sprite(HoloStageArt.fadeUp, UIColor.white, 3.5)]
        let coreNode = SCNNode(geometry: core)
        coreNode.position = SCNVector3(0, mid, 0)
        coreNode.renderingOrder = 26
        base.addChildNode(coreNode)
    }

    /// Far stars (one burst of 500 that lives forever), slow dust motes, and sparkles near the hero.
    private func buildParticles(_ root: SCNNode) {
        let stars = SCNParticleSystem()
        stars.particleImage = HoloStageArt.dot
        stars.loops = false
        stars.birthRate = 10_000
        stars.emissionDuration = 0.05
        stars.warmupDuration = 0.1
        stars.particleLifeSpan = 1_000_000
        stars.particleVelocity = 0
        stars.emitterShape = SCNBox(width: 70, height: 34, length: 6, chamferRadius: 0)
        stars.birthLocation = .volume
        stars.particleSize = 0.07
        stars.particleSizeVariation = 0.06
        stars.particleColor = HoloStageArt.ice
        stars.particleColorVariation = SCNVector4(0.12, 0.35, 0.55, 0.3)
        stars.blendMode = .additive
        stars.isLightingEnabled = false
        stars.sortingMode = .none
        let starNode = SCNNode()
        starNode.position = SCNVector3(0, 8, -32)
        starNode.categoryBitMask = HoloStageWorld.unreflected
        starNode.addParticleSystem(stars)
        root.addChildNode(starNode)

        let dust = SCNParticleSystem()
        dust.particleImage = HoloStageArt.dot
        dust.loops = true
        dust.birthRate = 9
        dust.warmupDuration = 8
        dust.particleLifeSpan = 7
        dust.particleLifeSpanVariation = 2
        dust.emitterShape = SCNBox(width: 6, height: 3.5, length: 4, chamferRadius: 0)
        dust.birthLocation = .volume
        dust.birthDirection = .random
        dust.particleVelocity = 0.06
        dust.particleVelocityVariation = 0.05
        dust.particleSize = 0.018
        dust.particleSizeVariation = 0.012
        dust.particleColor = HoloStageArt.lilac
        dust.particleColorVariation = SCNVector4(0.1, 0.2, 0.3, 0)
        dust.blendMode = .additive
        dust.isLightingEnabled = false
        dust.sortingMode = .none
        dust.propertyControllers = [.opacity: HoloStageArt.opacityKeys([0, 0.9, 0.9, 0], [0, 0.2, 0.75, 1])]
        let dustNode = SCNNode()
        dustNode.position = SCNVector3(0, 0.2, beamZ)
        dustNode.categoryBitMask = HoloStageWorld.unreflected
        dustNode.addParticleSystem(dust)
        root.addChildNode(dustNode)

        let spark = SCNParticleSystem()
        spark.particleImage = HoloStageArt.sparkle
        spark.loops = true
        spark.birthRate = 4
        spark.warmupDuration = 1
        spark.particleLifeSpan = 0.9
        spark.particleLifeSpanVariation = 0.4
        spark.emitterShape = SCNSphere(radius: 1.25)
        spark.birthLocation = .volume
        spark.birthDirection = .random
        spark.particleVelocity = 0.02
        spark.particleSize = 0.07
        spark.particleSizeVariation = 0.05
        spark.particleColor = HoloStageArt.ice
        spark.particleColorVariation = SCNVector4(0.1, 0.2, 0, 0)
        spark.blendMode = .additive
        spark.isLightingEnabled = false
        spark.sortingMode = .none
        spark.propertyControllers = [.opacity: HoloStageArt.opacityKeys([0, 1, 0.25, 1, 0], [0, 0.15, 0.4, 0.6, 1])]
        let sparkNode = SCNNode()
        sparkNode.position = SCNVector3(0, 0, beamZ)
        sparkNode.categoryBitMask = HoloStageWorld.unreflected
        sparkNode.addParticleSystem(spark)
        root.addChildNode(sparkNode)
        sparkles = spark
    }

    // MARK: heroes

    /// Crystal orb: glass shell with a blooming fresnel rim, two counter-rotating nebula layers, a white-hot core,
    /// and (for the full orb) three tilted orbital rings with glowing moons.
    private func buildOrb(scale s: Float, orbitRings: Bool) {
        let body = SCNNode()
        body.scale = SCNVector3(s, s, s)
        heroRoot.addChildNode(body)
        bob(body, amount: 0.06, period: 5.2)

        let outer = SCNSphere(radius: 0.66)
        outer.segmentCount = 48
        let mo = HoloStageArt.nebula(power: 1.7)
        outer.materials = [mo]
        let outerNode = SCNNode(geometry: outer)
        outerNode.renderingOrder = 10
        outerNode.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 40)))
        body.addChildNode(outerNode)

        let inner = SCNSphere(radius: 0.47)
        inner.segmentCount = 40
        let mi = HoloStageArt.nebula(power: 1.5)
        inner.materials = [mi]
        let innerNode = SCNNode(geometry: inner)
        innerNode.eulerAngles = SCNVector3(0.5, 0, 0.3)
        innerNode.renderingOrder = 11
        innerNode.runAction(.repeatForever(.rotateBy(x: 0, y: -2 * .pi, z: 0, duration: 27)))
        body.addChildNode(innerNode)
        nebula.append(mo)
        nebula.append(mi)
        tintSoft.append(mo)
        tintSoft.append(mi)
        energyGlow.append((mo, 1.7))
        energyGlow.append((mi, 1.5))

        let core = SCNSphere(radius: 0.085)
        core.segmentCount = 24
        let cm = HoloStageArt.glow(UIColor.white, 6)
        energyGlow.append((cm, 6))
        core.materials = [cm]
        let coreNode = SCNNode(geometry: core)
        coreNode.renderingOrder = 12
        breathe(coreNode, from: 0.9, to: 1.25, period: 3.2)
        body.addChildNode(coreNode)
        body.addChildNode(card(1.3, HoloStageArt.lilac, 1.3, tint: true, order: 13))

        let glass = SCNSphere(radius: 0.72)
        glass.segmentCount = 72
        glass.materials = [HoloStageArt.glass(alpha: 0.25)]
        let glassNode = SCNNode(geometry: glass)
        glassNode.renderingOrder = 30
        body.addChildNode(glassNode)

        let rimShell = SCNSphere(radius: 0.73)
        rimShell.segmentCount = 72
        let rm = HoloStageArt.rim(HoloStageArt.mix(HoloStageArt.ice, HoloStageArt.violet, 0.35), 3.2)
        energyGlow.append((rm, 3.2))
        rimShell.materials = [rm]
        let rimNode = SCNNode(geometry: rimShell)
        rimNode.renderingOrder = 31
        body.addChildNode(rimNode)

        // the specular glint on the upper left of the glass
        let glintHolder = SCNNode()
        glintHolder.position = SCNVector3(-0.3, 0.36, 0.56)
        glintHolder.constraints = [SCNBillboardConstraint()]
        let glintCard = card(0.36, UIColor.white, 1.6, tint: false, order: 32)
        glintCard.constraints = nil
        glintCard.scale = SCNVector3(1, 0.42, 1)
        glintCard.eulerAngles = SCNVector3(0, 0, 0.6)
        glintHolder.addChildNode(glintCard)
        body.addChildNode(glintHolder)

        guard orbitRings else { return }
        let rings: [(r: Float, tip: Float, lean: Float, c: UIColor, tint: Bool, period: Double)] = [
            (1.02, 0.38, -0.45, HoloStageArt.ice, false, 9),
            (1.16, 0.62, 0.50, HoloStageArt.violet, true, 13),
            (1.30, 0.25, 0.10, HoloStageArt.blue, false, 17)]
        for sp in rings {
            let holder = SCNNode()
            let tipQ = simd_quatf(angle: sp.tip, axis: SIMD3<Float>(1, 0, 0))
            let leanQ = simd_quatf(angle: sp.lean, axis: SIMD3<Float>(0, 0, 1))
            holder.simdOrientation = leanQ * tipQ
            heroRoot.addChildNode(holder)
            var mesh = HoloStageMesh()
            mesh.arc(radius: sp.r, pipe: 0.0045, from: 0, to: 2 * Float.pi, steps: 160, sides: 5,
                     color: SIMD3<Float>(1, 1, 1), tail: 0.06)
            let ring = SCNNode(geometry: mesh.geometry())
            let m = HoloStageArt.vertexGlow(2.4)
            m.multiply.contents = sp.c
            if sp.tint { tintMultiply.append(m) }
            ring.geometry?.materials = [m]
            ring.renderingOrder = 22
            holder.addChildNode(ring)
            let moon = SCNSphere(radius: 0.026)
            moon.segmentCount = 16
            moon.materials = [HoloStageArt.glow(UIColor.white, 5)]
            let moonNode = SCNNode(geometry: moon)
            moonNode.position = SCNVector3(sp.r, 0, 0)
            moonNode.renderingOrder = 23
            ring.addChildNode(moonNode)
            ring.runAction(.repeatForever(.rotateBy(x: 0, y: -2 * .pi, z: 0, duration: sp.period)))
        }
    }

    /// Faceted crystal octahedron: glass, fresnel-lit facets that flash as it turns, an ice wireframe, inner light.
    private func buildDiamond() {
        let lift = SCNNode()
        lift.position = SCNVector3(0, 0.12, 0)
        heroRoot.addChildNode(lift)
        bob(lift, amount: 0.08, period: 4.6)
        let spin = SCNNode()
        lift.addChildNode(spin)
        spin.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 16)))

        let glassNode = SCNNode(geometry: HoloStageArt.octahedron(radius: 0.62, height: 0.98))
        glassNode.geometry?.materials = [HoloStageArt.glass(alpha: 0.32)]
        glassNode.renderingOrder = 30
        spin.addChildNode(glassNode)

        let facets = SCNNode(geometry: HoloStageArt.octahedron(radius: 0.625, height: 0.985))
        let fm = HoloStageArt.rim(HoloStageArt.violet, 2.4)
        tintEmission.append(fm)
        energyGlow.append((fm, 2.4))
        facets.geometry?.materials = [fm]
        facets.renderingOrder = 31
        spin.addChildNode(facets)

        let wire = SCNNode(geometry: HoloStageArt.octahedron(radius: 0.632, height: 0.995))
        wire.geometry?.materials = [HoloStageArt.wire(HoloStageArt.ice, 3.6)]
        wire.renderingOrder = 32
        spin.addChildNode(wire)

        let core = SCNSphere(radius: 0.07)
        core.segmentCount = 20
        let cm = HoloStageArt.glow(UIColor.white, 6)
        energyGlow.append((cm, 6))
        core.materials = [cm]
        let coreNode = SCNNode(geometry: core)
        coreNode.renderingOrder = 12
        breathe(coreNode, from: 0.85, to: 1.3, period: 2.8)
        lift.addChildNode(coreNode)
        lift.addChildNode(card(1.1, HoloStageArt.lilac, 1.2, tint: true, order: 13))

        // two thin rings around its waist, turning against each other
        let waist: [(r: Float, tilt: Float, period: Double, c: SIMD3<Float>)] = [
            (1.0, 0.14, 11, SIMD3<Float>(0.80, 0.89, 1.0)), (1.22, -0.2, -17, SIMD3<Float>(0.56, 0.40, 1.0))]
        for w in waist {
            let holder = SCNNode()
            holder.eulerAngles = SCNVector3(w.tilt, 0, 0)
            lift.addChildNode(holder)
            var mesh = HoloStageMesh()
            mesh.arc(radius: w.r, pipe: 0.004, from: 0, to: 2 * Float.pi, steps: 140, sides: 4,
                     color: w.c, tail: 0.1, headAtStart: w.period < 0)
            let ring = SCNNode(geometry: mesh.geometry())
            ring.geometry?.materials = [HoloStageArt.vertexGlow(2.6)]
            ring.renderingOrder = 22
            holder.addChildNode(ring)
            let lap: CGFloat = w.period > 0 ? -2 * .pi : 2 * .pi
            ring.runAction(.repeatForever(.rotateBy(x: 0, y: lap, z: 0, duration: abs(w.period))))
        }
    }

    /// Crystal lotus: two rings of eight curved petals (translucent additive light, bright rims), crystal veins on
    /// the inner ring, a glowing centre, slow breathing.
    private func buildLotus() {
        let lotus = SCNNode()
        lotus.position = SCNVector3(0, -0.62, 0)
        heroRoot.addChildNode(lotus)
        lotus.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 60)))

        var outerMesh = HoloStageMesh()
        for k in 0..<8 {
            outerMesh.petal(length: 1.05, width: 0.30, tilt: 0.38, yaw: Float(k) * Float.pi / 4, cup: 0.5,
                            fill: SIMD3<Float>(0.20, 0.13, 0.40), edge: SIMD3<Float>(0.95, 0.75, 1.0))
        }
        let outerNode = SCNNode(geometry: outerMesh.geometry())
        let om = HoloStageArt.vertexGlow(1.7)
        tintMultiply.append(om)
        outerNode.geometry?.materials = [om]
        outerNode.renderingOrder = 22
        breathe(outerNode, from: 0.97, to: 1.05, period: 4.8)
        lotus.addChildNode(outerNode)

        var innerMesh = HoloStageMesh()
        for k in 0..<8 {
            let yaw: Float = Float(k) * Float.pi / 4 + Float.pi / 8
            innerMesh.petal(length: 0.78, width: 0.24, tilt: 1.0, yaw: yaw, cup: 0.6,
                            fill: SIMD3<Float>(0.30, 0.26, 0.55), edge: SIMD3<Float>(1.0, 0.97, 1.0))
        }
        let innerGeo = innerMesh.geometry()
        let im = HoloStageArt.vertexGlow(2.0)
        im.multiply.contents = HoloStageArt.lilac
        innerGeo.materials = [im]
        let innerNode = SCNNode(geometry: innerGeo)
        innerNode.renderingOrder = 23
        breathe(innerNode, from: 1.04, to: 0.97, period: 4.8)
        lotus.addChildNode(innerNode)

        if let veinsGeo = innerGeo.copy() as? SCNGeometry {
            veinsGeo.materials = [HoloStageArt.wire(HoloStageArt.ice, 1.4)]
            let veins = SCNNode(geometry: veinsGeo)
            veins.renderingOrder = 24
            innerNode.addChildNode(veins)
        }

        let core = SCNSphere(radius: 0.09)
        core.segmentCount = 20
        let cm = HoloStageArt.glow(UIColor.white, 6)
        energyGlow.append((cm, 6))
        core.materials = [cm]
        let coreNode = SCNNode(geometry: core)
        coreNode.position = SCNVector3(0, 0.16, 0)
        coreNode.renderingOrder = 12
        breathe(coreNode, from: 0.9, to: 1.2, period: 3.0)
        lotus.addChildNode(coreNode)
        let halo = card(1.5, HoloStageArt.violet, 1.3, tint: true, order: 13)
        halo.position = SCNVector3(0, 0.2, 0)
        lotus.addChildNode(halo)
    }

    /// Holographic neural sphere: two geodesic wire lobes with a fresnel glow, a point cloud inside, and ten bright
    /// pulses racing along great circles.
    private func buildBrain() {
        let brain = SCNNode()
        brain.position = SCNVector3(0, 0.05, 0)
        heroRoot.addChildNode(brain)
        bob(brain, amount: 0.05, period: 6)
        brain.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 30)))

        let ico = HoloStageArt.icosphere(subdivisions: 2)
        let lobe = SIMD3<Float>(0.5, 0.62, 0.84)
        for side in [Float(-1), Float(1)] {
            let wireGeo = HoloStageArt.geodesic(ico, scale: lobe)
            let wm = HoloStageArt.wire(HoloStageArt.violet, 2.6)
            tintEmission.append(wm)
            energyGlow.append((wm, 2.6))
            wireGeo.materials = [wm]
            let wireNode = SCNNode(geometry: wireGeo)
            wireNode.position = SCNVector3(0.23 * side, 0, 0)
            wireNode.renderingOrder = 22
            brain.addChildNode(wireNode)

            let shellGeo = HoloStageArt.geodesic(ico, scale: lobe * 0.995)
            shellGeo.materials = [HoloStageArt.rim(HoloStageArt.lilac, 1.6)]
            let shell = SCNNode(geometry: shellGeo)
            shell.position = SCNVector3(0.23 * side, 0, 0)
            shell.renderingOrder = 21
            brain.addChildNode(shell)
        }

        var rng = HoloStageRNG(21)
        var pts: [SCNVector3] = []
        var rgba: [Float] = []
        let count = 700
        pts.reserveCapacity(count)
        rgba.reserveCapacity(count * 4)
        let palette: [SIMD3<Float>] = [SIMD3<Float>(0.56, 0.40, 1.0), SIMD3<Float>(0.80, 0.89, 1.0),
                                       SIMD3<Float>(0.88, 0.38, 1.0)]
        while pts.count < count {
            let x: Float = rng.range(-1, 1)
            let y: Float = rng.range(-1, 1)
            let z: Float = rng.range(-1, 1)
            if x * x + y * y + z * z > 1 { continue }
            pts.append(SCNVector3(x * 0.68, y * 0.56, z * 0.78))
            let c: SIMD3<Float> = palette[Int(rng.next() * 2.999)]
            let b: Float = 0.4 + 0.9 * rng.next()
            rgba.append(c.x * b)
            rgba.append(c.y * b)
            rgba.append(c.z * b)
            rgba.append(1)
        }
        let cloudGeo = HoloStageArt.points(pts, rgba, size: 0.022, minRadius: 1, maxRadius: 3.5)
        cloudGeo.materials = [HoloStageArt.vertexGlow(1.8)]
        let cloud = SCNNode(geometry: cloudGeo)
        cloud.renderingOrder = 20
        brain.addChildNode(cloud)

        let pulseMat = HoloStageArt.vertexGlow(4)
        for k in 0..<10 {
            let holder = SCNNode()
            holder.eulerAngles = SCNVector3(rng.range(-1.4, 1.4), rng.range(0, 6.28), rng.range(-1.4, 1.4))
            brain.addChildNode(holder)
            var mesh = HoloStageMesh()
            mesh.arc(radius: 0.74 + 0.06 * Float(k % 3), pipe: 0.006, from: -0.75, to: 0, steps: 24, sides: 4,
                     color: SIMD3<Float>(0.85, 0.9, 1.0), tail: 0)
            let streakGeo = mesh.geometry()
            streakGeo.materials = [pulseMat]
            let streak = SCNNode(geometry: streakGeo)
            streak.renderingOrder = 24
            holder.addChildNode(streak)
            let period = Double(rng.range(2.6, 5.4))
            streak.runAction(.repeatForever(.rotateBy(x: 0, y: -2 * .pi, z: 0, duration: period)))
        }

        let core = SCNSphere(radius: 0.06)
        core.segmentCount = 16
        let cm = HoloStageArt.glow(UIColor.white, 5)
        energyGlow.append((cm, 5))
        core.materials = [cm]
        let coreNode = SCNNode(geometry: core)
        coreNode.renderingOrder = 12
        breathe(coreNode, from: 0.85, to: 1.3, period: 2.4)
        brain.addChildNode(coreNode)
        brain.addChildNode(card(1.0, HoloStageArt.violet, 1.0, tint: true, order: 13))
    }

    /// Spiral galaxy: 3,000 points on logarithmic spiral arms in one point geometry, a bright core, a soft disc glow.
    private func buildGalaxy() {
        let tilt = SCNNode()
        tilt.position = SCNVector3(0, 0.05, 0)
        tilt.eulerAngles = SCNVector3(0.52, 0, 0.22)
        heroRoot.addChildNode(tilt)
        let spin = SCNNode()
        tilt.addChildNode(spin)
        spin.runAction(.repeatForever(.rotateBy(x: 0, y: -2 * .pi, z: 0, duration: 80)))

        var rng = HoloStageRNG(7)
        let count = 3000
        var pts: [SCNVector3] = []
        var rgba: [Float] = []
        pts.reserveCapacity(count)
        rgba.reserveCapacity(count * 4)
        let violet = SIMD3<Float>(0.55, 0.62, 0.80)
        let ice = SIMD3<Float>(0.86, 0.92, 1.0)
        let magenta = SIMD3<Float>(0.62, 0.78, 1.0)
        let white = SIMD3<Float>(1.0, 1.0, 1.0)
        let arms = 3
        for i in 0..<count {
            let arm: Int = i % arms
            let f: Float = pow(rng.next(), 0.75)
            let r: Float = 0.06 + f * 1.55
            let wind: Float = log(r / 0.06) * 3.6                   // theta = ln(r / a) / b
            let spread: Float = rng.gauss() * (0.42 - 0.22 * f)
            let theta: Float = Float(arm) * 2 * Float.pi / Float(arms) + wind + spread
            let rr: Float = r + rng.gauss() * 0.05
            let y: Float = rng.gauss() * 0.06 * (1 - 0.7 * f)
            pts.append(SCNVector3(rr * cos(theta), y, rr * sin(theta)))
            let roll: Float = rng.next()
            var c: SIMD3<Float> = roll < 0.5 ? violet : (roll < 0.82 ? ice : magenta)
            let coreMix: Float = max(0, 1 - f * 3)
            c = c + (white - c) * coreMix
            let b: Float = (0.35 + 0.65 * rng.next()) * (0.55 + 0.9 * (1 - f))
            rgba.append(c.x * b)
            rgba.append(c.y * b)
            rgba.append(c.z * b)
            rgba.append(1)
        }
        let geo = HoloStageArt.points(pts, rgba, size: 0.018, minRadius: 0.8, maxRadius: 3.2)
        geo.materials = [HoloStageArt.vertexGlow(1.6)]
        let cloud = SCNNode(geometry: geo)
        cloud.renderingOrder = 22
        spin.addChildNode(cloud)

        let disc = flatGlow(3.6, HoloStageArt.violet, 0.9, tint: true)
        disc.renderingOrder = 20
        tilt.addChildNode(disc)

        let core = SCNSphere(radius: 0.07)
        core.segmentCount = 20
        let cm = HoloStageArt.glow(UIColor.white, 6)
        energyGlow.append((cm, 6))
        core.materials = [cm]
        let coreNode = SCNNode(geometry: core)
        coreNode.renderingOrder = 23
        breathe(coreNode, from: 0.9, to: 1.2, period: 3.6)
        tilt.addChildNode(coreNode)
        tilt.addChildNode(card(1.6, HoloStageArt.lilac, 1.4, tint: false, order: 24))
    }

    /// Portal: ten rings receding along -z into a tunnel, pulsing in sequence, comets riding three of them, a light
    /// at the far end; the beam crosses the tunnel (beamZ).
    private func buildPortal() {
        let tunnel = SCNNode()
        heroRoot.addChildNode(tunnel)
        for i in 0..<10 {
            let r: CGFloat = 1.12 - CGFloat(i) * 0.015
            let t = SCNTorus(ringRadius: r, pipeRadius: i == 0 ? 0.016 : 0.011)
            t.ringSegmentCount = 128
            t.pipeSegmentCount = 6
            let tinted: Bool = i % 2 == 0
            let m = HoloStageArt.glow(tinted ? HoloStageArt.violet : HoloStageArt.ice, tinted ? 2.8 : 2.2)
            if tinted { tintEmission.append(m) }
            t.materials = [m]
            let n = SCNNode(geometry: t)
            n.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            n.position = SCNVector3(0, 0, 0.4 - Float(i))
            n.opacity = 0.35
            n.renderingOrder = 22
            tunnel.addChildNode(n)
            let lead: Double = Double(i) * 0.14
            let cycle = SCNAction.sequence([.wait(duration: lead), .fadeOpacity(to: 1, duration: 0.12),
                                            .fadeOpacity(to: 0.35, duration: 0.8), .wait(duration: 2.6 - 0.92 - lead)])
            n.runAction(.repeatForever(cycle))

            guard i % 3 == 1 else { continue }
            let holder = SCNNode()
            holder.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            holder.position = n.position
            tunnel.addChildNode(holder)
            var mesh = HoloStageMesh()
            mesh.arc(radius: Float(r), pipe: 0.012, from: -1.2, to: 0, steps: 36, sides: 4,
                     color: SIMD3<Float>(0.85, 0.9, 1.0), tail: 0)
            let cometGeo = mesh.geometry()
            cometGeo.materials = [HoloStageArt.vertexGlow(3)]
            let comet = SCNNode(geometry: cometGeo)
            comet.renderingOrder = 23
            holder.addChildNode(comet)
            let lap: CGFloat = i == 4 ? 2 * .pi : -2 * .pi
            comet.runAction(.repeatForever(.rotateBy(x: 0, y: lap, z: 0, duration: 3.2 + Double(i) * 0.3)))
        }

        let far = SCNSphere(radius: 0.16)
        far.segmentCount = 20
        far.materials = [HoloStageArt.glow(UIColor.white, 4)]
        let farNode = SCNNode(geometry: far)
        farNode.position = SCNVector3(0, 0, -9.4)
        farNode.renderingOrder = 21
        tunnel.addChildNode(farNode)
        let farGlow = card(2.4, HoloStageArt.lilac, 1.4, tint: true, order: 21)
        farGlow.position = farNode.position
        tunnel.addChildNode(farGlow)
    }

    /// Listening orb: a smaller crystal orb with three sound rings that expand and fade (energy speeds them up).
    private func buildMic() {
        buildOrb(scale: 0.62, orbitRings: false)
        for i in 0..<3 {
            let t = SCNTorus(ringRadius: 0.5, pipeRadius: 0.005)
            t.ringSegmentCount = 120
            t.pipeSegmentCount = 5
            let m = HoloStageArt.glow(i == 1 ? HoloStageArt.ice : HoloStageArt.violet, 3)
            if i != 1 { tintEmission.append(m) }
            t.materials = [m]
            let n = SCNNode(geometry: t)
            n.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            n.opacity = 0
            n.renderingOrder = 24
            heroRoot.addChildNode(n)
            let grow = SCNAction.scale(to: 2.4, duration: 1.8)
            grow.timingMode = .easeOut
            let cycle = SCNAction.sequence([.scale(to: 1, duration: 0), .fadeOpacity(to: 0.95, duration: 0.12),
                                            .group([grow, .fadeOpacity(to: 0, duration: 1.8)])])
            n.runAction(.sequence([.wait(duration: Double(i) * 0.64), .repeatForever(cycle)]))
        }
    }

    // MARK: building blocks

    /// A camera-facing additive glow card.
    private func card(_ size: CGFloat, _ c: UIColor, _ power: CGFloat, tint: Bool, order: Int) -> SCNNode {
        let p = SCNPlane(width: size, height: size)
        let m = HoloStageArt.sprite(HoloStageArt.glowDisc, c, power)
        if tint { tintMultiply.append(m) }
        p.materials = [m]
        let n = SCNNode(geometry: p)
        n.constraints = [SCNBillboardConstraint()]
        n.renderingOrder = order
        return n
    }

    /// An additive glow lying flat, facing up.
    private func flatGlow(_ size: CGFloat, _ c: UIColor, _ power: CGFloat, tint: Bool) -> SCNNode {
        let p = SCNPlane(width: size, height: size)
        let m = HoloStageArt.sprite(HoloStageArt.glowDisc, c, power)
        if tint { tintMultiply.append(m) }
        p.materials = [m]
        let n = SCNNode(geometry: p)
        n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        return n
    }

    private func bob(_ n: SCNNode, amount: CGFloat, period: Double) {
        let up = SCNAction.moveBy(x: 0, y: amount, z: 0, duration: period / 2)
        up.timingMode = .easeInEaseOut
        let down = SCNAction.moveBy(x: 0, y: -amount, z: 0, duration: period / 2)
        down.timingMode = .easeInEaseOut
        n.runAction(.repeatForever(.sequence([up, down])))
    }

    private func breathe(_ n: SCNNode, from a: CGFloat, to b: CGFloat, period: Double) {
        let grow = SCNAction.scale(to: b, duration: period / 2)
        grow.timingMode = .easeInEaseOut
        let shrink = SCNAction.scale(to: a, duration: period / 2)
        shrink.timingMode = .easeInEaseOut
        n.runAction(.repeatForever(.sequence([grow, shrink])))
    }

    private func loadNebula(still: Bool) {
        guard !nebula.isEmpty else { return }
        if still {
            let pair: (UIImage, UIImage) = HoloStageNebula.images()
            setNebula(pair.0, pair.1)
        } else {
            HoloStageNebula.load { [weak self] outer, inner in
                self?.setNebula(outer, inner)
            }
        }
    }

    private func setNebula(_ outer: UIImage, _ inner: UIImage) {
        for (i, m) in nebula.enumerated() {
            m.emission.contents = i % 2 == 0 ? outer : inner
        }
    }

    // MARK: live controls

    /// energy 0...1: hero motion speed (node.speed, no jumps), sparkle rate, core/rim brightness. tint: main glow hue.
    func apply(energy: CGFloat, tint: UIColor) {
        let e: CGFloat = max(0, min(1, energy))
        if abs(e - lastEnergy) > 0.001 {
            let first: Bool = lastEnergy < 0
            lastEnergy = e
            // (SceneKit nodes have no `speed`; energy shows as sparkle rate + glow instead, so nothing jumps)
            sparkles?.birthRate = 4 + e * 40
            SCNTransaction.begin()
            SCNTransaction.animationDuration = first ? 0 : 0.5
            for (m, base) in energyGlow {
                m.emission.intensity = base * (1 + e * 0.8)
            }
            SCNTransaction.commit()
        }
        let key: SIMD4<Float> = HoloStageArt.components(tint)
        if lastTint != key {
            lastTint = key
            let soft: UIColor = HoloStageArt.mix(tint, UIColor.white, 0.45)
            for m in tintEmission { m.emission.contents = tint }
            for m in tintMultiply { m.multiply.contents = tint }
            for m in tintSoft { m.multiply.contents = soft }
        }
    }

    /// Reset for a new viewer: camera framing, drift, bloom, no leftovers from the intro.
    func prepare(camera: HoloStageCamera, drift: Bool) {
        scene.rootNode.removeAction(forKey: "introFX")
        heroRoot.removeAction(forKey: "reveal")
        heroRoot.scale = SCNVector3(1, 1, 1)
        camNode.camera?.bloomIntensity = 0.9
        parallax.eulerAngles = SCNVector3(0, 0, 0)
        setCamera(camera, animated: false)
        setDrift(drift)
    }

    private struct Framing {
        let eye: SIMD3<Float>
        let target: SIMD3<Float>
        let fov: CGFloat
    }

    private static func framing(_ c: HoloStageCamera) -> Framing {
        switch c {
        case .standard: return Framing(eye: SIMD3<Float>(0, 0.95, 6.6), target: SIMD3<Float>(0, 0, 0), fov: 32)   // hero dead centre (CoreView lays its buttons around it)
        case .low: return Framing(eye: SIMD3<Float>(0, 1.5, 7.4), target: SIMD3<Float>(0, -1.55, 0), fov: 32)
        case .close: return Framing(eye: SIMD3<Float>(0, 0.35, 4.4), target: SIMD3<Float>(0, -0.08, 0), fov: 32)
        case .overhead: return Framing(eye: SIMD3<Float>(0, 6.4, 3.1), target: SIMD3<Float>(0, -1.05, 0), fov: 34)
        }
    }

    func setCamera(_ c: HoloStageCamera, animated: Bool) {
        let f: Framing = HoloStageWorld.framing(c)
        let d: SIMD3<Float> = simd_normalize(f.target - f.eye)
        let pitch: Float = asin(max(-1, min(1, d.y)))
        let pos = SCNVector3(f.eye.x, f.eye.y, f.eye.z)
        let euler = SCNVector3(pitch, 0, 0)
        if animated {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.9
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            camNode.position = pos
            camNode.eulerAngles = euler
            camNode.camera?.fieldOfView = f.fov
            SCNTransaction.commit()
        } else {
            camNode.removeAllActions()
            camNode.position = pos
            camNode.eulerAngles = euler
            camNode.camera?.fieldOfView = f.fov
        }
    }

    /// Slow +-6 degree orbit.
    func setDrift(_ on: Bool) {
        rig.removeAction(forKey: "drift")
        rig.eulerAngles = SCNVector3(0, 0, 0)
        guard on else { return }
        let a = SCNAction.rotateTo(x: 0, y: 0.105, z: 0, duration: 9)
        a.timingMode = .easeInEaseOut
        let b = SCNAction.rotateTo(x: 0, y: -0.105, z: 0, duration: 9)
        b.timingMode = .easeInEaseOut
        rig.runAction(.repeatForever(.sequence([a, b])), forKey: "drift")
    }

    /// Phone tilt -> a small orbit of the camera around the hero.
    func setParallax(_ t: CGSize) {
        parallax.eulerAngles = SCNVector3(Float(-t.height) * 0.04, Float(t.width) * 0.07, 0)
    }

    /// Portrait views fit the field of view across the width, wide views across the height.
    func fit(_ size: CGSize) {
        guard size.width > 1, size.height > 1, let cam = camNode.camera else { return }
        let dir: SCNCameraProjectionDirection = size.width < size.height ? .horizontal : .vertical
        if cam.projectionDirection != dir { cam.projectionDirection = dir }
    }

    // MARK: intro

    /// Camera on the tunnel's axis, in front of the mouth.
    func introStart() {
        camNode.removeAllActions()
        camNode.position = SCNVector3(0, 0.02, 9.5)
        camNode.eulerAngles = SCNVector3(0, 0, 0)
        camNode.camera?.fieldOfView = 32
    }

    /// Fly forward through the rings (easing in), the field of view opening and the bloom spiking at the beam.
    func introFly(_ duration: Double) {
        guard let cam = camNode.camera else { return }
        let span = CGFloat(duration)
        let fx = SCNAction.customAction(duration: duration) { _, t in
            let k: Float = Float(min(1, t / span))
            let d: Float = (k - 0.88) * 9
            let spike: Float = exp(-d * d)
            cam.bloomIntensity = CGFloat(0.9 + 2.4 * spike)
            cam.fieldOfView = CGFloat(32 + 16 * k * k)
        }
        scene.rootNode.runAction(fx, forKey: "introFX")
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeIn)
        camNode.position = SCNVector3(0, 0.02, -6.5)
        SCNTransaction.commit()
    }

    /// The orb materialises: it grows in, the camera eases in from further back, the bloom settles.
    func introReveal() {
        heroRoot.scale = SCNVector3(0.72, 0.72, 0.72)
        let grow = SCNAction.scale(to: 1, duration: 1.2)
        grow.timingMode = .easeOut
        heroRoot.runAction(grow, forKey: "reveal")
        let rest: SCNVector3 = camNode.position
        camNode.position = SCNVector3(rest.x, rest.y + 0.35, rest.z + 1.6)
        let push = SCNAction.move(to: rest, duration: 1.9)
        push.timingMode = .easeOut
        camNode.runAction(push)
        guard let cam = camNode.camera else { return }
        let fx = SCNAction.customAction(duration: 1.0) { _, t in
            let k: Float = Float(min(1, t))
            cam.bloomIntensity = CGFloat(0.9 + 1.8 * (1 - k) * (1 - k))
        }
        scene.rootNode.runAction(fx, forKey: "introFX")
    }
}
