import Combine
import CoreLocation
import SwiftUI
import UIKit

// MARK: - A business Scout found, and its Opportunity Score.

struct Biz: Identifiable, Hashable {
    enum Tier { case hot, warm, good }

    let id = UUID()
    let name, kind, address, phone, website, town: String
    let distance: Double          // metres from the scan centre, -1 when unknown
    let lat, lon: Double?
    var verified = false          // douglas-web checked it: no website after web, name and phone searches
    var owner = ""                // who to ask for (state licence record)
    var rank: Double = 0          // douglas-web's lead score for checked businesses (trade value, years licensed, web presence)
    var why = ""                  // douglas-web's one-line reason ("licensed 37 years; listed on ...")

    var coord: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var away: String {
        distance < 0 ? "" : distance < 1000 ? "\(Int(distance)) m" : String(format: "%.1f km", distance / 1000)
    }

    /// 0-100: how much this business needs what we sell, from what the map actually says about it.
    /// Plain rules on purpose so every point can be explained on the card (see `reasons`).
    var score: Int { Self.rate(self).score }
    var reasons: [String] { Self.rate(self).reasons }

    var tier: Tier { score >= 70 ? .hot : score >= 45 ? .warm : .good }
    var color: Color { tier == .hot ? .orbitHot : tier == .warm ? .orbitWarm : .orbitGood }
    var tierLabel: String {
        let site = website.lowercased()
        if site.isEmpty { return verified ? "CHECKED: NO WEBSITE" : "NO WEBSITE ON THE MAP" }
        if Biz.socialOnly.contains(where: { site.contains($0) }) { return "SOCIAL PAGE ONLY" }
        if site.hasPrefix("http://") { return "INSECURE WEBSITE" }
        return "HAS A WEBSITE"
    }

    private static let highValue = ["plumb", "electric", "roof", "contract", "hvac", "heating", "dent", "law", "attorney",
                                    "car_repair", "car repair", "auto", "tow", "landscap", "tree", "septic", "excavat",
                                    "construct", "builder", "paint", "clean", "salon", "beauty", "vet", "insurance",
                                    "real estate", "estate_agent", "restaurant", "cafe", "bakery"]
    private static let socialOnly = ["facebook.com", "fb.com", "instagram.com", "yelp.com", "business.site", "linktr.ee",
                                     "wixsite.com", "square.site", "godaddysites.com", "weebly.com", "google.com"]

    private static func rate(_ b: Biz) -> (score: Int, reasons: [String]) {
        var why: [String] = []
        let site = b.website.lowercased()
        let close = b.distance >= 0 && b.distance < 1200
        // Checked businesses: douglas-web already ranked them (40-88) on trade value, years licensed, commercial work
        // and web presence. Spread that over ~45-95 so the list still says who to call FIRST (not a wall of 99s).
        if b.verified && b.rank > 0 {
            var s = Int((b.rank * 1.08).rounded())
            why.append(site.isEmpty ? "Checked: no website anywhere (web, name and phone searched)" : "Checked: only a social page")
            if let years = licensedYears(b.why), years >= 5 { why.append("Licensed \(years) years: established, can pay") }
            if !b.phone.isEmpty { why.append("Phone on the state licence record") }
            if close { s += 4; why.append("Close enough to walk in today") }
            return (max(1, min(s, 97)), why)
        }
        // Map-only businesses: less is known about them, so they top out lower than the best checked ones.
        var s: Int
        if site.isEmpty {
            s = 58; why.append("No website on the map")
        } else if socialOnly.contains(where: { site.contains($0) }) {
            s = 52; why.append("Only a social or free-builder page")
        } else if site.hasPrefix("http://") {
            s = 44; why.append("Website isn't secure (http)")
        } else {
            s = 20; why.append("Has its own website")
        }
        if !b.phone.isEmpty { s += 10; why.append("Phone listed: easy to call") }
        let k = b.kind.lowercased()
        if highValue.contains(where: { k.contains($0) }) { s += 8; why.append("Trade where one job pays for a site") }
        if close { s += 4; why.append("Close enough to walk in today") }
        return (min(s, 85), why)
    }

