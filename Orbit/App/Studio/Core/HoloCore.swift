import Foundation
import simd

// ORBIT 3.0 phase 5 (Holo): the pure-Swift parts of 3D Capture (#3), the Listing Kit (#40) and the Sign Mockup (#13),
// unit tested on CI with `swift test`. 3D Capture keeps a camera frame each time the phone has moved about 10 cm or
// turned 10 degrees, never while it moves too fast to be sharp, and writes what Rose's PC trains from
// (jarvisx/orbit_holo.py): nerfstudio's transforms.json, with ARKit's camera-to-world poses exactly as ARKit gives
// them (metres, Y up, the camera looking down -Z, which is nerfstudio's own convention), and a binary PLY of ARKit's
// feature points as seed points, coloured from the frames.

enum HoloMath {
    static let minMove: Float = 0.10          // metres between kept frames
    static let minTurn: Float = 10            // or degrees of turn
    static let maxSpeed: Float = 0.6          // metres a second: faster than this blurs
    static let maxSpin: Float = 70            // degrees a second
    static let maxFrames = 200                // the PC takes up to 300; 200 keeps the upload near 40 MB
    static let minFrames = 20                 // the PC needs at least this many
    static let maxSeeds = 200_000             // the PC's cap on seed points
    static let slices = 12                    // the coverage ring on screen

    static func finite(_ m: simd_float4x4) -> Bool {
        for c in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] {
            if !(c.x.isFinite && c.y.isFinite && c.z.isFinite && c.w.isFinite) { return false }
        }
        return true
    }

    static func position(_ m: simd_float4x4) -> SIMD3<Float> {
        SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    /// Metres between two camera positions.
    static func move(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        simd_distance(position(a), position(b))
    }

    /// Degrees between two camera orientations.
    static func turn(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        let r = simd_mul(rotation(a).transpose, rotation(b))
        let c = max(-1, min(1, (r.columns.0.x + r.columns.1.y + r.columns.2.z - 1) / 2))
        return acos(c) * 180 / .pi
    }

    private static func rotation(_ m: simd_float4x4) -> simd_float3x3 {
        simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                      SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                      SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    }

    /// Too fast to be sharp, from two poses `dt` seconds apart.
    static func tooFast(_ a: simd_float4x4, _ b: simd_float4x4, dt: Double) -> Bool {
        guard dt > 0.001 else { return false }
        return move(a, b) / Float(dt) > maxSpeed || turn(a, b) / Float(dt) > maxSpin
    }

    /// Keep this frame? The first always; after that, once the camera has moved 10 cm or turned 10 degrees.
    static func keep(last: simd_float4x4?, now: simd_float4x4) -> Bool {
        guard finite(now) else { return false }
        guard let last else { return true }
        return move(last, now) >= minMove || turn(last, now) >= minTurn
    }

    /// Which compass slice the camera faces (forward is -Z, Y is up), or nil when it looks nearly straight up or down.
    /// Walking around a product or turning in the middle of a room both sweep every slice.
    static func heading(_ m: simd_float4x4, slices: Int = HoloMath.slices) -> Int? {
        let fx = -m.columns.2.x
        let fz = -m.columns.2.z
        guard (fx * fx + fz * fz).squareRoot() > 0.25 else { return nil }
        let a = atan2(fx, fz)                                         // -pi ... pi
        let s = Int(((a + .pi) / (2 * .pi) * Float(slices)).rounded(.down))
        return min(slices - 1, max(0, s))
    }

    /// Where a world point lands in a frame, in pixels from the top left, or nil when it is behind the camera or off
    /// the picture. `cameraToWorld` is ARKit's camera.transform (its camera looks down -Z with Y up, in the picture's
    /// own landscape orientation) and the intrinsics are that frame's.
    static func project(_ p: SIMD3<Float>, cameraToWorld m: simd_float4x4, fx: Float, fy: Float, cx: Float, cy: Float,
                        width: Int, height: Int) -> SIMD2<Float>? {
        let c = simd_mul(m.inverse, SIMD4<Float>(p.x, p.y, p.z, 1))
        guard c.z < -0.02 else { return nil }
        let u = fx * (c.x / -c.z) + cx
        let v = fy * (c.y / c.z) + cy
        guard u.isFinite, v.isFinite, u >= 0, v >= 0, u < Float(width), v < Float(height) else { return nil }
        return SIMD2(u, v)
    }

    /// One camera pixel as RGB. ARKit's captured image is full-range BT.601 Y'CbCr.
    static func rgb(y: UInt8, cb: UInt8, cr: UInt8) -> SIMD3<UInt8> {
        let l = Float(y)
        let b = Float(cb) - 128
        let r = Float(cr) - 128
        return SIMD3(clamp(l + 1.402 * r), clamp(l - 0.344136 * b - 0.714136 * r), clamp(l + 1.772 * b))
    }

    private static func clamp(_ v: Float) -> UInt8 {
        UInt8(max(0, min(255, v.rounded())))
    }
}

enum HoloFiles {
    struct Frame {
        let file: String
        let pose: simd_float4x4
        let fx: Float                         // intrinsics for the saved picture's size
        let fy: Float
        let cx: Float
        let cy: Float
    }

    struct Point {
        var xyz: SIMD3<Float>
        var rgb: SIMD3<UInt8>
    }

