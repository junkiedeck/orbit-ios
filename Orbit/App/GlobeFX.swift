import QuartzCore
import SceneKit
import UIKit
import simd

// MARK: - GlobeFX: one-shot effects for ORBIT's globe (money meteors, surface shockwaves, light spires).
//
// Every factory returns a self-contained node that animates itself and removes itself when it is done. Positions are in
// the planet's local space (radius 1, the same mapping as globePoint(lat:lon:r:) in Globe.swift: lon 0 faces +Z, east is
// +X, north is +Y), so the caller adds the node under the node that turns with the planet and it rides along:
//
//     planetNode.addChildNode(GlobeFX.meteor(lat: 43.2165, lon: -123.3417, amount: 500))
//     GlobeFX.meteorSound()
//
// Materials are additive constant-lit glows with emission above 1, so they bloom under the globe camera's HDR. Budget per
// effect: about 15 nodes and at most ~110 live particles; textures are painted once in code (no image assets).
// ORBIT HOLO: highlights mix toward ice (not white) and shockwaves and spires leave a violet echo ring; money stays gold.
// HDR (2026-11-28): every glow is lit at 2-4x so it blooms under the globe camera's lowered bloom threshold (0.55).

enum GlobeFX {

    /// Seconds from the meteor being added to the scene until it hits the surface (meteorSound() lands its vault hit here).
    static let meteorImpact: TimeInterval = 1.1

    // MARK: money meteor

    /// A gold meteor streaks in from space on a slanted path, trailing particles, hits (lat, lon) with a white-gold flash
    /// and a gold shockwave on the surface, and a "+$amount" label rises out of the impact and fades. About 2.6 s.
    /// Silent: call meteorSound() alongside it.
    static func meteor(lat: Double, lon: Double, amount: Double) -> SCNNode {
        let fall = GlobeFX.meteorImpact
        let span = Float(fall)
        let f = GlobeFX.surface(lat: lat, lon: lon)
        let root = SCNNode()
        root.name = "GlobeFX.meteor"

        // The path: it comes in from the upper right (between east and north), about 0.9 units out, at a slant, so the
        // streak reads on screen instead of flying straight at the lens.
        let turn = Float.random(in: 0.35...1.2)
        let side: simd_float3 = f.east * cos(turn) + f.north * sin(turn)
        let dir: simd_float3 = simd_normalize(f.up * 0.6 + side * 0.8)
        let end: simd_float3 = f.up * 1.012
        let start: simd_float3 = end + dir * 0.9

        // The head carries the trail: a long gold particle wake and a short white-hot core. Particles live in world space,
        // so they stay where they were born and draw the path.
        let head = SCNNode()
        head.simdPosition = start
        head.addParticleSystem(GlobeFX.trail(color: GlobeFX.gold, size: 0.03, life: 0.5, rate: 150, duration: CGFloat(fall)))
        head.addParticleSystem(GlobeFX.trail(color: GlobeFX.whiteGold, size: 0.022, life: 0.18, rate: 150, duration: CGFloat(fall)))
        root.addChildNode(head)

        let fallPath = SCNAction.customAction(duration: fall) { n, t in
            let k = min(1, Float(t) / span)
            let q = 0.35 * k + 0.65 * k * k                    // already moving, still speeding up
            n.simdPosition = start + (end - start) * q
        }
        let stopTrail = SCNAction.run { n in
            for p in n.particleSystems ?? [] { p.birthRate = 0 }
        }
        head.runAction(SCNAction.sequence([fallPath, stopTrail]))

        // The glowing head itself.
        let glow = GlobeFX.sprite(GlobeFX.flareImage, size: 0.1, power: 3.0)
        glow.opacity = 0
        glow.renderingOrder = 44
        head.addChildNode(glow)
        glow.runAction(SCNAction.sequence([.fadeIn(duration: 0.12), .wait(duration: fall - 0.12), .fadeOut(duration: 0.05)]))

        // A crisp comet tail behind the head, pointing back up the path; it stretches as the meteor speeds up.
        let tail = SCNNode()
        tail.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: simd_normalize(start - end))
        tail.addChildNode(GlobeFX.beam(width: 0.03, height: 0.3, tint: GlobeFX.gold, power: 2.6))
        tail.addChildNode(GlobeFX.beam(width: 0.01, height: 0.2, tint: GlobeFX.whiteGold, power: 3.4))
        tail.scale = SCNVector3(1, 0.3, 1)
        tail.opacity = 0
        head.addChildNode(tail)
        let stretch = SCNAction.customAction(duration: fall) { n, t in
            let k = min(1, Float(t) / span)
            n.scale = SCNVector3(1, 0.3 + 0.7 * k, 1)
        }
        let tailFade = SCNAction.sequence([.fadeIn(duration: 0.15), .wait(duration: fall - 0.15), .fadeOut(duration: 0.05)])
        tail.runAction(SCNAction.group([stretch, tailFade]))

