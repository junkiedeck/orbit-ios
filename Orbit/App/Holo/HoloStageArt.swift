import CoreImage
import CoreImage.CIFilterBuiltins
import SceneKit
import UIKit
import simd

// ORBIT HOLO STAGE art (2026-11-28): the palette as UIColors, textures painted once (static lets, made on first
// use), the stage materials and shader snippets, the procedural meshes, and the Core Image nebula.
// Glows are constant-lit, additive and never write depth; emission/intensity above ~1 crosses the camera's HDR
// bloom threshold, which is what makes them bloom.

enum HoloStageArt {

    // MARK: palette (HoloKit's Color.holo* as UIColors)

    static let voidBlack = UIColor(red: 0.0, green: 0.0, blue: 0.004, alpha: 1)
    static let blue = UIColor(red: 0.62, green: 0.78, blue: 1.0, alpha: 1)
    static let violet = UIColor(red: 0.80, green: 0.85, blue: 0.95, alpha: 1)
    static let lilac = UIColor(red: 0.90, green: 0.93, blue: 1.0, alpha: 1)
    static let ice = UIColor(red: 0.86, green: 0.92, blue: 1.0, alpha: 1)
    static let magenta = UIColor(red: 0.70, green: 0.80, blue: 1.0, alpha: 1)