    /// images/frame_0007.jpg (jarvisx/orbit_holo.py takes images/[a-z0-9_-]{1,40}.jpg).
    static func frameName(_ n: Int) -> String {
        let s = String(n)
        return "images/frame_" + String(repeating: "0", count: max(0, 4 - s.count)) + s + ".jpg"
    }

    /// nerfstudio's camera file: one lens (the frames' average; autofocus moves it a little) and every frame's pose
    /// as rows. A frame with a broken pose is left out rather than written (JSON can't hold NaN).
    static func transforms(_ frames: [Frame], width: Int, height: Int) -> Data {
        let good = frames.filter {
            HoloMath.finite($0.pose) && [$0.fx, $0.fy, $0.cx, $0.cy].allSatisfy { v in v.isFinite && v > 0 }
        }
        guard !good.isEmpty else { return Data() }
        let n = Double(good.count)
        func mean(_ k: KeyPath<Frame, Float>) -> Double { good.reduce(0) { $0 + Double($1[keyPath: k]) } / n }
        let list: [[String: Any]] = good.map { f in
            let m = f.pose
            let rows: [[Double]] = (0..<4).map { r in
                [Double(m.columns.0[r]), Double(m.columns.1[r]), Double(m.columns.2[r]), Double(m.columns.3[r])]
            }
            return ["file_path": f.file, "transform_matrix": rows]
        }
        let d: [String: Any] = ["camera_model": "OPENCV", "fl_x": mean(\.fx), "fl_y": mean(\.fy), "cx": mean(\.cx),
                                "cy": mean(\.cy), "w": width, "h": height, "frames": list]
        return (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
    }

    /// A binary little-endian PLY of float x, y, z and uchar red, green, blue: the seed points Brush reads.
    static func ply(_ points: [Point]) -> Data {
        let good = points.filter { $0.xyz.x.isFinite && $0.xyz.y.isFinite && $0.xyz.z.isFinite }
        var d = Data(("ply\nformat binary_little_endian 1.0\nelement vertex \(good.count)\n"
                      + "property float x\nproperty float y\nproperty float z\n"
                      + "property uchar red\nproperty uchar green\nproperty uchar blue\nend_header\n").utf8)
        d.reserveCapacity(d.count + good.count * 15)
        for p in good {
            for v in [p.xyz.x, p.xyz.y, p.xyz.z] {
                withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) }
            }
            d.append(contentsOf: [p.rgb.x, p.rgb.y, p.rgb.z])
        }
        return d
    }
}

/// ARKit's feature points as seeds: each point's latest position (ARKit refines them as you move) and colour. New
/// points stop at the PC's cap; ones already kept still update.
struct HoloSeeds {
    private(set) var points: [UInt64: HoloFiles.Point] = [:]

    var count: Int { points.count }

    mutating func add(id: UInt64, xyz: SIMD3<Float>, rgb: SIMD3<UInt8>) {
        guard xyz.x.isFinite, xyz.y.isFinite, xyz.z.isFinite else { return }
        if points[id] == nil && points.count >= HoloMath.maxSeeds { return }
        points[id] = HoloFiles.Point(xyz: xyz, rgb: rgb)
    }

    mutating func clear() {
        points = [:]
    }

    /// In id order, so the same walk always writes the same file.
    var all: [HoloFiles.Point] {
        points.keys.sorted().compactMap { points[$0] }
    }
}

/// The Listing Kit's rooms in the order an agent walks a house. Step names (r01-exterior, r07-bedroom_2) are how the
/// PC groups the photos and keeps their order (jarvisx/orbit_holo.py ROOM_FILE and ROOM_NAMES).
enum ListingRooms {
    struct Room {
        let key: String
        let say: String
        let required: Bool
    }

    static let perRoom = 6                    // the PC uses a room's first six

    static let all: [Room] = [
        Room(key: "exterior", say: "Outside: the front from across the street, level, the whole house in. Then the sides.",
             required: true),
        Room(key: "living", say: "Living room: from a corner at chest height, lights on, blinds open.", required: false),
        Room(key: "kitchen", say: "Kitchen: from the doorway, then along the counters.", required: false),
        Room(key: "dining", say: "Dining area.", required: false),
        Room(key: "primary", say: "Primary bedroom: from the corner by the door.", required: false),
        Room(key: "bedroom", say: "A bedroom.", required: false),
        Room(key: "bedroom_2", say: "Another bedroom.", required: false),
        Room(key: "bath", say: "Bathroom: from the doorway, toilet lid down, towels straight.", required: false),
        Room(key: "bath_2", say: "Another bathroom.", required: false),
        Room(key: "yard", say: "Yard, deck or patio.", required: false),
        Room(key: "garage", say: "Garage.", required: false),
        Room(key: "other", say: "Anything else worth showing: an office, laundry, the view.", required: false),
    ]

    static func step(_ i: Int) -> String {
        let n = String(i + 1)
        return "r" + (n.count < 2 ? "0" + n : n) + "-" + all[i].key
    }
}

enum HoloColor {
    /// "#ff8000" from 0...1 components.
    static func hex(r: Double, g: Double, b: Double) -> String {
        func byte(_ v: Double) -> String {
            let n = Int((max(0, min(1, v.isFinite ? v : 0)) * 255).rounded())
            let s = String(n, radix: 16)
            return s.count < 2 ? "0" + s : s
        }
        return "#" + byte(r) + byte(g) + byte(b)
    }
}
