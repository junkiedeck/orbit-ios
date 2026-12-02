import SceneKit
import UIKit
import simd

// MARK: - Living Earth: the real sun right now, live earthquakes (USGS) and the live ISS, on the planet.
// ORBIT HOLO (2026-11-28): quakes pulse holo magenta, the ISS and its trail are ice and lilac, all lit at 2-4x so they
// bloom under the globe camera's HDR.

/// Headlines from the live layers, for a ticker on Home.
final class LivingEarthFeed: ObservableObject {
    static let shared = LivingEarthFeed()
    @Published var headline: String?
    @Published var iss: String?
}

/// Added under the globe's rotating planet node, so everything sits on the right place on Earth.
final class LivingEarthLayer {
    let root = SCNNode()
    var paused = false
    private let day = SCNNode()
    private let sun = SCNNode()
    private let quakes = SCNNode()
    private let issNode = SCNNode()
    private let trail = SCNNode()
    private var timers: [Timer] = []
    private static let sunMask = 1 << 3

    // ORBIT HOLO palette (Color.holoMagenta, .holoIce, .holoLilac) as UIColors for SceneKit
    private static let magenta = UIColor(red: 0.88, green: 0.38, blue: 1.0, alpha: 1)
    private static let ice = UIColor(red: 0.80, green: 0.89, blue: 1.0, alpha: 1)
    private static let lilac = UIColor(red: 0.77, green: 0.68, blue: 1.0, alpha: 1)

