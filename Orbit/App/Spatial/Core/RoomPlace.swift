import Foundation
import simd

// ORBIT 3.0 #28 Room OS, #11 Holo Table and #12 Rose Hologram: the pure parts (unit tested on CI). Live pieces of
// ORBIT go on real surfaces as ARKit anchors named "orbit.place|<kind>". ARKit keeps anchors in its world map, so a
// saved Space keeps them, and they come back where they were once the Space is recognised.

enum PlaceKind: String, CaseIterable, Identifiable {
    case pipeline, calls, money, missions, table, rose

    var id: String { rawValue }

    /// Room OS panels hang on a wall or stand on a table; the Holo Table and Rose need a table or the floor.
    var isPanel: Bool { self != .table && self != .rose }
}

enum PlaceName {
    static let prefix = "orbit.place|"

    static func make(_ kind: PlaceKind) -> String { prefix + kind.rawValue }

    static func kind(_ name: String?) -> PlaceKind? {
        guard let n = name, n.hasPrefix(prefix) else { return nil }
        return PlaceKind(rawValue: String(n.dropFirst(prefix.count)))
    }
}

enum PlaceMath {
    static let panelSize = SIMD2<Float>(0.44, 0.31)          // metres: about a framed A3 print
    static let up = SIMD3<Float>(0, 1, 0)

    /// A surface whose normal is nearer horizontal than vertical is a wall.
    static func isWall(_ normal: SIMD3<Float>) -> Bool {
        let l = simd_length(normal)
        guard l.isFinite, l > 1e-6 else { return false }
        return abs(normal.y / l) < 0.5
    }

    /// `v` with its height taken out, normalised; nil when it points (almost) straight up or down.
    static func flat(_ v: SIMD3<Float>) -> SIMD3<Float>? {
        let f = SIMD3<Float>(v.x, 0, v.z)
        let l = simd_length(f)
        guard l.isFinite, l > 1e-4 else { return nil }
        return f / l
    }

    /// The anchor's transform for a thing put down at `hit`: +Z faces the viewer, +Y is up. On a wall a panel hangs
    /// flat, 1 cm out from it. On a table or the floor a panel stands upright on its bottom edge, and the Holo Table
    /// and Rose sit on it, all turned toward the camera. The table and Rose refuse walls (nil).
    static func transform(_ kind: PlaceKind, hit: SIMD3<Float>, normal: SIMD3<Float>,
                          camera: SIMD3<Float>) -> simd_float4x4? {
        guard hit.x.isFinite, hit.y.isFinite, hit.z.isFinite else { return nil }
        let wall = isWall(normal)
        if wall && !kind.isPanel { return nil }
        let toCamera: SIMD3<Float> = flat(camera - hit) ?? SIMD3<Float>(0, 0, 1)
        var z: SIMD3<Float> = toCamera
        var p: SIMD3<Float> = hit
        if wall {
            z = flat(normal) ?? toCamera
            if simd_dot(z, toCamera) < 0 { z = -z }               // the side of the wall the viewer is on
            p += z * 0.01
        } else if kind.isPanel {
            p += up * (panelSize.y / 2 + 0.01)
        }
        let x: SIMD3<Float> = simd_normalize(simd_cross(up, z))
        return simd_float4x4(SIMD4<Float>(x, 0), SIMD4<Float>(up, 0), SIMD4<Float>(z, 0), SIMD4<Float>(p, 1))
    }
}

/// The Holo Table: the business as a little solar system on a real table, about 60 cm across. Leads are planets
/// on one ring per pipeline stage (won leads orbit closest to the sun), the last 14 days of money are towers around
/// the far rim, and missions ride a tilted ring above.
enum TableLayout {
    static let rings = ["won", "proposal_sent", "demo", "conversation", "contacted", "new"]
    static let ringLabels = ["Won", "Proposal", "Demo", "Talking", "Contacted", "New"]
    static let maxPerRing = 10
    static let rimRadius: Float = 0.30
    static let planetHeight: Float = 0.05

    struct Lead: Equatable {
        var name: String
        var stage: String
        var value: Double
        var hot: Bool
    }

    struct Planet: Equatable {
        var lead: Lead
        var ring: Int
        var position: SIMD3<Float>
        var size: Float
    }

    struct Tower: Equatable {
        var value: Double
        var position: SIMD3<Float>                       // the base
        var height: Float
    }

    static func ring(_ stage: String) -> Int? {
        rings.firstIndex(of: stage == "researched" ? "new" : stage)
    }

    static func ringRadius(_ i: Int) -> Float { 0.07 + Float(i) * 0.034 }