    /// "licensed 37 years" inside douglas-web's reason line -> 37.
    private static func licensedYears(_ text: String) -> Int? {
        guard let r = text.range(of: "licensed ") else { return nil }
        let digits = text[r.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }
}

// MARK: - Scout: geocode a place (or use where you stand), ask Rose's PC for every business around it, score them.

@MainActor
final class ScoutStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Target { case place(String), coord(CLLocationCoordinate2D, String), here }

    @Published var center: CLLocationCoordinate2D?
    @Published var places: [Biz] = []
    @Published var revealed = 0                    // "opportunity rain": pins land one by one
    @Published var town = ""
    @Published var status = "Scout is warming up…"
    @Published var done = false

    private let lm = CLLocationManager()
    private var rain: Timer?

    var hot: [Biz] { places.filter { $0.tier == .hot } }
    var best: Int { places.map(\.score).max() ?? 0 }

    func start(_ t: Target) {
        done = false
        switch t {
        case .coord(let c, let name):
            town = name
            Task { await scan(c) }
        case .place(let q):
            town = q
            status = "Finding \(q)…"
            Task {
                let marks = try? await CLGeocoder().geocodeAddressString(q)
                if let c = marks?.first?.location?.coordinate {
                    town = marks?.first?.locality ?? q
                    await scan(c)
                } else {
                    status = "Couldn't find \(q). Try \"Town, State\"."
                    done = true
                }
            }
        case .here:
            status = "Finding you…"
            lm.delegate = self
            lm.desiredAccuracy = kCLLocationAccuracyHundredMeters
            if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
            lm.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in
            if s == .authorizedWhenInUse || s == .authorizedAlways { self.lm.requestLocation() }
            if s == .denied { self.status = "Allow Location for ORBIT in Settings to scout where you stand."; self.done = true }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let c = locs.last?.coordinate else { return }
        Task { @MainActor in
            guard self.center == nil else { return }
            await self.scan(c)
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            if self.center == nil { self.status = "Couldn't get your location. Try again outside."; self.done = true }
        }
    }

    private func scan(_ c: CLLocationCoordinate2D) async {
        center = c
        status = "Scout is reading the map street by street…"
        SoundFX.shared.play(.whoosh, volume: 0.6)
        let slow = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.places.isEmpty && !self.done { self.status = "First scan of an area takes ~15 s. Later ones are instant." }
        }
        defer { slow.cancel() }
        let j: [String: Any]
        do {
            j = try await RoseAPI.json("/api/studio/nearby?lat=\(c.latitude)&lon=\(c.longitude)&r=3500", timeout: 60)
        } catch {
            status = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            done = true
            return
        }
        let ps = (j["places"] as? [[String: Any]] ?? []).map { p in
            Biz(name: p["name"] as? String ?? "?", kind: (p["kind"] as? String ?? "").capitalized,
                address: p["address"] as? String ?? "", phone: p["phone"] as? String ?? "",
                website: p["website"] as? String ?? "", town: p["town"] as? String ?? "",
                distance: p["distance"] as? Double ?? -1, lat: p["lat"] as? Double, lon: p["lon"] as? Double,
                verified: p["verified"] as? Bool ?? false, owner: p["owner"] as? String ?? "",
                rank: p["score"] as? Double ?? 0, why: p["why"] as? String ?? "")
        }.sorted { $0.score > $1.score }
        if let t = j["town"] as? String, !t.isEmpty { town = t }
        places = ps
        done = true
        if ps.isEmpty {
            status = (j["error"] as? String).map { "Scout hit a snag: \($0)" } ?? "No businesses on the map here."
            return
        }
        let checked = ps.filter(\.verified).count
        status = "\(hot.count) of \(ps.count) need a real website · best \(best)" + (checked > 0 ? " · \(checked) verified" : "")
        ScoutHistory.add(name: town, lat: c.latitude, lon: c.longitude, hot: hot.count)
        CrewStats.record(.scouted(town: town, found: ps.count, hot: hot.count))     // Scout worker XP + "Scout 1 town"
        TimelapseLog.add(.scout, lat: c.latitude, lon: c.longitude, label: town)   // after ScoutHistory: no double town
        startRain()
    }