    static func components(_ c: UIColor) -> SIMD4<Float> {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return SIMD4<Float>(1, 1, 1, 1) }
        return SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))
    }

    /// a blended toward b by k (0...1).
    static func mix(_ a: UIColor, _ b: UIColor, _ k: Float) -> UIColor {
        let x: SIMD4<Float> = components(a)
        let y: SIMD4<Float> = components(b)
        let m: SIMD4<Float> = x + (y - x) * k
        return UIColor(red: CGFloat(m.x), green: CGFloat(m.y), blue: CGFloat(m.z), alpha: 1)
    }

    /// The SCNView settings every stage uses (60 fps, 2x MSAA, no jitter, the void behind everything).
    static func configure(_ v: SCNView) {
        v.backgroundColor = voidBlack
        v.antialiasingMode = .multisampling2X
        v.isJitteringEnabled = false
        v.preferredFramesPerSecond = 60
        v.autoenablesDefaultLighting = false
        v.allowsCameraControl = false
        v.rendersContinuously = false
        v.isPlaying = false
    }

    // MARK: painted textures (premultiplied RGBA8, drawn once)

    static func paint(_ w: Int, _ h: Int, _ f: (Float, Float) -> SIMD4<Float>) -> UIImage {
        var raw = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let v: Float = (Float(y) + 0.5) / Float(h)
            for x in 0..<w {
                let u: Float = (Float(x) + 0.5) / Float(w)
                let c: SIMD4<Float> = f(u, v)
                let a: Float = unit(c.w)
                let i: Int = (y * w + x) * 4
                raw[i] = byte(c.x * a)
                raw[i + 1] = byte(c.y * a)
                raw[i + 2] = byte(c.z * a)
                raw[i + 3] = byte(a)
            }
        }
        let data = Data(raw) as CFData
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: data),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider,
                               decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: cg)
    }

    private static func unit(_ x: Float) -> Float {
        if x.isNaN { return 0 }
        return max(0, min(1, x))
    }

    private static func byte(_ x: Float) -> UInt8 {
        UInt8(unit(x) * 255)
    }

    /// Soft round particle.
    static let dot: UIImage = HoloStageArt.paint(64, 64) { u, v in
        let dx: Float = u - 0.5
        let dy: Float = v - 0.5
        let d: Float = min(1, (dx * dx + dy * dy).squareRoot() * 2)
        let k: Float = 1 - d
        let a: Float = k * k * (0.4 + 0.6 * k)
        return SIMD4<Float>(1, 1, 1, a)
    }

    /// Four-point star flare (sparkles).
    static let sparkle: UIImage = HoloStageArt.paint(128, 128) { u, v in
        let x: Float = (u - 0.5) * 2
        let y: Float = (v - 0.5) * 2
        let r2: Float = x * x + y * y
        let core: Float = exp(-r2 * 26)
        let fade: Float = max(0, 1 - r2)
        let across: Float = exp(-abs(y) * 60) * max(0, 1 - abs(x))
        let down: Float = exp(-abs(x) * 60) * max(0, 1 - abs(y))
        let a: Float = min(1, core + 0.85 * (across + down) * fade)
        return SIMD4<Float>(1, 1, 1, a)
    }

    /// Radial glow (halos, the pedestal's lens, the pool of light on the floor).
    static let glowDisc: UIImage = HoloStageArt.paint(256, 256) { u, v in
        let x: Float = (u - 0.5) * 2
        let y: Float = (v - 0.5) * 2
        let d: Float = min(1, (x * x + y * y).squareRoot())
        let soft: Float = pow(1 - d, 2.4)
        let core: Float = exp(-d * d * 22)
        let a: Float = min(1, soft * 0.75 + core * 0.35)
        return SIMD4<Float>(1, 1, 1, a)
    }

    /// Volumetric shaft: gaussian across, bright at the base (the image's bottom), fading upward.
    static let beam: UIImage = HoloStageArt.paint(64, 256) { u, v in
        let x: Float = (u - 0.5) * 2
        let across: Float = exp(-x * x * 7)
        let core: Float = exp(-x * x * 120)
        let rise: Float = pow(v, 1.7)
        let foot: Float = min(1, (1 - v) * 30)
        let a: Float = (across * 0.5 + core * 0.5) * (0.08 + 0.92 * rise) * foot
        return SIMD4<Float>(1, 1, 1, a)
    }

    /// Vertical fade for the beam's bright core line.
    static let fadeUp: UIImage = HoloStageArt.paint(4, 256) { _, v in
        let rise: Float = pow(v, 1.3)
        let foot: Float = min(1, (1 - v) * 40)
        return SIMD4<Float>(1, 1, 1, (0.05 + 0.95 * rise) * foot)
    }

    /// Lat-long studio environment for the glass and the glossy discs: a violet horizon, two soft boxes, a ring light.
    static let environment: UIImage = HoloStageArt.paint(512, 256) { u, v in
        var c = SIMD3<Float>(0.012, 0.012, 0.03)
        let bandY: Float = (v - 0.53) * 7
        let band: Float = exp(-bandY * bandY)
        c += SIMD3<Float>(0.22, 0.13, 0.5) * band
        c += SIMD3<Float>(1, 1, 1) * HoloStageArt.softBox(u, v, 0.30, 0.30, 0.06, 0.10)
        c += SIMD3<Float>(0.7, 0.78, 1) * HoloStageArt.softBox(u, v, 0.74, 0.26, 0.03, 0.13)
        c += SIMD3<Float>(0.75, 0.6, 1) * (HoloStageArt.softBox(u, v, 0.5, 0.06, 0.5, 0.02) * 0.6)
        return SIMD4<Float>(min(1, c.x), min(1, c.y), min(1, c.z), 1)
    }

    private static func softBox(_ u: Float, _ v: Float, _ cu: Float, _ cv: Float, _ hw: Float, _ hh: Float) -> Float {
        let dx: Float = max(0, abs(u - cu) - hw) * 40
        let dy: Float = max(0, abs(v - cv) - hh) * 40
        return exp(-(dx * dx + dy * dy))
    }

    /// Shown inside the orb until the Core Image nebula is ready.
    static let nebulaFallback: UIImage = HoloStageArt.paint(64, 32) { u, v in
        let k: Float = 0.5 + 0.5 * sin(u * 18) * sin(v * 9)
        return SIMD4<Float>(0.32 * k, 0.2 * k, 0.75 * k, 1)
    }

    // MARK: materials

    /// Additive emissive colour; blooms when power is above ~1.
    static func glow(_ c: UIColor, _ power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.emission.contents = c
        m.emission.intensity = power
        m.blendMode = .add
        m.writesToDepthBuffer = false
        return m
    }

    /// Additive glow from a white painted image, coloured by `multiply`.
    static func sprite(_ img: UIImage, _ c: UIColor, _ power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.emission.contents = img
        m.emission.intensity = power
        m.multiply.contents = c
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    /// Additive glow whose colour (and HDR brightness) comes from per-vertex colours.
    static func vertexGlow(_ power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.diffuse.intensity = power
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    /// Fresnel rim: bright at grazing angles only, so a sphere gets a glowing limb and flat facets flash as they turn.
    static func rim(_ c: UIColor, _ power: CGFloat) -> SCNMaterial {
        let m = glow(c, power)
        m.shaderModifiers = [.fragment: HoloStageArt.rimShader]
        return m
    }

    /// Holographic wireframe (the triangle edges as thin lines).
    static func wire(_ c: UIColor, _ power: CGFloat) -> SCNMaterial {
        let m = glow(c, power)
        m.fillMode = .lines
        m.isDoubleSided = true
        return m
    }

    /// Clear glass: physically based, almost no roughness, mostly transparent, both layers drawn.
    static func glass(alpha: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.035, green: 0.038, blue: 0.048, alpha: 1)
        m.metalness.contents = NSNumber(value: 0.0)
        m.roughness.contents = NSNumber(value: 0.05)
        m.transparency = alpha
        m.transparencyMode = .dualLayer
        m.writesToDepthBuffer = false
        return m
    }

    /// Dark glossy black (the pedestal discs).
    static func glossy() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.012, green: 0.012, blue: 0.016, alpha: 1)
        m.metalness.contents = NSNumber(value: 0.85)
        m.roughness.contents = NSNumber(value: 0.18)
        return m
    }

    /// A nebula layer inside the orb: the texture as additive light, soft at the silhouette.
    static func nebula(power: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.emission.contents = HoloStageArt.nebulaFallback
        m.emission.intensity = power
        m.emission.wrapS = .repeat
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        m.shaderModifiers = [.fragment: HoloStageArt.softEdgeShader]
        return m
    }

    /// Particle opacity over its life.
    static func opacityKeys(_ values: [Double], _ times: [Double]) -> SCNParticlePropertyController {
        let a = CAKeyframeAnimation()
        a.values = values.map { NSNumber(value: $0) }
        a.keyTimes = times.map { NSNumber(value: $0) }
        return SCNParticlePropertyController(animation: a)
    }

    // MARK: shader snippets (Metal; locals start with "o" so they never shadow SceneKit's names)

    static let rimShader = """
    #pragma body
    float3 oN = normalize(_surface.normal);
    float3 oV = normalize(_surface.view);
    float oF = 1.0 - saturate(abs(dot(oN, oV)));
    float oRim = oF * oF * oF;
    _output.color = float4(_output.color.rgb * oRim, oRim);
    """

    static let softEdgeShader = """
    #pragma body
    float oNdv = saturate(abs(dot(normalize(_surface.normal), normalize(_surface.view))));
    float oK = smoothstep(0.05, 0.8, oNdv);
    _output.color = float4(_output.color.rgb * oK, oK);
    """

    // MARK: geometry

    /// An octahedron (6 vertices, 8 triangles) with flat normals: the crystal diamond.
    static func octahedron(radius w: Float, height h: Float) -> SCNGeometry {
        let top = SIMD3<Float>(0, h, 0)
        let bottom = SIMD3<Float>(0, -h, 0)
        let ring: [SIMD3<Float>] = [SIMD3<Float>(w, 0, 0), SIMD3<Float>(0, 0, w),
                                    SIMD3<Float>(-w, 0, 0), SIMD3<Float>(0, 0, -w)]
        var pos: [SCNVector3] = []
        var nrm: [SCNVector3] = []
        var idx: [UInt32] = []
        for i in 0..<4 {
            let a: SIMD3<Float> = ring[i]
            let b: SIMD3<Float> = ring[(i + 1) % 4]
            for apex in [top, bottom] {
                var tri: [SIMD3<Float>] = [apex, a, b]
                let e1: SIMD3<Float> = tri[1] - tri[0]
                let e2: SIMD3<Float> = tri[2] - tri[0]
                var n: SIMD3<Float> = simd_normalize(simd_cross(e1, e2))
                let centre: SIMD3<Float> = (tri[0] + tri[1] + tri[2]) / 3
                if simd_dot(n, centre) < 0 {
                    tri.swapAt(1, 2)
                    n = -n
                }
                for p in tri {
                    idx.append(UInt32(pos.count))
                    pos.append(SCNVector3(p.x, p.y, p.z))
                    nrm.append(SCNVector3(n.x, n.y, n.z))
                }
            }
        }
        let el = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm)], elements: [el])
    }

    /// Unit icosphere: an icosahedron subdivided `subdivisions` times (2 -> 162 vertices, 320 triangles).
    static func icosphere(subdivisions: Int) -> (vertices: [SIMD3<Float>], triangles: [UInt32]) {
        let t: Float = (1 + Float(5).squareRoot()) / 2
        let seed: [SIMD3<Float>] = [
            SIMD3<Float>(-1, t, 0), SIMD3<Float>(1, t, 0), SIMD3<Float>(-1, -t, 0), SIMD3<Float>(1, -t, 0),
            SIMD3<Float>(0, -1, t), SIMD3<Float>(0, 1, t), SIMD3<Float>(0, -1, -t), SIMD3<Float>(0, 1, -t),
            SIMD3<Float>(t, 0, -1), SIMD3<Float>(t, 0, 1), SIMD3<Float>(-t, 0, -1), SIMD3<Float>(-t, 0, 1)]
        var verts: [SIMD3<Float>] = seed.map { simd_normalize($0) }
        var tris: [UInt32] = [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6,
                              7, 1, 8, 3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10,
                              8, 6, 7, 9, 8, 1]
        for _ in 0..<max(0, subdivisions) {
            var cache: [UInt64: UInt32] = [:]
            var next: [UInt32] = []
            func mid(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let lo: UInt64 = UInt64(min(a, b))
                let hi: UInt64 = UInt64(max(a, b))
                let key: UInt64 = (lo << 32) | hi
                if let hit = cache[key] { return hit }
                let p: SIMD3<Float> = simd_normalize((verts[Int(a)] + verts[Int(b)]) * 0.5)
                verts.append(p)
                let i = UInt32(verts.count - 1)
                cache[key] = i
                return i
            }
            var k = 0
            while k + 2 < tris.count {
                let a: UInt32 = tris[k]
                let b: UInt32 = tris[k + 1]
                let c: UInt32 = tris[k + 2]
                let ab: UInt32 = mid(a, b)
                let bc: UInt32 = mid(b, c)
                let ca: UInt32 = mid(c, a)
                next.append(contentsOf: [a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca])
                k += 3
            }
            tris = next
        }
        return (verts, tris)
    }

    /// A geodesic shell from an icosphere, stretched by `scale`.
    static func geodesic(_ ico: (vertices: [SIMD3<Float>], triangles: [UInt32]), scale: SIMD3<Float>) -> SCNGeometry {
        let pos: [SCNVector3] = ico.vertices.map { v in
            let p: SIMD3<Float> = v * scale
            return SCNVector3(p.x, p.y, p.z)
        }
        let nrm: [SCNVector3] = ico.vertices.map { SCNVector3($0.x, $0.y, $0.z) }
        let el = SCNGeometryElement(indices: ico.triangles, primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm)], elements: [el])
    }

    /// One point-primitive geometry with per-vertex colours (rgba floats; above 1 blooms).
    static func points(_ p: [SCNVector3], _ rgba: [Float], size: CGFloat, minRadius: CGFloat, maxRadius: CGFloat) -> SCNGeometry {
        let data: Data = rgba.withUnsafeBufferPointer { Data(buffer: $0) }
        let colors = SCNGeometrySource(data: data, semantic: .color, vectorCount: p.count, usesFloatComponents: true,
                                       componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
                                       dataOffset: 0, dataStride: MemoryLayout<Float>.size * 4)
        let el = SCNGeometryElement(indices: Array(0..<UInt32(p.count)), primitiveType: .point)
        el.pointSize = size
        el.minimumPointScreenSpaceRadius = minRadius
        el.maximumPointScreenSpaceRadius = maxRadius
        return SCNGeometry(sources: [SCNGeometrySource(vertices: p), colors], elements: [el])
    }
}