        // Anticipation: the target spot warms up as the meteor closes in.
        let target = GlobeFX.sprite(GlobeFX.dotImage, size: 0.11, tint: GlobeFX.gold, power: 2.2)
        target.simdPosition = f.up * 1.006
        target.opacity = 0
        root.addChildNode(target)
        let warm = SCNAction.fadeOpacity(to: 0.85, duration: fall)
        warm.timingMode = .easeIn
        target.runAction(SCNAction.sequence([warm, .removeFromParentNode()]))

        // Impact: a white-gold flare that pops and settles...
        let flash = GlobeFX.sprite(GlobeFX.flareImage, size: 0.38, power: 3.4)
        flash.simdPosition = end
        flash.opacity = 0
        flash.scale = SCNVector3(0.2, 0.2, 0.2)
        flash.renderingOrder = 45
        root.addChildNode(flash)
        let pop = SCNAction.scale(to: 1, duration: 0.14)
        pop.timingMode = .easeOut
        let flashIn = SCNAction.group([.fadeIn(duration: 0.03), pop])
        let flashOut = SCNAction.group([.fadeOut(duration: 0.7), .scale(to: 0.55, duration: 0.7)])
        flash.runAction(SCNAction.sequence([.wait(duration: fall), flashIn, flashOut]))

        // ...a wide soft burst that feeds the bloom for a moment...
        let burst = GlobeFX.sprite(GlobeFX.dotImage, size: 0.95, tint: GlobeFX.whiteGold, power: 2.0)
        burst.simdPosition = end
        burst.opacity = 0
        burst.scale = SCNVector3(0.5, 0.5, 0.5)
        root.addChildNode(burst)
        let burstOut = SCNAction.group([.fadeOut(duration: 0.4), .scale(to: 1.3, duration: 0.4)])
        burst.runAction(SCNAction.sequence([.wait(duration: fall), .fadeOpacity(to: 0.6, duration: 0.03), burstOut]))

        // ...a gold shockwave running out over the surface, and sparks thrown up off the ground.
        let ground = GlobeFX.anchor(f.up, lift: 1.003)
        root.addChildNode(ground)
        ground.addChildNode(GlobeFX.ring(size: 0.56, tint: GlobeFX.gold, power: 3.4, delay: fall, duration: 0.95))
        ground.addChildNode(GlobeFX.ring(size: 0.34, tint: GlobeFX.whiteGold, power: 2.6, delay: fall + 0.08, duration: 0.75))
        let throwSparks = SCNAction.run { n in
            n.addParticleSystem(GlobeFX.sparks(color: GlobeFX.whiteGold, count: 34, speed: 0.34))
        }
        ground.runAction(SCNAction.sequence([.wait(duration: fall), throwSparks]))

