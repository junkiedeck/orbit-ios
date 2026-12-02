import CoreLocation
import MapKit
import SwiftUI
import UIKit

// MARK: - Opportunity heatmap: where the businesses with no real website cluster on Scout's 3D city map, so you
// know which street to walk. Pure math on Scout's results: no network, no Rose usage.
//
// Heat per business = score - 40, only for score >= 60 (no website, or only a social / free-builder page).
// Businesses are binned into ~200 m grid cells (equirectangular approximation, fine at town scale). Each cell glows
// as 2-3 stacked MapCircles (biggest and faintest first) coloured electric blue -> violet -> hot magenta (ORBIT HOLO)
// as the heat rises, and the hottest cells get a bright ice-white rim (ORBIT HOLO's hot edge).

/// One glowing disc of the heatmap. A cell draws 2 or 3 of these on the same centre.
struct HeatmapRing: Identifiable {
    let id: String
    let center: CLLocationCoordinate2D
    let radius: CLLocationDistance
    let fill: Color
    let edge: Color
    let edgeWidth: CGFloat
}

/// A business that heats the map (score >= 60 and a map position).
struct HeatmapPoint {
    let biz: Biz
    let coord: CLLocationCoordinate2D
    let heat: Double
}

/// One ~200 m grid cell and the hot businesses inside it.
struct HeatmapCell {
    let key: String
    var weight: Double = 0
    var latSum: Double = 0           // heat-weighted, so the glow sits where the heat is, not on the grid corner
    var lonSum: Double = 0
    var points: [HeatmapPoint] = []

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latSum / weight, longitude: lonSum / weight)
    }
}

/// A cluster worth walking: "Hot zone: 7 businesses with no site within 200 m of SE Jackson St".
struct HeatmapHotZone: Identifiable {
    let id: String
    let center: CLLocationCoordinate2D   // heat-weighted centre of the cluster
    let count: Int                       // businesses scoring 60+ (no real website) in the cluster
    let avgScore: Int
    let label: String                    // the street most of them are on, else the best business's name
    let onStreet: Bool                   // true when `label` is a street
    let noSite: Int                      // of `count`, how many have no website at all
    let best: Biz?                       // the highest-scoring business in the zone (open its card, fly to it)
    let heat: Double                     // 0...1, drives the colour

    var color: Color { HeatmapMath.color(heat) }

    /// One line for the card strip.
    var headline: String {
        let who = count == 1 ? "1 business" : "\(count) businesses"
        let what = noSite == count ? "no site" : "no real site"
        let place = onStreet ? "within \(Int(HeatmapMath.cellMeters)) m of \(label)" : "around \(label)"
        return "Hot zone: \(who) with \(what) \(place)"
    }
}

enum HeatmapMath {
    /// Grid cell size, and the "within" radius of a hot zone.
    static let cellMeters: Double = 200
    /// Only businesses scoring this or more heat the map.
    static let minScore = 60
    /// MapKit draws every MapCircle as its own overlay renderer, so the layer stays under this many circles.
    /// Cells are added hottest first; once the budget is spent the weakest cells are dropped (not merged), which
    /// only ever loses the faint single-business fringe far from any cluster.
    static let maxCircles = 150
    private static let metersPerDegree = 111_320.0

    private static let streetWords: Set<String> = [
        "st", "street", "ave", "av", "avenue", "rd", "road", "blvd", "boulevard", "hwy", "highway", "dr", "drive",
        "ln", "lane", "way", "pl", "place", "ct", "court", "pkwy", "parkway", "loop", "cir", "circle", "ter",
        "terrace", "trl", "trail", "plaza", "sq", "square", "row", "alley",
    ]
    private static let unitWords: Set<String> = ["suite", "ste", "unit", "apt", "bldg", "building"]

    /// How much one business heats the map: score - 40 when it scores 60+, else nothing.
    static func heat(_ b: Biz) -> Double {
        let s = b.score
        return s >= minScore ? Double(s - 40) : 0
    }