    /// Pins fall onto the map one at a time, best first, with a tick and a tap for every hot one.
    private func startRain() {
        revealed = 0
        rain?.invalidate()
        rain = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] t in
            Task { @MainActor in
                guard let self else { t.invalidate(); return }
                guard self.revealed < self.places.count else {
                    t.invalidate()
                    SoundFX.shared.play(.success, volume: 0.7)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    return
                }
                let b = self.places[self.revealed]
                withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { self.revealed += 1 }
                if b.tier == .hot {
                    SoundFX.shared.play(.tick, volume: 0.5, pitch: 1 + Float(b.score - 70) / 60)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                }
            }
        }
    }
}

// MARK: - The pipeline (Rose's lead board on the PC).

struct Lead: Identifiable {
    let id = UUID()
    let name, trade, city, phone, stage, label, action: String
    let days: Int?
    let opportunity: Double?

    init(_ d: [String: Any]) {
        name = d["name"] as? String ?? "?"
        trade = d["trade"] as? String ?? ""
        city = d["city"] as? String ?? ""
        phone = d["phone"] as? String ?? ""
        stage = d["stage"] as? String ?? ""
        label = d["label"] as? String ?? ""
        action = d["action"] as? String ?? ""
        days = d["days"] as? Int
        opportunity = d["opportunity"] as? Double
    }
}

@MainActor
final class OrbitModel: ObservableObject {
    @Published var paired = RoseStore.isPaired
    @Published var counts: [String: Int] = [:]
    @Published var hot: [Lead] = []
    @Published var leads: [Lead] = []
    @Published var markers: [GlobeMarker] = []
    @Published var online: Bool?

    private var geo: [String: CLLocationCoordinate2D] = [:]

    var total: Int { counts.filter { !["lost", "not_fit"].contains($0.key) }.values.reduce(0, +) }

    func refresh() async {
        guard paired else { return }
        guard let j = try? await RoseAPI.json("/api/pipeline?all=1", timeout: 20) else { online = false; return }
        online = true
        counts = (j["counts"] as? [String: Int]) ?? [:]
        hot = (j["hot"] as? [[String: Any]] ?? []).map(Lead.init)
        let cols = j["columns"] as? [[String: Any]] ?? []
        var all = hot
        for c in cols { for l in (c["leads"] as? [[String: Any]] ?? []) where !all.contains(where: { $0.name == (l["name"] as? String) }) {
            all.append(Lead(l))
        } }
        leads = all
        await placeLeads()
    }

    /// Lead towns -> glowing points on the globe (geocoded once per town, on the phone).
    private func placeLeads() async {
        var ms: [GlobeMarker] = []
        for l in leads where !l.city.isEmpty {
            let key = l.city.lowercased()
            if geo[key] == nil, let c = try? await CLGeocoder().geocodeAddressString(l.city + ", Oregon").first?.location?.coordinate {
                geo[key] = c
            }
            if let c = geo[key] {
                let won = l.stage == "won"
                ms.append(GlobeMarker(lat: c.latitude, lon: c.longitude, color: won ? .systemGreen : UIColor(Color.orbitHot), size: 0.014,
                                      pulse: !won))
            }
        }
        for t in ScoutHistory.all {
            ms.append(GlobeMarker(lat: t.lat, lon: t.lon, color: UIColor(Color.holoLilac), size: 0.009, pulse: false))
        }
        markers = ms
    }

    /// After a scan: refresh the globe's town markers without refetching the pipeline.
    func refreshMarkers() async { await placeLeads() }
}

// MARK: - Towns you've scouted: they glow on the globe (kept on the phone).

enum ScoutHistory {
    struct Town: Codable, Hashable { var name: String; var lat: Double; var lon: Double; var hot: Int }

    static var all: [Town] {
        guard let d = UserDefaults.standard.data(forKey: "scouted"),
              let t = try? JSONDecoder().decode([Town].self, from: d) else { return [] }
        return t
    }

    static func add(name: String, lat: Double, lon: Double, hot: Int) {
        var t = all.filter { abs($0.lat - lat) > 0.02 || abs($0.lon - lon) > 0.02 }
        t.append(Town(name: name, lat: lat, lon: lon, hot: hot))
        if let d = try? JSONEncoder().encode(Array(t.suffix(40))) { UserDefaults.standard.set(d, forKey: "scouted") }
        NotificationCenter.default.post(name: .orbitScouted, object: nil)
    }
}

extension Notification.Name {
    static let orbitScouted = Notification.Name("orbitScouted")
}