    func build() -> SCNNode {
        // Daylight: Blue Marble on a shell just above the night planet, lit only by a light where the sun really is.
        // The unlit half adds nothing (blend .add), so the city lights show through on the night side.
        let g = EarthGeometry.make()
        let m = SCNMaterial()
        m.lightingModel = .blinn
        if let u = Bundle.main.url(forResource: "earth-day", withExtension: "jpg"), let img = UIImage(contentsOfFile: u.path) {
            m.diffuse.contents = img
            m.diffuse.mipFilter = .linear
        } else {
            m.diffuse.contents = UIColor(red: 0.1, green: 0.25, blue: 0.5, alpha: 1)
        }
        if let u = Bundle.main.url(forResource: "earth-water", withExtension: "png"), let img = UIImage(contentsOfFile: u.path) {
            m.specular.contents = img                       // the oceans catch the sun
            m.shininess = 0.35
        }
        m.ambient.contents = UIColor.black
        m.blendMode = .add
        m.writesToDepthBuffer = false
        g.materials = [m]
        day.geometry = g
        day.scale = SCNVector3(1.0015, 1.0015, 1.0015)
        day.categoryBitMask = Self.sunMask
        day.renderingOrder = 2
        root.addChildNode(day)

        let light = SCNLight()
        light.type = .directional
        light.intensity = 1150
        light.color = UIColor(red: 1.0, green: 0.97, blue: 0.92, alpha: 1)
        light.categoryBitMask = Self.sunMask
        sun.light = light
        root.addChildNode(sun)

        root.addChildNode(quakes)
        let iss = SCNSphere(radius: 0.011)
        iss.firstMaterial = Self.glow(Self.ice, 3.6)
        issNode.geometry = iss
        issNode.opacity = 0
        root.addChildNode(issNode)
        root.addChildNode(trail)

        placeSun()
        loadQuakes()
        loadISS()
        timers = [
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.placeSun() },
            Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.loadQuakes() },
            Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                guard let self, !self.paused else { return }
                self.loadISS()
            },
        ]
        return root
    }

    deinit { timers.forEach { $0.invalidate() } }

    /// Where the sun is overhead right now (declination + equation of time, from the UTC date).
    static func subsolar(_ date: Date = Date()) -> (lat: Double, lon: Double) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let n = Double(cal.ordinality(of: .day, in: .year, for: date) ?? 1)
        let c = cal.dateComponents([.hour, .minute, .second], from: date)
        let hours = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
        let decl = -23.44 * cos(2 * Double.pi / 365 * (n + 10))
        let b = 2 * Double.pi * (n - 81) / 364
        let eot = 9.87 * sin(2 * b) - 7.53 * cos(b) - 1.5 * sin(b)       // minutes
        let lon = (-15 * (hours - 12 + eot / 60) + 540).truncatingRemainder(dividingBy: 360) - 180
        return (decl, lon)
    }

    private func placeSun() {
        let s = Self.subsolar()
        sun.position = globePoint(lat: s.lat, lon: s.lon, r: 10)
        sun.look(at: SCNVector3(0, 0, 0))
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

    private func get(_ url: String, _ done: @escaping ([String: Any]) -> Void) {
        guard let u = URL(string: url) else { return }
        URLSession.shared.dataTask(with: URLRequest(url: u, timeoutInterval: 15)) { d, _, _ in
            guard let d, let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
            DispatchQueue.main.async { done(j) }
        }.resume()
    }

    /// USGS: every M2.5+ quake of the last day as a pulsing ring sized by magnitude.
    private func loadQuakes() {
        get("https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson") { [weak self] j in
            guard let self else { return }
            let feats = (j["features"] as? [[String: Any]] ?? []).prefix(60)
            self.quakes.childNodes.forEach { $0.removeFromParentNode() }
            var bestMag = 0.0
            var bestPlace = ""
            var bestTime = 0.0
            for f in feats {
                guard let geo = f["geometry"] as? [String: Any], let co = geo["coordinates"] as? [Double], co.count >= 2,
                      let pr = f["properties"] as? [String: Any], let mag = pr["mag"] as? Double, mag.isFinite else { continue }
                let lat = co[1], lon = co[0]
                guard abs(lat) <= 90, abs(lon) <= 180 else { continue }
                let p = globePoint(lat: lat, lon: lon, r: 1)
                let up = simd_normalize(simd_float3(p.x, p.y, p.z))
                let ring = SCNNode(geometry: SCNTorus(ringRadius: CGFloat(0.004 * max(1, mag)), pipeRadius: 0.0012))
                ring.geometry?.firstMaterial = Self.glow(Self.magenta, 3.0)
                ring.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: up)
                ring.simdPosition = up * 1.004
                ring.runAction(.repeatForever(.sequence([.group([.scale(to: 2.2, duration: 2), .fadeOut(duration: 2)]),
                                                         .group([.scale(to: 1, duration: 0), .fadeIn(duration: 0)])])))
                self.quakes.addChildNode(ring)
                if mag > bestMag {
                    bestMag = mag
                    bestPlace = pr["place"] as? String ?? "somewhere"
                    bestTime = (pr["time"] as? Double ?? 0) / 1000
                }
            }
            if bestMag > 0 {
                let mins = Int(max(0, Date().timeIntervalSince1970 - bestTime) / 60)
                let ago = mins < 60 ? "\(mins) min ago" : "\(mins / 60) h ago"
                LivingEarthFeed.shared.headline = String(format: "M%.1f", bestMag) + " · " + bestPlace + " · " + ago
            }
        }
    }

    /// The ISS, live: glides to each new fix and leaves a fading trail.
    private func loadISS() {
        get("https://api.wheretheiss.at/v1/satellites/25544") { [weak self] j in
            guard let self, let lat = j["latitude"] as? Double, let lon = j["longitude"] as? Double,
                  lat.isFinite, lon.isFinite else { return }
            let alt = (j["altitude"] as? Double) ?? 420
            let p = globePoint(lat: lat, lon: lon, r: Float(1 + alt / 6371))
            if self.issNode.opacity < 0.5 {
                self.issNode.position = p
                self.issNode.runAction(.fadeIn(duration: 1))
            } else {
                self.issNode.runAction(.move(to: p, duration: 4.8))
            }
            let dot = SCNNode(geometry: SCNSphere(radius: 0.004))
            dot.geometry?.firstMaterial = Self.glow(Self.lilac, 2.2)
            dot.position = p
            dot.runAction(.sequence([.fadeOut(duration: 180), .removeFromParentNode()]))
            self.trail.addChildNode(dot)
            let v = (j["velocity"] as? Double) ?? 27600
            LivingEarthFeed.shared.iss = "ISS · " + String(format: "%.0f° %@  %.0f° %@ · %.0f km/h",
                                                         abs(lat), lat >= 0 ? "N" : "S", abs(lon), lon >= 0 ? "E" : "W", v)
        }
    }
}