// MARK: - Deterministic random (the same galaxy and neural cloud every launch)

struct HoloStageRNG {
    private var state: UInt64

    init(_ seed: UInt64) {
        state = (seed &* 0x9E37_79B9_7F4A_7C15) | 1
    }

    mutating func next() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let bits: UInt64 = (state >> 40) & 0xFF_FFFF
        return Float(bits) / Float(0x100_0000)
    }

    mutating func range(_ lo: Float, _ hi: Float) -> Float {
        lo + (hi - lo) * next()
    }

    /// Roughly normal, mean 0, about +-1.
    mutating func gauss() -> Float {
        let s: Float = next() + next() + next()
        return (s - 1.5) * 1.15
    }
}

// MARK: - Procedural meshes with per-vertex colour

struct HoloStageMesh {
    private var pos: [SCNVector3] = []
    private var nrm: [SCNVector3] = []
    private var col: [Float] = []
    private var idx: [UInt32] = []

    /// A tube along an arc of a circle in the XZ plane (axis +Y). Brightness ramps from `tail` up to 1 at the head
    /// (the end of the arc, or its start with headAtStart), so it reads as a comet when it turns.
    mutating func arc(radius r: Float, pipe: Float, from a0: Float, to a1: Float, steps: Int, sides: Int,
                      color: SIMD3<Float>, tail: Float, headAtStart: Bool = false) {
        let base = UInt32(pos.count)
        for i in 0...steps {
            let t: Float = Float(i) / Float(steps)
            let a: Float = a0 + (a1 - a0) * t
            let ca: Float = cos(a)
            let sa: Float = sin(a)
            let along: Float = headAtStart ? 1 - t : t
            let k: Float = tail + (1 - tail) * along * along
            for j in 0..<sides {
                let b: Float = Float(j) / Float(sides) * 2 * Float.pi
                let cb: Float = cos(b)
                let sb: Float = sin(b)
                let n = SIMD3<Float>(ca * cb, sb, sa * cb)
                let p: SIMD3<Float> = SIMD3<Float>(ca * r, 0, sa * r) + n * pipe
                pos.append(SCNVector3(p.x, p.y, p.z))
                nrm.append(SCNVector3(n.x, n.y, n.z))
                col.append(color.x * k)
                col.append(color.y * k)
                col.append(color.z * k)
                col.append(1)
            }
        }
        for i in 0..<steps {
            for j in 0..<sides {
                let j2: Int = (j + 1) % sides
                let p0: UInt32 = base + UInt32(i * sides + j)
                let p1: UInt32 = base + UInt32(i * sides + j2)
                let p2: UInt32 = base + UInt32((i + 1) * sides + j)
                let p3: UInt32 = base + UInt32((i + 1) * sides + j2)
                idx.append(contentsOf: [p0, p2, p1, p1, p2, p3])
            }
        }
    }

