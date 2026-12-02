import ARKit
import Metal
import SceneKit
import UIKit
import simd

// ORBIT SPATIAL visuals, all SceneKit and all placed in world space (SceneKit projects them through ARKit's real
// camera every frame: nothing is animated in screen space). Obsidian-chrome language: hairlines, ice accents,
// no neon. Thread-safe builders: plane nodes are built on SceneKit's render thread.

enum SpatialNodes {
    static let ice = UIColor(red: 0.624, green: 0.780, blue: 1.0, alpha: 1)        // chromeIce #9FC7FF
    static let white = UIColor(white: 1, alpha: 1)
    static let warm = UIColor(red: 1.0, green: 0.71, blue: 0.40, alpha: 1)        // chromeWarm

    static let pinPrefix = "orbit.pin|"

    static func material(_ color: UIColor, alpha: CGFloat, overlay: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.transparency = alpha
        m.isDoubleSided = true
        if alpha < 1 || overlay {
            m.writesToDepthBuffer = false
        }
        if overlay {
            m.readsFromDepthBuffer = false
        }
        return m
    }

    // MARK: planes

    /// A detected surface: a hairline outline of ARKit's boundary polygon over a barely-there fill.
    static func plane(_ anchor: ARPlaneAnchor, device: MTLDevice?) -> SCNNode {
        let node = SCNNode()
        node.name = "orbit.plane"
        if let device, let fill = ARSCNPlaneGeometry(device: device) {
            fill.update(from: anchor.geometry)
            fill.firstMaterial = material(ice, alpha: 0.05)
            let f = SCNNode(geometry: fill)
            f.name = "fill"
            f.renderingOrder = -2
            node.addChildNode(f)
        }
        let outline = SCNNode(geometry: outlineGeometry(anchor.geometry.boundaryVertices))
        outline.name = "outline"
        outline.renderingOrder = -1
        node.addChildNode(outline)
        return node
    }

    static func updatePlane(_ node: SCNNode, anchor: ARPlaneAnchor) {
        if let fill = node.childNode(withName: "fill", recursively: false)?.geometry as? ARSCNPlaneGeometry {
            fill.update(from: anchor.geometry)
        }
        node.childNode(withName: "outline", recursively: false)?.geometry =
            outlineGeometry(anchor.geometry.boundaryVertices)
    }