    /// Hot leads first, then the biggest, at most `maxPerRing` a ring, spaced evenly. Lost and unfit leads aren't
    /// in the system.
    static func planets(_ leads: [Lead]) -> [Planet] {
        var out: [Planet] = []
        for i in rings.indices {
            let here: [Lead] = leads.filter { ring($0.stage) == i }
                .sorted { ($0.hot ? 1 : 0, $0.value) > ($1.hot ? 1 : 0, $1.value) }
            let kept: [Lead] = Array(here.prefix(maxPerRing))
            let r: Float = ringRadius(i)
            let start: Float = Float(i) * 0.9                    // each ring starts somewhere else, so no spokes
            for (k, lead) in kept.enumerated() {
                let a: Float = start + 2 * .pi * Float(k) / Float(kept.count)
                out.append(Planet(lead: lead, ring: i, position: SIMD3<Float>(r * sin(a), planetHeight, r * cos(a)),
                                  size: planetSize(lead.value)))
            }
        }
        return out
    }

    /// 6 mm for a lead with no price on it, growing slowly with the deal, 16 mm at most.
    static func planetSize(_ value: Double) -> Float {
        guard value.isFinite, value > 0 else { return 0.006 }
        return min(0.016, 0.006 + 0.0025 * Float(log10(1 + value / 100)))
    }

    /// One tower a day along the far rim (the viewer is at +Z), oldest on the viewer's left, scaled to the best day.
    static func towers(_ daily: [Double], days: Int = 14) -> [Tower] {
        let recent: [Double] = daily.suffix(days).map { $0.isFinite ? max(0, $0) : 0 }
        guard !recent.isEmpty else { return [] }
        let top: Double = recent.max() ?? 0
        let n: Int = recent.count
        return recent.enumerated().map { i, v in
            let t: Float = n == 1 ? 0.5 : Float(i) / Float(n - 1)
            let a: Float = .pi + 1.2 - 2.4 * t
            let h: Float = top > 0 ? 0.004 + 0.11 * Float(v / top) : 0.004
            return Tower(value: v, position: SIMD3<Float>(rimRadius * sin(a), 0, rimRadius * cos(a)), height: h)
        }
    }

    /// Missions on a ring 11 cm out, tilted, about 13 cm above the table; 12 at most.
    static func satellites(_ count: Int) -> [SIMD3<Float>] {
        let n: Int = max(0, min(count, 12))
        guard n > 0 else { return [] }
        let r: Float = 0.11
        let tilt: Float = 0.35
        return (0..<n).map { k in
            let a: Float = 2 * .pi * Float(k) / Float(n)
            let z0: Float = r * cos(a)
            return SIMD3<Float>(r * sin(a), 0.13 + z0 * sin(tilt), z0 * cos(tilt))
        }
    }

    /// After a flick the table keeps turning and slows to a stop in about 2.5 seconds. Radians a second.
    static func coast(_ velocity: Float, dt: Float) -> Float {
        guard velocity.isFinite, dt.isFinite, dt > 0 else { return 0 }
        let v: Float = velocity * exp(-1.8 * dt)
        return abs(v) < 0.02 ? 0 : v
    }

    /// Where a ray meets the level plane at height `y`; nil if it runs parallel, or the plane is behind or far off.
    static func hitLevel(origin o: SIMD3<Float>, direction d: SIMD3<Float>, y: Float) -> SIMD3<Float>? {
        guard abs(d.y) > 1e-5 else { return nil }
        let t: Float = (y - o.y) / d.y
        guard t.isFinite, t > 0, t < 20 else { return nil }
        return o + d * t
    }

    /// The angle of a point around the table's centre, in the table's own frame (0 = toward the viewer, +X = +pi/2).
    static func angle(_ local: SIMD3<Float>) -> Float { atan2(local.x, local.z) }

    /// The smallest turn from angle a to angle b, in (-pi, pi]: grabbing the table turns it with the finger or hand.
    static func turn(from a: Float, to b: Float) -> Float {
        var d: Float = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d <= -.pi { d += 2 * .pi }
        return d
    }
}

/// Rose's voice comes from where she stands. With AirPods head tracking the listener turns with the head, so she stays
/// put in the room when you look away from her.
enum ListenerMath {
    /// Yaw (radians about +Y, turning left is positive) of a camera-to-world transform's forward (-Z) direction.
    static func yaw(_ m: simd_float4x4) -> Float? {
        let forward = -SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        guard let f = PlaceMath.flat(forward) else { return nil }
        return atan2(-f.x, -f.z)
    }

    /// The head's yaw in the room: the phone's yaw when head tracking began (you face your phone), turned by how far
    /// the head has turned since. AirPods heading is in degrees, + = right.
    static func headYaw(cameraYawAtStart: Float, headingAtStart: Double, heading: Double) -> Float {
        cameraYawAtStart - Float((heading - headingAtStart) * .pi / 180)
    }
}