        // The money: "+$500" pops out of the impact, rises and fades, always facing you.
        let label = GlobeFX.moneyLabel(amount)
        label.simdPosition = f.up * 1.05
        label.opacity = 0
        label.scale = SCNVector3(0.5, 0.5, 0.5)
        root.addChildNode(label)
        let top: simd_float3 = f.up * 1.25
        let rise = SCNAction.move(to: SCNVector3(top.x, top.y, top.z), duration: 1.3)
        rise.timingMode = .easeOut
        let bounce = SCNAction.sequence([.scale(to: 1.18, duration: 0.15), .scale(to: 1, duration: 0.15)])
        let labelFade = SCNAction.sequence([.wait(duration: 0.85), .fadeOut(duration: 0.45)])
        let labelLife = SCNAction.group([.fadeIn(duration: 0.1), bounce, rise, labelFade])
        label.runAction(SCNAction.sequence([.wait(duration: fall + 0.04), labelLife]))

        root.runAction(SCNAction.sequence([.wait(duration: fall + 1.5), .removeFromParentNode()]))
        return root
    }

    /// The meteor's sound and feel: a whoosh as it falls, the vault hit (and a heavy haptic) on impact, then coins.
    /// Call it at the same moment the meteor node is added.
    static func meteorSound() {
        SoundFX.shared.play(.whoosh, volume: 0.85)
        DispatchQueue.main.asyncAfter(deadline: .now() + GlobeFX.meteorImpact) {
            SoundFX.shared.play(.vault, volume: 0.95)
            GlobeFX.thump()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + GlobeFX.meteorImpact + 0.4) {
            SoundFX.shared.play(.coin, volume: 0.85)
        }
    }

    // MARK: shockwave

    /// A ring burst on the surface at (lat, lon): two rings racing outward, a core flash and a few sparks.
    /// For wins and scans. About 1.4 s.
    static func shockwave(lat: Double, lon: Double, color: UIColor) -> SCNNode {
        let f = GlobeFX.surface(lat: lat, lon: lon)
        let root = SCNNode()
        root.name = "GlobeFX.shockwave"

        let ground = GlobeFX.anchor(f.up, lift: 1.003)
        root.addChildNode(ground)
        ground.addChildNode(GlobeFX.ring(size: 0.5, tint: color, power: 3.4, delay: 0, duration: 1.0))
        ground.addChildNode(GlobeFX.ring(size: 0.3, tint: GlobeFX.lighter(color, 0.45), power: 2.6, delay: 0.12, duration: 0.8))
        ground.addChildNode(GlobeFX.ring(size: 0.72, tint: GlobeFX.violet, power: 2.4, delay: 0.2, duration: 1.15))     // holo echo
        ground.addParticleSystem(GlobeFX.sparks(color: GlobeFX.lighter(color, 0.35), count: 20, speed: 0.24))

        let core = GlobeFX.sprite(GlobeFX.dotImage, size: 0.16, tint: color, power: 3.2)
        core.simdPosition = f.up * 1.006
        core.opacity = 0
        core.scale = SCNVector3(0.3, 0.3, 0.3)
        root.addChildNode(core)
        let pop = SCNAction.scale(to: 1, duration: 0.12)
        pop.timingMode = .easeOut
        let coreIn = SCNAction.group([.fadeIn(duration: 0.03), pop])
        let coreOut = SCNAction.group([.fadeOut(duration: 0.55), .scale(to: 0.5, duration: 0.55)])
        core.runAction(SCNAction.sequence([coreIn, coreOut]))

        root.runAction(SCNAction.sequence([.wait(duration: 1.4), .removeFromParentNode()]))
        return root
    }

    // MARK: spire

    /// A column of light grows out of the surface at (lat, lon), shimmers, then lifts off and fades, with sparkles
    /// rising inside it and a ring at its foot. For sites built. About 2.7 s.
    static func spire(lat: Double, lon: Double, color: UIColor) -> SCNNode {
        let f = GlobeFX.surface(lat: lat, lon: lon)
        let root = SCNNode()
        root.name = "GlobeFX.spire"

        let ground = GlobeFX.anchor(f.up, lift: 1.002)
        root.addChildNode(ground)

        // The column: a soft wide beam with a hot thin core, grown from the ground up.
        let column = SCNNode()
        column.addChildNode(GlobeFX.beam(width: 0.06, height: 0.46, tint: color, power: 2.6))
        column.addChildNode(GlobeFX.beam(width: 0.014, height: 0.42, tint: GlobeFX.lighter(color, 0.6), power: 3.6))
        column.scale = SCNVector3(1, 0.001, 1)
        ground.addChildNode(column)
        let grow = SCNAction.customAction(duration: 0.55) { n, t in
            let k = min(1, Float(t) / 0.55)
            let e = 1 - (1 - k) * (1 - k) * (1 - k)
            n.scale = SCNVector3(1, max(0.001, e), 1)
        }
        let shimmer = SCNAction.customAction(duration: 1.1) { n, t in
            n.opacity = CGFloat(0.84 + 0.16 * sin(Float(t) * 26))
        }
        let liftOff = SCNAction.group([.fadeOut(duration: 0.8), .moveBy(x: 0, y: 0.12, z: 0, duration: 0.8)])
        column.runAction(SCNAction.sequence([grow, shimmer, liftOff]))

        // A glow at its foot, so it still reads when the column points straight at the camera.
        let foot = GlobeFX.sprite(GlobeFX.dotImage, size: 0.17, tint: color, power: 3.2)
        foot.position = SCNVector3(0, 0.008, 0)
        foot.scale = SCNVector3(0.3, 0.3, 0.3)
        ground.addChildNode(foot)
        let footOut = SCNAction.group([.fadeOut(duration: 0.8), .scale(to: 0.4, duration: 0.8)])
        foot.runAction(SCNAction.sequence([.scale(to: 1.1, duration: 0.18), .scale(to: 0.8, duration: 0.4),
                                           .wait(duration: 1.07), footOut]))

        ground.addChildNode(GlobeFX.ring(size: 0.36, tint: color, power: 3.0, delay: 0, duration: 0.9))
        ground.addChildNode(GlobeFX.ring(size: 0.5, tint: GlobeFX.violet, power: 2.2, delay: 0.15, duration: 1.1))      // holo echo
        ground.addParticleSystem(GlobeFX.fountain(color: GlobeFX.lighter(color, 0.3)))

        root.runAction(SCNAction.sequence([.wait(duration: 2.7), .removeFromParentNode()]))
        return root
    }

    // MARK: geometry helpers

    /// lat/lon in degrees -> a point on a sphere of radius r (the same formula as globePoint in Globe.swift).
    static func point(lat: Double, lon: Double, r: Float) -> simd_float3 {
        let la = (lat.isFinite ? lat : 0) * .pi / 180
        let lo = (lon.isFinite ? lon : 0) * .pi / 180
        return simd_float3(Float(cos(la) * sin(lo)) * r, Float(sin(la)) * r, Float(cos(la) * cos(lo)) * r)
    }

    /// The local frame at (lat, lon): the outward normal, east and north.
    private static func surface(lat: Double, lon: Double) -> (up: simd_float3, east: simd_float3, north: simd_float3) {
        let up = simd_normalize(GlobeFX.point(lat: lat, lon: lon, r: 1))
        var east = simd_cross(simd_float3(0, 1, 0), up)
        if simd_length(east) < 1e-4 { east = simd_float3(1, 0, 0) }        // at a pole any tangent will do
        east = simd_normalize(east)
        return (up, east, simd_cross(up, east))
    }

    /// A node on the surface whose +Y is the outward normal (its X/Z plane is the ground).
    private static func anchor(_ up: simd_float3, lift: Float) -> SCNNode {
        let n = SCNNode()
        n.simdPosition = up * lift
        n.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: up)
        return n
    }

    // MARK: building blocks

    /// Additive, constant-lit glow. `contents` is a UIColor or a white UIImage; `tint` colours a white image.
    private static func material(_ contents: Any, tint: UIColor? = nil, power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = contents
        m.emission.contents = contents
        m.emission.intensity = power
        if let tint { m.multiply.contents = tint }
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    /// A camera-facing glow card.
    private static func sprite(_ image: UIImage, size: CGFloat, tint: UIColor? = nil, power: CGFloat) -> SCNNode {
        let plane = SCNPlane(width: size, height: size)
        plane.materials = [GlobeFX.material(image, tint: tint, power: power)]
        let n = SCNNode(geometry: plane)
        n.constraints = [SCNBillboardConstraint()]
        n.renderingOrder = 44
        return n
    }

    /// A soft beam along the node's +Y from its origin (bright at the base, gone at the tip): two crossed planes, so it
    /// reads as a column from any side.
    private static func beam(width: CGFloat, height: CGFloat, tint: UIColor, power: CGFloat) -> SCNNode {
        let n = SCNNode()
        let m = GlobeFX.material(GlobeFX.beamImage, tint: tint, power: power)
        for i in 0..<2 {
            let plane = SCNPlane(width: width, height: height)
            plane.materials = [m]
            let side = SCNNode(geometry: plane)
            side.position = SCNVector3(0, Float(height) / 2, 0)
            side.eulerAngles = SCNVector3(0, Float(i) * Float.pi / 2, 0)
            side.renderingOrder = 42
            n.addChildNode(side)
        }
        return n
    }

    /// A ring of light lying flat on the ground (an anchor's X/Z plane) that races outward and fades.
    private static func ring(size: CGFloat, tint: UIColor, power: CGFloat, delay: TimeInterval, duration: TimeInterval) -> SCNNode {
        let plane = SCNPlane(width: size, height: size)
        plane.materials = [GlobeFX.material(GlobeFX.ringImage, tint: tint, power: power)]
        let n = SCNNode(geometry: plane)
        n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)          // the plane's normal (+Z) turns to the anchor's +Y
        n.scale = SCNVector3(0.04, 0.04, 0.04)
        n.opacity = 0
        n.renderingOrder = 41
        let grow = SCNAction.scale(to: 1, duration: duration)
        grow.timingMode = .easeOut
        let fadeAway = SCNAction.sequence([.wait(duration: duration * 0.25), .fadeOut(duration: duration * 0.75)])
        n.runAction(SCNAction.sequence([.wait(duration: delay), .fadeOpacity(to: 1, duration: 0.03), .group([grow, fadeAway])]))
        return n
    }

    /// "+$500": gold glowing digits over a soft dark shadow (so they read over bright city lights), facing the camera.
    private static func moneyLabel(_ amount: Double) -> SCNNode {
        let text = SCNText(string: GlobeFX.moneyText(amount), extrusionDepth: 0)
        text.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        text.flatness = 0.2
        text.materials = [GlobeFX.material(GlobeFX.gold, power: 2.4)]
        let digits = SCNNode(geometry: text)
        let (lo, hi) = digits.boundingBox
        digits.pivot = SCNMatrix4MakeTranslation((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, 0)
        let k: Float = 0.0085
        digits.scale = SCNVector3(k, k, k)
        digits.renderingOrder = 48

        let shade = SCNMaterial()
        shade.lightingModel = .constant
        shade.diffuse.contents = GlobeFX.shadowImage
        shade.writesToDepthBuffer = false
        shade.isDoubleSided = true
        shade.transparency = 0.6
        let width = CGFloat(max(0, hi.x - lo.x) * k)
        let card = SCNPlane(width: width * 1.5 + 0.08, height: 0.2)
        card.materials = [shade]
        let shadow = SCNNode(geometry: card)
        shadow.position = SCNVector3(0, 0, -0.004)
        shadow.renderingOrder = 47

        let holder = SCNNode()
        holder.constraints = [SCNBillboardConstraint()]
        holder.addChildNode(shadow)
        holder.addChildNode(digits)
        return holder
    }

    /// "+$500", "+$1,500", "+$79.50".
    private static func moneyText(_ amount: Double) -> String {
        let a = amount.isFinite ? abs(amount) : 0
        let cents = a < 1000 && a.rounded() != a
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = cents ? 2 : 0
        f.maximumFractionDigits = cents ? 2 : 0
        let s = f.string(from: NSNumber(value: a)) ?? String(format: "%.0f", a)
        return "+$" + s
    }

    // MARK: particles

    /// A wake left behind a moving emitter: particles stay where they were born and fade out.
    private static func trail(color: UIColor, size: CGFloat, life: CGFloat, rate: CGFloat, duration: CGFloat) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.particleImage = GlobeFX.dotImage
        p.particleColor = color
        p.blendMode = .additive
        p.isLightingEnabled = false
        p.isLocal = false
        p.loops = false
        p.emissionDuration = duration
        p.birthRate = rate
        p.birthDirection = .random
        p.particleVelocity = 0.025
        p.particleVelocityVariation = 0.02
        p.particleLifeSpan = life
        p.particleLifeSpanVariation = life * 0.3
        p.particleSize = size
        p.particleSizeVariation = size * 0.3
        p.propertyControllers = [.opacity: GlobeFX.fade()]
        return p
    }

    /// A one-shot spray of sparks off the ground (the emitter's +Y is the outward normal).
    private static func sparks(color: UIColor, count: Int, speed: CGFloat) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.particleImage = GlobeFX.dotImage
        p.particleColor = color
        p.blendMode = .additive
        p.isLightingEnabled = false
        p.isLocal = true
        p.loops = false
        p.emissionDuration = 0.05
        p.birthRate = CGFloat(count) / 0.05
        p.birthDirection = .constant
        p.emittingDirection = SCNVector3(0, 1, 0)
        p.spreadingAngle = 80
        p.particleVelocity = speed
        p.particleVelocityVariation = speed * 0.7
        p.dampingFactor = 2.5
        p.particleLifeSpan = 0.65
        p.particleLifeSpanVariation = 0.25
        p.particleSize = 0.013
        p.particleSizeVariation = 0.006
        p.propertyControllers = [.opacity: GlobeFX.fade()]
        return p
    }

    /// Sparkles rising up the spire's column.
    private static func fountain(color: UIColor) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.particleImage = GlobeFX.dotImage
        p.particleColor = color
        p.blendMode = .additive
        p.isLightingEnabled = false
        p.isLocal = true
        p.loops = false
        p.emissionDuration = 1.1
        p.birthRate = 30
        p.birthDirection = .constant
        p.emittingDirection = SCNVector3(0, 1, 0)
        p.spreadingAngle = 7
        p.particleVelocity = 0.26
        p.particleVelocityVariation = 0.12
        p.particleLifeSpan = 1.1
        p.particleLifeSpanVariation = 0.3
        p.particleSize = 0.011
        p.particleSizeVariation = 0.005
        p.propertyControllers = [.opacity: GlobeFX.fade()]
        return p
    }

    /// Particle opacity over its life: full, then easing out to nothing.
    private static func fade() -> SCNParticlePropertyController {
        let a = CAKeyframeAnimation()
        a.values = [NSNumber(value: 1.0), NSNumber(value: 0.55), NSNumber(value: 0.0)]
        a.keyTimes = [NSNumber(value: 0.0), NSNumber(value: 0.4), NSNumber(value: 1.0)]
        return SCNParticlePropertyController(animation: a)
    }

    // MARK: feel

    /// The hit you feel when the meteor lands.
    private static func thump() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    // MARK: colours

    private static let gold = UIColor(red: 1.0, green: 0.8, blue: 0.42, alpha: 1)
    private static let whiteGold = UIColor(red: 1.0, green: 0.95, blue: 0.82, alpha: 1)
    /// ORBIT HOLO violet (Color.holoViolet) for the echo rings.
    private static let violet = UIColor(red: 0.56, green: 0.40, blue: 1.0, alpha: 1)

    /// Mix a colour toward ORBIT HOLO's ice white (Color.holoIce) by k (0...1): the bright core of a ring or column.
    private static func lighter(_ c: UIColor, _ k: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return c }
        let iceR: CGFloat = 0.80, iceG: CGFloat = 0.89, iceB: CGFloat = 1.0
        return UIColor(red: r + (iceR - r) * k, green: g + (iceG - g) * k, blue: b + (iceB - b) * k, alpha: 1)
    }

    // MARK: painted textures (made once, on first use)

    private static func paint(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { ctx in draw(ctx.cgContext) }
    }

    private static func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }

    /// A square image with a radial gradient: stops are (radius 0...1 of the half-width, colour).
    private static func radial(_ px: Int, _ stops: [(CGFloat, UIColor)]) -> UIImage {
        GlobeFX.paint(px, px) { cg in
            let colors = stops.map { $0.1.cgColor } as CFArray
            let locations: [CGFloat] = stops.map { $0.0 }
            guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
            let half = CGFloat(px) / 2
            let c = CGPoint(x: half, y: half)
            cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: half, options: [])
        }
    }

    /// Soft white dot: particles and tinted glows.
    private static let dotImage: UIImage = GlobeFX.radial(64, [
        (0, GlobeFX.rgba(1, 1, 1, 1)), (0.2, GlobeFX.rgba(1, 1, 1, 0.85)), (0.5, GlobeFX.rgba(1, 1, 1, 0.28)),
        (0.75, GlobeFX.rgba(1, 1, 1, 0.07)), (1, GlobeFX.rgba(1, 1, 1, 0))])

    /// White ring with a faint fill: shockwaves (tinted).
    private static let ringImage: UIImage = GlobeFX.radial(256, [
        (0, GlobeFX.rgba(1, 1, 1, 0.05)), (0.55, GlobeFX.rgba(1, 1, 1, 0.03)), (0.78, GlobeFX.rgba(1, 1, 1, 0.22)),
        (0.9, GlobeFX.rgba(1, 1, 1, 1)), (0.95, GlobeFX.rgba(1, 1, 1, 0.5)), (1, GlobeFX.rgba(1, 1, 1, 0))])

    /// White-hot centre into gold: the meteor's head and its impact flash.
    private static let flareImage: UIImage = GlobeFX.radial(128, [
        (0, GlobeFX.rgba(1, 1, 1, 1)), (0.1, GlobeFX.rgba(1, 0.96, 0.85, 1)), (0.28, GlobeFX.rgba(1, 0.82, 0.45, 0.6)),
        (0.55, GlobeFX.rgba(1, 0.72, 0.3, 0.16)), (1, GlobeFX.rgba(1, 0.7, 0.3, 0))])

    /// Soft dark spot behind the money label.
    private static let shadowImage: UIImage = GlobeFX.radial(64, [
        (0, GlobeFX.rgba(0, 0, 0, 0.75)), (0.45, GlobeFX.rgba(0, 0, 0, 0.45)), (1, GlobeFX.rgba(0, 0, 0, 0))])

    /// Beam card: a soft white line across the width, bright at the bottom (the base), gone at the top (the tip).
    private static let beamImage: UIImage = GlobeFX.paint(64, 256) { cg in
        let space = CGColorSpaceCreateDeviceRGB()
        let across = [GlobeFX.rgba(1, 1, 1, 0).cgColor, GlobeFX.rgba(1, 1, 1, 0.25).cgColor, GlobeFX.rgba(1, 1, 1, 1).cgColor,
                      GlobeFX.rgba(1, 1, 1, 0.25).cgColor, GlobeFX.rgba(1, 1, 1, 0).cgColor] as CFArray
        let acrossAt: [CGFloat] = [0, 0.3, 0.5, 0.7, 1]
        if let g = CGGradient(colorsSpace: space, colors: across, locations: acrossAt) {
            cg.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 64, y: 0), options: [])
        }
        // keep what is there, scaled by a top-to-bottom ramp (UIKit context: y = 0 is the top of the image)
        cg.setBlendMode(.destinationIn)
        let along = [GlobeFX.rgba(1, 1, 1, 0).cgColor, GlobeFX.rgba(1, 1, 1, 0.35).cgColor, GlobeFX.rgba(1, 1, 1, 1).cgColor] as CFArray
        let alongAt: [CGFloat] = [0, 0.55, 1]
        if let g = CGGradient(colorsSpace: space, colors: along, locations: alongAt) {
            cg.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 256), options: [])
        }
    }
}