    /// A curved, pointed petal: pointing out along +Z, cupped, curling up at the tip, tilted up by `tilt` and turned
    /// around Y by `yaw`. Colour runs from `fill` in the middle to `edge` at the rim and the tip.
    mutating func petal(length: Float, width: Float, tilt: Float, yaw: Float, cup: Float,
                        fill: SIMD3<Float>, edge: SIMD3<Float>) {
        let rows = 12
        let cols = 6
        let base = UInt32(pos.count)
        let ct: Float = cos(tilt)
        let st: Float = sin(tilt)
        let cy: Float = cos(yaw)
        let sy: Float = sin(yaw)
        for i in 0...rows {
            let s: Float = Float(i) / Float(rows)
            let shape: Float = max(0, sin(Float.pi * pow(s, 0.72)))
            let half: Float = width * shape
            for j in 0...cols {
                let t: Float = Float(j) / Float(cols) * 2 - 1
                let lx: Float = t * half
                let ly: Float = cup * t * t * half + 0.22 * length * s * s
                let lz: Float = s * length
                let ty: Float = ly * ct + lz * st
                let tz: Float = lz * ct - ly * st
                let x: Float = lx * cy + tz * sy
                let z: Float = tz * cy - lx * sy
                pos.append(SCNVector3(x, ty, z))
                nrm.append(SCNVector3(0, 1, 0))
                let rimK: Float = pow(abs(t), 4)
                let tipK: Float = pow(s, 5)
                let k: Float = min(1, rimK * 0.9 + tipK * 0.7)
                let c: SIMD3<Float> = fill + (edge - fill) * k
                col.append(c.x)
                col.append(c.y)
                col.append(c.z)
                col.append(1)
            }
        }
        let w = cols + 1
        for i in 0..<rows {
            for j in 0..<cols {
                let p0: UInt32 = base + UInt32(i * w + j)
                let p1: UInt32 = base + UInt32(i * w + j + 1)
                let p2: UInt32 = base + UInt32((i + 1) * w + j)
                let p3: UInt32 = base + UInt32((i + 1) * w + j + 1)
                idx.append(contentsOf: [p0, p2, p1, p1, p2, p3])
            }
        }
    }