    /// ORBIT HOLO heat: electric blue (one weak lead) -> violet -> hot magenta (a street full of them).
    static func color(_ heat: Double) -> Color {
        let t = min(max(heat, 0), 1)
        if t < 0.5 {
            let k = t / 0.5
            return Color(red: 0.30 + 0.28 * k, green: 0.55 - 0.15 * k, blue: 1.0)
        }
        let k = (t - 0.5) / 0.5
        return Color(red: 0.58 + 0.42 * k, green: 0.40 - 0.06 * k, blue: 1.0 - 0.14 * k)
    }

    /// Every business that heats the map and has a position.
    static func points(_ places: [Biz]) -> [HeatmapPoint] {
        var out: [HeatmapPoint] = []
        for b in places {
            guard let c = b.coord, c.latitude.isFinite, c.longitude.isFinite else { continue }
            let h = heat(b)
            if h > 0 { out.append(HeatmapPoint(biz: b, coord: c, heat: h)) }
        }
        return out
    }

    /// Latitude used for the east-west metre scale, rounded to half a degree so the grid doesn't shift between renders.
    private static func refLatitude(_ pts: [HeatmapPoint]) -> Double {
        guard !pts.isEmpty else { return 0 }
        var sum = 0.0
        for p in pts { sum += p.coord.latitude }
        return (sum / Double(pts.count) * 2).rounded() / 2
    }

    private static func metersPerDegreeLon(_ lat: Double) -> Double {
        metersPerDegree * max(cos(lat * Double.pi / 180), 0.01)
    }

    /// Hot businesses binned into ~200 m cells, hottest first.
    static func cells(from places: [Biz]) -> [HeatmapCell] {
        let pts = points(places)
        guard !pts.isEmpty else { return [] }
        let dLat = cellMeters / metersPerDegree
        let dLon = cellMeters / metersPerDegreeLon(refLatitude(pts))
        var bins: [String: HeatmapCell] = [:]
        for p in pts {
            let ix = Int((p.coord.longitude / dLon).rounded(.down))
            let iy = Int((p.coord.latitude / dLat).rounded(.down))
            let key = "\(ix):\(iy)"
            var cell = bins[key] ?? HeatmapCell(key: key)
            cell.weight += p.heat
            cell.latSum += p.coord.latitude * p.heat
            cell.lonSum += p.coord.longitude * p.heat
            cell.points.append(p)
            bins[key] = cell
        }
        return bins.values.sorted { $0.weight == $1.weight ? $0.key < $1.key : $0.weight > $1.weight }
    }

    /// The circles HeatmapLayer draws (at most `maxCircles`).
    static func rings(from places: [Biz]) -> [HeatmapRing] {
        let all = cells(from: places)
        guard let top = all.first?.weight, top > 0 else { return [] }
        var out: [HeatmapRing] = []
        for (rank, cell) in all.enumerated() {
            // Half relative to this town's hottest cell, half absolute (about 4-5 hot businesses = full heat),
            // so one lonely lead never glows magenta.
            let heat = min(1, 0.55 * (cell.weight / top) + 0.45 * min(1, cell.weight / 200))
            let layers = heat >= 0.45 ? 3 : 2
            if out.count + layers > maxCircles { continue }
            let c = color(heat)
            let center = cell.center
            let core = 35 + 60 * heat                     // metres
            let rim = rank < 3 && heat >= 0.6
            if layers == 3 {
                out.append(HeatmapRing(id: cell.key + "/o", center: center, radius: core * 2.1,
                                       fill: c.opacity(0.08 + 0.08 * heat), edge: .clear, edgeWidth: 0))
                out.append(HeatmapRing(id: cell.key + "/m", center: center, radius: core * 1.45,
                                       fill: c.opacity(0.14 + 0.10 * heat), edge: .clear, edgeWidth: 0))
            } else {
                out.append(HeatmapRing(id: cell.key + "/o", center: center, radius: core * 1.8,
                                       fill: c.opacity(0.08 + 0.06 * heat), edge: .clear, edgeWidth: 0))
            }
            out.append(HeatmapRing(id: cell.key + "/c", center: center, radius: core,
                                   fill: c.opacity(0.30 + 0.26 * heat),
                                   edge: rim ? Color.holoIce.opacity(0.95) : .clear, edgeWidth: rim ? 1.6 : 0))
        }
        return out
    }