    private static func outlineGeometry(_ boundary: [simd_float3]) -> SCNGeometry {
        let verts: [SCNVector3] = boundary.map { SCNVector3($0.x, $0.y + 0.001, $0.z) }
        var idx: [Int32] = []
        let n = Int32(verts.count)
        if n > 1 {
            for i in 0..<n {
                idx.append(i)
                idx.append((i + 1) % n)
            }
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        g.firstMaterial = material(ice, alpha: 0.55)
        return g
    }

    // MARK: feature points

    static func pointCloud(_ points: [simd_float3]) -> SCNGeometry {
        let verts: [SCNVector3] = points.map { SCNVector3($0.x, $0.y, $0.z) }
        let idx: [Int32] = (0..<Int32(verts.count)).map { $0 }
        let element = SCNGeometryElement(indices: idx, primitiveType: .point)
        element.pointSize = 3
        element.minimumPointScreenSpaceRadius = 1.2
        element.maximumPointScreenSpaceRadius = 2.4
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)], elements: [element])
        g.firstMaterial = material(ice, alpha: 0.75)
        return g
    }

    /// The fitted depth map lifted into the world: near is bright ice, far fades out.
    static func depthCloud(_ points: [simd_float3], distances: [Float]) -> SCNGeometry {
        let verts: [SCNVector3] = points.map { SCNVector3($0.x, $0.y, $0.z) }
        var colors: [Float] = []
        colors.reserveCapacity(points.count * 4)
        for d in distances {
            let f: Float = max(0, min(1, (d - 0.3) / 3.2))            // 0 = near, 1 = far
            colors.append(0.62 + 0.38 * (1 - f))
            colors.append(0.78 + 0.22 * (1 - f))
            colors.append(1.0)
            colors.append(0.95 - 0.7 * f)
        }
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: points.count,
                                            usesFloatComponents: true, componentsPerVector: 4,
                                            bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                            dataStride: MemoryLayout<Float>.size * 4)
        let idx: [Int32] = (0..<Int32(verts.count)).map { $0 }
        let element = SCNGeometryElement(indices: idx, primitiveType: .point)
        element.pointSize = 4
        element.minimumPointScreenSpaceRadius = 1.5
        element.maximumPointScreenSpaceRadius = 3
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), colorSource], elements: [element])
        g.firstMaterial = material(white, alpha: 0.85)
        return g
    }

    // MARK: pins

    /// A pin: a ring on the surface, a hairline stem along the surface normal (anchor +y), a dot and a label.
    static func pin(name: String, ghost: Bool = false) -> SCNNode {
        let root = SCNNode()
        root.name = "orbit.pin"
        let a: CGFloat = ghost ? 0.55 : 1

        let ring = SCNNode(geometry: SCNTube(innerRadius: 0.014, outerRadius: 0.0165, height: 0.0005))
        ring.geometry?.firstMaterial = material(ice, alpha: 0.9 * a)
        root.addChildNode(ring)

        let foot = SCNNode(geometry: SCNCylinder(radius: 0.0028, height: 0.0005))
        foot.geometry?.firstMaterial = material(white, alpha: a)
        root.addChildNode(foot)

        let stemHeight: CGFloat = 0.07
        let stem = SCNNode(geometry: SCNCylinder(radius: 0.0007, height: stemHeight))
        stem.geometry?.firstMaterial = material(ice, alpha: 0.85 * a)
        stem.position = SCNVector3(0, Float(stemHeight / 2), 0)
        root.addChildNode(stem)

        let head = SCNNode(geometry: SCNSphere(radius: 0.0035))
        head.geometry?.firstMaterial = material(white, alpha: a)
        head.position = SCNVector3(0, Float(stemHeight), 0)
        root.addChildNode(head)

        let tag = label(ghost ? "\(name) · moving" : name, dim: ghost)
        tag.name = "label"
        tag.position = SCNVector3(0, Float(stemHeight) + 0.022, 0)
        root.addChildNode(tag)
        return root
    }

    static func setPinLabel(_ pin: SCNNode, text: String) {
        guard let tag = pin.childNode(withName: "label", recursively: true),
              let plane = tag.geometry as? SCNPlane else { return }
        let image: UIImage = labelImage(text, dim: false)
        let h: CGFloat = 0.026
        plane.width = image.size.height > 0 ? h * image.size.width / image.size.height : h * 4
        plane.height = h
        plane.firstMaterial?.diffuse.contents = image
    }

    /// A camera-facing glass pill, drawn over everything.
    static func label(_ text: String, dim: Bool) -> SCNNode {
        let image: UIImage = labelImage(text, dim: dim)
        let h: CGFloat = 0.026
        let w: CGFloat = image.size.height > 0 ? h * image.size.width / image.size.height : h * 4
        let plane = SCNPlane(width: w, height: h)
        let m = material(white, alpha: 1, overlay: true)
        m.diffuse.contents = image
        plane.firstMaterial = m
        let node = SCNNode(geometry: plane)
        node.renderingOrder = 60
        let face = SCNBillboardConstraint()
        face.freeAxes = .all
        node.constraints = [face]
        return node
    }

    static func labelImage(_ text: String, dim: Bool) -> UIImage {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 34, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(white: 1, alpha: dim ? 0.6 : 0.95),
            .kern: 0.6,
        ]
        let size0: CGSize = (text as NSString).size(withAttributes: attrs)
        let size = CGSize(width: ceil(size0.width) + 48, height: ceil(size0.height) + 24)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            let pill = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
            UIColor(white: 0.02, alpha: 0.78).setFill()
            pill.fill()
            ice.withAlphaComponent(dim ? 0.35 : 0.7).setStroke()
            pill.lineWidth = 2
            pill.stroke()
            (text as NSString).draw(at: CGPoint(x: 24, y: 12), withAttributes: attrs)
        }
    }

    // MARK: cursor (where a pointing finger or a pinch lands on a surface)

    static func cursor() -> SCNNode {
        let root = SCNNode()
        let ring = SCNNode(geometry: SCNTube(innerRadius: 0.018, outerRadius: 0.0205, height: 0.0004))
        ring.name = "ring"
        ring.geometry?.firstMaterial = material(ice, alpha: 0.9)
        root.addChildNode(ring)
        let dot = SCNNode(geometry: SCNCylinder(radius: 0.003, height: 0.0004))
        dot.geometry?.firstMaterial = material(white, alpha: 0.95)
        root.addChildNode(dot)
        root.isHidden = true
        return root
    }

    /// Solid on geometry ARKit built; dimmer on an estimated surface.
    static func styleCursor(_ cursor: SCNNode, measured: Bool, pressed: Bool) {
        cursor.opacity = measured ? 1 : 0.5
        cursor.childNode(withName: "ring", recursively: false)?.scale =
            pressed ? SCNVector3(0.72, 1, 0.72) : SCNVector3(1, 1, 1)
    }

    // MARK: locks

    /// A lock: a camera-facing hairline ring with a centre dot and a label. Styled by state (styleLock).
    static func lock(name: String) -> SCNNode {
        let root = SCNNode()
        root.name = "orbit.lock"
        let face = SCNBillboardConstraint()
        face.freeAxes = .all
        let ring = SCNNode()
        ring.name = "ringHolder"
        ring.constraints = [face]
        let torus = SCNNode(geometry: SCNTorus(ringRadius: 0.045, pipeRadius: 0.0011))
        torus.name = "ring"
        torus.geometry?.firstMaterial = material(ice, alpha: 1, overlay: true)
        torus.eulerAngles.x = Float.pi / 2                     // torus axis +y → +z, which the billboard aims at us
        torus.renderingOrder = 70
        ring.addChildNode(torus)
        for i in 0..<4 {                                         // four short ticks: a sight, not a target
            let tick = SCNNode(geometry: SCNCylinder(radius: 0.0009, height: 0.014))
            tick.geometry?.firstMaterial = material(ice, alpha: 1, overlay: true)
            let a: Float = Float(i) * Float.pi / 2
            tick.position = SCNVector3(cos(a) * 0.056, sin(a) * 0.056, 0)
            tick.eulerAngles.z = a + Float.pi / 2
            tick.renderingOrder = 70
            ring.addChildNode(tick)
        }
        let dot = SCNNode(geometry: SCNSphere(radius: 0.0032))
        dot.geometry?.firstMaterial = material(white, alpha: 1, overlay: true)
        dot.renderingOrder = 71
        ring.addChildNode(dot)
        root.addChildNode(ring)
        let tag = label(name, dim: false)
        tag.name = "label"
        tag.position = SCNVector3(0, 0.075, 0)
        root.addChildNode(tag)
        return root
    }

    /// Observed: solid, tight. Occluded/predicting: half-lit and opened up. Re-acquiring: faint. Lost: warm.
    static func styleLock(_ node: SCNNode, state: LockState) {
        let color: UIColor = state == .lost ? warm : ice
        var opacity: CGFloat = 1
        var scale: Float = 1
        switch state {
        case .detected, .tracked, .locked, .moving: break
        case .occluded, .predicting:
            opacity = 0.45
            scale = 1.25
        case .reacquiring:
            opacity = 0.28
            scale = 1.45
        case .lost:
            opacity = 0.8
            scale = 1.1
        }
        guard let holder = node.childNode(withName: "ringHolder", recursively: false) else { return }
        holder.opacity = opacity
        holder.scale = SCNVector3(scale, scale, scale)
        for child in holder.childNodes {
            child.geometry?.firstMaterial?.diffuse.contents = child.geometry is SCNSphere ? white : color
        }
    }

    static func setLabel(_ node: SCNNode, text: String, dim: Bool) {
        guard let tag = node.childNode(withName: "label", recursively: false),
              let plane = tag.geometry as? SCNPlane else { return }
        let image: UIImage = labelImage(text, dim: dim)
        let h: CGFloat = 0.026
        plane.width = image.size.height > 0 ? h * image.size.width / image.size.height : h * 4
        plane.height = h
        plane.firstMaterial?.diffuse.contents = image
    }

    /// Re-renders a bare label node (the node from `label(_:dim:)` itself).
    static func setLabelNode(_ tag: SCNNode, text: String, dim: Bool) {
        guard let plane = tag.geometry as? SCNPlane else { return }
        let image: UIImage = labelImage(text, dim: dim)
        let h: CGFloat = 0.026
        plane.width = image.size.height > 0 ? h * image.size.width / image.size.height : h * 4
        plane.height = h
        plane.firstMaterial?.diffuse.contents = image
    }

    // MARK: zones

    /// A proximity zone: a hairline ring lying on the surface around a lock (torus axis = world up).
    static func zone() -> SCNNode {
        let root = SCNNode()
        root.name = "orbit.zone"
        let ring = SCNNode(geometry: SCNTorus(ringRadius: 0.3, pipeRadius: 0.0012))
        ring.name = "ring"
        ring.geometry?.firstMaterial = material(ice, alpha: 0.6, overlay: true)
        ring.renderingOrder = 68
        root.addChildNode(ring)
        let tag = label("zone 30 cm", dim: true)
        tag.name = "label"
        root.addChildNode(tag)
        return root
    }

    static func sizeZone(_ node: SCNNode, radius: Float, active: Bool) {
        if let ring = node.childNode(withName: "ring", recursively: false), let torus = ring.geometry as? SCNTorus {
            if abs(Float(torus.ringRadius) - radius) > 0.001 { torus.ringRadius = CGFloat(radius) }
            torus.firstMaterial?.diffuse.contents = active ? white : ice
            ring.opacity = active ? 1 : 0.6
        }
        if let tag = node.childNode(withName: "label", recursively: false) {
            tag.position = SCNVector3(radius, 0.012, 0)
            let text: String = String(format: "zone %.0f cm%@", radius * 100, active ? " · inside" : "")
            if tag.geometry?.name != text {                  // re-render only when the text changes
                tag.geometry?.name = text
                setLabelNode(tag, text: text, dim: !active)
            }
        }
    }

    /// A hairline through recent filtered positions.
    static func trail(_ points: [simd_float3]) -> SCNGeometry? {
        guard points.count >= 2 else { return nil }
        let verts: [SCNVector3] = points.map { SCNVector3($0.x, $0.y, $0.z) }
        var idx: [Int32] = []
        for i in 0..<(verts.count - 1) {
            idx.append(Int32(i))
            idx.append(Int32(i + 1))
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        g.firstMaterial = material(ice, alpha: 0.5, overlay: true)
        return g
    }

    // MARK: hand skeleton

    /// 21 joints and the bones between them, drawn over the scene. Joint nodes are named by HandJoint raw value,
    /// bones "bone.i".
    static func hand() -> SCNNode {
        let root = SCNNode()
        root.name = "orbit.hand"
        root.renderingOrder = 80
        for j in HandJoint.allCases {
            let tip: Bool = HandJoint.tips.contains(j)
            let s = SCNSphere(radius: tip ? 0.0042 : 0.0026)
            s.segmentCount = 12
            s.firstMaterial = material(tip ? white : ice, alpha: tip ? 0.95 : 0.7, overlay: true)
            let n = SCNNode(geometry: s)
            n.name = j.rawValue
            n.renderingOrder = 82
            root.addChildNode(n)
        }
        for (i, _) in HandJoint.bones.enumerated() {
            let c = SCNCylinder(radius: 0.0011, height: 1)
            c.radialSegmentCount = 6
            c.firstMaterial = material(ice, alpha: 0.45, overlay: true)
            let n = SCNNode(geometry: c)
            n.name = "bone.\(i)"
            n.renderingOrder = 81
            root.addChildNode(n)
        }
        let pinch = SCNNode(geometry: SCNTorus(ringRadius: 0.011, pipeRadius: 0.0008))
        pinch.geometry?.firstMaterial = material(white, alpha: 0.95, overlay: true)
        pinch.name = "pinch"
        pinch.renderingOrder = 83
        pinch.opacity = 0
        root.addChildNode(pinch)
        root.isHidden = true
        return root
    }

    /// Moves the skeleton to world joint positions. Joints not in `world` are hidden.
    static func pose(_ hand: SCNNode, world: [HandJoint: simd_float3], pinch: simd_float3?, pinching: Bool,
                     cameraForward: simd_float3) {
        for j in HandJoint.allCases {
            guard let n = hand.childNode(withName: j.rawValue, recursively: false) else { continue }
            if let p = world[j] {
                n.simdPosition = p
                n.isHidden = false
            } else {
                n.isHidden = true
            }
        }
        for (i, bone) in HandJoint.bones.enumerated() {
            guard let n = hand.childNode(withName: "bone.\(i)", recursively: false) else { continue }
            if let a = world[bone.0], let b = world[bone.1] {
                place(n, from: a, to: b)
                n.isHidden = false
            } else {
                n.isHidden = true
            }
        }
        if let ring = hand.childNode(withName: "pinch", recursively: false) {
            if let p = pinch {
                ring.simdPosition = p
                // Face the camera: the torus axis (+y) along the view direction.
                ring.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: -cameraForward)
            }
            ring.opacity = pinching ? 1 : 0
        }
        hand.isHidden = false
    }

    static func place(_ node: SCNNode, from a: simd_float3, to b: simd_float3) {
        let d: simd_float3 = b - a
        let length: Float = simd_length(d)
        node.simdPosition = (a + b) * 0.5
        node.simdScale = simd_float3(1, max(length, 0.0001), 1)
        if length > 0.0001 {
            node.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: d / length)
        }
    }
}