    func geometry() -> SCNGeometry {
        let data: Data = col.withUnsafeBufferPointer { Data(buffer: $0) }
        let colors = SCNGeometrySource(data: data, semantic: .color, vectorCount: pos.count, usesFloatComponents: true,
                                       componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
                                       dataOffset: 0, dataStride: MemoryLayout<Float>.size * 4)
        let el = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm), colors],
                           elements: [el])
    }
}

// MARK: - The nebula inside the orb (Core Image, made once on a background queue)

enum HoloStageNebula {
    private static let lock = NSLock()
    private static var ready: (UIImage, UIImage)?
    private static var waiting: [(UIImage, UIImage) -> Void] = []
    private static var started = false
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// (outer, inner) equirect textures. Calls back at once when ready, otherwise on the main queue when made.
    static func load(_ done: @escaping (UIImage, UIImage) -> Void) {
        lock.lock()
        if let r = ready {
            lock.unlock()
            done(r.0, r.1)
            return
        }
        waiting.append(done)
        let first: Bool = !started
        started = true
        lock.unlock()
        guard first else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let pair: (UIImage, UIImage) = HoloStageNebula.make()
            HoloStageNebula.lock.lock()
            if HoloStageNebula.ready == nil { HoloStageNebula.ready = pair }
            let result: (UIImage, UIImage) = HoloStageNebula.ready ?? pair
            let list = HoloStageNebula.waiting
            HoloStageNebula.waiting = []
            HoloStageNebula.lock.unlock()
            DispatchQueue.main.async {
                for f in list { f(result.0, result.1) }
            }
        }
    }

    /// Synchronous (the still renderer, already on a background queue).
    static func images() -> (UIImage, UIImage) {
        lock.lock()
        if let r = ready {
            lock.unlock()
            return r
        }
        lock.unlock()
        let pair: (UIImage, UIImage) = make()
        lock.lock()
        if ready == nil { ready = pair }
        let r: (UIImage, UIImage) = ready ?? pair
        lock.unlock()
        return r
    }

    private static func make() -> (UIImage, UIImage) {
        let outerRamp: [(Double, Double, Double)] = [(0, 0, 0), (0.10, 0.05, 0.34), (0.42, 0.26, 0.95),
                                                     (0.86, 0.36, 1.0), (0.86, 0.93, 1.0)]
        let innerRamp: [(Double, Double, Double)] = [(0, 0, 0), (0.04, 0.09, 0.42), (0.30, 0.52, 1.0),
                                                     (0.77, 0.68, 1.0), (1, 1, 1)]
        let outer: UIImage? = render(seed: 3, ramp: outerRamp, stretch: 0.55, contrast: 2.6, gamma: 1.5)
        let inner: UIImage? = render(seed: 11, ramp: innerRamp, stretch: 0.8, contrast: 3.0, gamma: 1.9)
        return (outer ?? HoloStageArt.nebulaFallback, inner ?? HoloStageArt.nebulaFallback)
    }

    /// Three octaves of blurred noise -> grey -> contrast -> gamma -> colour ramp, mirrored to 1024 x 512 so the
    /// equirect wraps without a seam.
    private static func render(seed: CGFloat, ramp: [(Double, Double, Double)], stretch: CGFloat,
                               contrast: Float, gamma: Float) -> UIImage? {
        guard let noise = CIFilter.randomGenerator().outputImage, let gradient = rampImage(ramp) else { return nil }
        let half = CGRect(x: 0, y: 0, width: 512, height: 512)
        let shifted: CIImage = noise.transformed(by: CGAffineTransform(translationX: seed * 131, y: seed * 71))
        let o1: CIImage = octave(shifted, scale: 96, stretch: stretch, weight: 0.55, rect: half)
        let o2: CIImage = octave(shifted.transformed(by: CGAffineTransform(translationX: 400, y: 0)),
                                 scale: 30, stretch: stretch, weight: 0.30, rect: half)
        let o3: CIImage = octave(shifted.transformed(by: CGAffineTransform(translationX: 0, y: 300)),
                                 scale: 9, stretch: stretch, weight: 0.15, rect: half)
        let add1 = CIFilter.additionCompositing()
        add1.inputImage = o1
        add1.backgroundImage = o2
        let add2 = CIFilter.additionCompositing()
        add2.inputImage = add1.outputImage
        add2.backgroundImage = o3
        let gray = CIFilter.colorControls()
        gray.inputImage = add2.outputImage
        gray.saturation = 0
        gray.contrast = contrast
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = gray.outputImage
        clamp.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        clamp.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        let curve = CIFilter.gammaAdjust()
        curve.inputImage = clamp.outputImage
        curve.power = gamma
        let map = CIFilter.colorMap()
        map.inputImage = curve.outputImage
        map.gradientImage = gradient
        guard let mapped = map.outputImage?.cropped(to: half) else { return nil }
        let mirror: CIImage = mapped.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 1024, ty: 0))
        let full: CIImage = mirror.composited(over: mapped)
        let rect = CGRect(x: 0, y: 0, width: 1024, height: 512)
        guard let cg = context.createCGImage(full, from: rect) else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func octave(_ noise: CIImage, scale: CGFloat, stretch: CGFloat, weight: CGFloat, rect: CGRect) -> CIImage {
        let scaled: CIImage = noise.transformed(by: CGAffineTransform(scaleX: scale, y: scale * stretch))
        let soft: CIImage = scaled.applyingGaussianBlur(sigma: Double(scale * stretch) * 0.5)
        let m = CIFilter.colorMatrix()
        m.inputImage = soft
        m.rVector = CIVector(x: weight, y: 0, z: 0, w: 0)
        m.gVector = CIVector(x: 0, y: weight, z: 0, w: 0)
        m.bVector = CIVector(x: 0, y: 0, z: weight, w: 0)
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        m.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return (m.outputImage ?? soft).cropped(to: rect)
    }

    private static func rampImage(_ stops: [(Double, Double, Double)]) -> CIImage? {
        guard stops.count >= 2 else { return nil }
        let width = 256
        var raw = [UInt8](repeating: 255, count: width * 4)
        let segments: Double = Double(stops.count - 1)
        for x in 0..<width {
            let p: Double = Double(x) / Double(width - 1) * segments
            let i: Int = min(Int(p), stops.count - 2)
            let f: Double = p - Double(i)
            let a = stops[i]
            let b = stops[i + 1]
            let r: Double = a.0 + (b.0 - a.0) * f
            let g: Double = a.1 + (b.1 - a.1) * f
            let bl: Double = a.2 + (b.2 - a.2) * f
            raw[x * 4] = UInt8(max(0, min(255, (r * 255).rounded())))
            raw[x * 4 + 1] = UInt8(max(0, min(255, (g * 255).rounded())))
            raw[x * 4 + 2] = UInt8(max(0, min(255, (bl * 255).rounded())))
            raw[x * 4 + 3] = 255
        }
        let size = CGSize(width: width, height: 1)
        return CIImage(bitmapData: Data(raw), bytesPerRow: width * 4, size: size, format: .RGBA8,
                       colorSpace: CGColorSpaceCreateDeviceRGB())
    }
}