    /// The best clusters to walk, best first. Greedy: take the hot business whose 200 m neighbourhood holds the most
    /// heat, make that a zone, remove its members, repeat.
    static func zones(from places: [Biz], top: Int = 3) -> [HeatmapHotZone] {
        var pool = points(places)
        guard !pool.isEmpty, top > 0 else { return [] }
        let kx = metersPerDegreeLon(refLatitude(pool))
        let ky = metersPerDegree
        let r2 = cellMeters * cellMeters
        func near(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Bool {
            let dx = (a.longitude - b.longitude) * kx
            let dy = (a.latitude - b.latitude) * ky
            return dx * dx + dy * dy <= r2
        }
        var out: [HeatmapHotZone] = []
        while out.count < top && !pool.isEmpty {
            var bestIndex = 0
            var bestHeat = -1.0
            for i in pool.indices {
                var h = 0.0
                for p in pool where near(pool[i].coord, p.coord) { h += p.heat }
                if h > bestHeat { bestHeat = h; bestIndex = i }
            }
            let seed = pool[bestIndex].coord
            let members = pool.filter { near(seed, $0.coord) }
            pool.removeAll { near(seed, $0.coord) }
            out.append(zone(members, rank: out.count))
        }
        return out
    }

    private static func zone(_ pts: [HeatmapPoint], rank: Int) -> HeatmapHotZone {
        var weight = 0.0, lat = 0.0, lon = 0.0
        var scoreSum = 0, noSite = 0
        var best: Biz?
        for p in pts {
            weight += p.heat
            lat += p.coord.latitude * p.heat
            lon += p.coord.longitude * p.heat
            scoreSum += p.biz.score
            if p.biz.website.isEmpty { noSite += 1 }
            if best == nil || p.biz.score > (best?.score ?? 0) { best = p.biz }
        }
        let n = max(pts.count, 1)
        let w = max(weight, 0.0001)
        let street = commonStreet(pts)
        let label = street ?? best?.name ?? "this block"
        return HeatmapHotZone(id: "\(rank):\(label)",
                              center: CLLocationCoordinate2D(latitude: lat / w, longitude: lon / w),
                              count: pts.count,
                              avgScore: Int((Double(scoreSum) / Double(n)).rounded()),
                              label: label,
                              onStreet: street != nil,
                              noSite: noSite,
                              best: best,
                              heat: min(1, weight / 200))
    }

    /// The street most of these businesses are on ("SE Jackson St"); ties go to the one with more score.
    private static func commonStreet(_ pts: [HeatmapPoint]) -> String? {
        var counts: [String: Int] = [:]
        var scores: [String: Int] = [:]
        var labels: [String: String] = [:]
        for p in pts {
            guard let s = street(p.biz.address) else { continue }
            let k = s.lowercased()
            counts[k, default: 0] += 1
            scores[k, default: 0] += p.biz.score
            if labels[k] == nil { labels[k] = s }
        }
        var bestKey: String?
        for (k, n) in counts {
            guard let cur = bestKey else { bestKey = k; continue }
            let cn = counts[cur] ?? 0
            let ks = scores[k] ?? 0
            let cs = scores[cur] ?? 0
            if n > cn || (n == cn && ks > cs) || (n == cn && ks == cs && k < cur) { bestKey = k }
        }
        guard let key = bestKey else { return nil }
        return labels[key]
    }

    /// "1234 SE Jackson St, Roseburg, OR" -> "SE Jackson St". Nil when the address doesn't look like a street.
    static func street(_ address: String) -> String? {
        guard let first = address.split(separator: ",").first else { return nil }
        var words = first.split(separator: " ").map { String($0) }
        var numbered = false
        // Strip house numbers ("1234", "#5") but keep numbered streets ("1st", "12th").
        while let w = words.first, let ch = w.first, ch.isNumber || ch == "#",
              !["st", "nd", "rd", "th"].contains(String(w.lowercased().drop(while: { $0.isNumber }))) {
            words.removeFirst()
            numbered = true
        }
        // "Ste." / "Bldg." end the street too, not just "Ste" ("Main St Ste. 4" -> "Main St").
        if let cut = words.firstIndex(where: {
            unitWords.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) || $0.hasPrefix("#")
        }) {
            words = Array(words[..<cut])
        }
        guard !words.isEmpty else { return nil }
        let looksLikeStreet = words.contains { w in
            streetWords.contains(w.lowercased().trimmingCharacters(in: .punctuationCharacters))
        }
        guard numbered || looksLikeStreet else { return nil }
        return words.joined(separator: " ")
    }
}

// MARK: - The map layer (iOS 17 custom MapContent). Put it inside CityMapView's Map { } before the pins.

struct HeatmapLayer: MapContent {
    private let rings: [HeatmapRing]

    init(places: [Biz]) {
        rings = HeatmapMath.rings(from: places)
    }

    var body: some MapContent {
        ForEach(rings) { r in
            MapCircle(center: r.center, radius: r.radius)
                .foregroundStyle(r.fill)
                .stroke(r.edge, lineWidth: r.edgeWidth)
        }
    }
}

// MARK: - Map control: a small glowing flame that turns the heatmap on and off.

struct HeatmapToggle: View {
    @Binding var on: Bool

    var body: some View {
        Button {
            let next = !on
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { on = next }
            if next {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)
                SoundFX.shared.play(.swell, volume: 0.55)
            } else {
                Haptics.select()
            }
        } label: {
            // no timeline, no material blur, no pulsing shadow: when on, HeatmapLive breathes a gradient halo and turns
            // the rim with two repeatForever animations
            ZStack {
                Circle().fill(Color.holoVoid.opacity(on ? 0.55 : 0.35))
                if on {
                    HeatmapLive()
                } else {
                    Circle().strokeBorder(Holo.rim, lineWidth: 0.8)
                }
                Image(systemName: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(on
                        ? AnyShapeStyle(LinearGradient(colors: [HeatmapMath.color(0), HeatmapMath.color(0.55),
                                                                HeatmapMath.color(1)],
                                                       startPoint: .bottom, endPoint: .top))
                        : AnyShapeStyle(Color.white))
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Opportunity heatmap")
        .accessibilityValue(Text(on ? "On" : "Off"))
    }
}

/// The heatmap toggle's live state: a gradient halo that breathes (scale + opacity) and a heat-coloured rim that turns,
/// each one repeatForever animation, so nothing re-evaluates on a timer. Still under Reduce Motion.
private struct HeatmapLive: View {
    @State private var live = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let halo = RadialGradient(colors: [HeatmapMath.color(0.8).opacity(0.6), Color.clear],
                                  center: .center, startRadius: 2, endRadius: 30)
        let rim = AngularGradient(colors: [HeatmapMath.color(0), HeatmapMath.color(0.5),
                                           HeatmapMath.color(1), HeatmapMath.color(0)],
                                  center: .center)
        return ZStack {
            Circle()
                .fill(halo)
                .frame(width: 60, height: 60)
                .scaleEffect(live ? 1.08 : 0.9)
                .opacity(live ? 1 : 0.55)
                .animation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true), value: live)
            Circle()
                .stroke(rim, lineWidth: 1.6)
                .rotationEffect(.degrees(live ? 360 : 0))
                .animation(.linear(duration: 4).repeatForever(autoreverses: false), value: live)
        }
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async { live = true }
        }
    }
}

// MARK: - Optional card for the bottom strip: one hot zone, same size as Scout's business cards.

struct HeatmapZoneCard: View {
    let zone: HeatmapHotZone
    var action: () -> Void = {}

    private var detail: String {
        (zone.noSite == zone.count ? "No site" : "No real site") + " · avg score \(zone.avgScore)"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [zone.color.opacity(0.45), zone.color.opacity(0)],
                                                 center: .center, startRadius: 12, endRadius: 28))
                        .frame(width: 56, height: 56)               // the glow (a gradient, not a shadow: the strip scrolls)
                    Circle().fill(RadialGradient(colors: [zone.color, zone.color.opacity(0)],
                                                 center: .center, startRadius: 2, endRadius: 21))
                    Image(systemName: "flame.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text("HOT ZONE · \(zone.count)").font(.caption2.weight(.bold)).tracking(1.5)
                        .foregroundStyle(zone.color)
                    Text(zone.label).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(detail)
                        .font(.caption2).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
            }
            .frame(width: 210, alignment: .leading)
            .padding(12)
            .glass(18, tint: zone.color)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(zone.headline)
    }
}
