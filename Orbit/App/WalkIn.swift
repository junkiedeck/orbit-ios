import AVFoundation
import CoreHaptics
import CoreLocation
import SwiftUI
import UIKit

// MARK: - Walk-In Mode: Ethan walks downtown, ORBIT watches where he is and buzzes when he passes a business
// worth walking into. Live radar (true bearings, turns with the phone), proximity alerts with a strong haptic,
// a bell and Rose's voice, and a slide-up card with Call / Build + Show them / Directions.

/// One business on the radar: its score, how far it is from Ethan right now, and which way.
struct WalkInSpot: Identifiable {
    let biz: Biz
    let score: Int
    let color: Color
    let meters: Double
    let bearing: Double              // degrees from true north, clockwise

    var id: UUID { biz.id }
    var hot: Bool { score >= 70 }
}

/// Geometry and formatting shared by the radar, the list and the card.
enum WalkInMath {
    static let range = 250.0          // radar edge, metres
    static let alertMeters = 60.0
    static let alertScore = 75

    /// Any angle into 0..<360.
    static func norm(_ a: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Initial great-circle bearing from a to b, degrees clockwise from true north.
    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return norm(atan2(y, x) * 180 / .pi)
    }

    /// Metres -> radar radius. Square-root scale so the near blocks (where the walk-ins are) get the room.
    static func radius(_ m: Double, _ outer: CGFloat) -> CGFloat {
        outer * CGFloat(sqrt(min(max(m, 0), range) / range))
    }

    /// Radar outer radius for a canvas size (room left for the N/E/S/W letters).
    static func outer(_ size: CGSize) -> CGFloat { min(size.width, size.height) / 2 - 26 }

    /// Screen point at `r` from `c`, `deg` clockwise from straight up.
    static func point(_ c: CGPoint, _ r: CGFloat, _ deg: Double) -> CGPoint {
        let a = deg * .pi / 180
        return CGPoint(x: c.x + r * CGFloat(sin(a)), y: c.y - r * CGFloat(cos(a)))
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// A filled arrowhead whose tip sits at `tip`, pointing `deg` clockwise from up.
    static func arrowHead(_ tip: CGPoint, _ deg: Double, size s: CGFloat = 8) -> Path {
        let a = deg * .pi / 180
        let fx = CGFloat(sin(a))
        let fy = CGFloat(-cos(a))
        let back = CGPoint(x: tip.x - fx * s * 1.5, y: tip.y - fy * s * 1.5)
        var p = Path()
        p.move(to: tip)
        p.addLine(to: CGPoint(x: back.x - fy * s, y: back.y + fx * s))
        p.addLine(to: CGPoint(x: back.x + fy * s, y: back.y - fx * s))
        p.closeSubpath()
        return p
    }

    /// True when the sweep moved past angle `a` between the last frame and this one.
    static func crossed(_ a: Double, from prev: Double, to cur: Double) -> Bool {
        let span = norm(cur - prev)
        guard span > 0, span < 90 else { return false }
        let d = norm(a - prev)
        return d > 0 && d <= span
    }

    static func meters(_ m: Double) -> String {
        m < 1000 ? "\(Int(m.rounded())) m" : String(format: "%.1f km", m / 1000)
    }

    static func compass(_ b: Double) -> String {
        ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((norm(b) + 22.5) / 45) % 8]
    }

    /// Bearing relative to where the phone points -> words.
    static func way(_ rel: Double) -> String {
        let r = norm(rel)
        if r < 35 || r > 325 { return "ahead" }
        if r < 145 { return "on your right" }
        if r <= 215 { return "behind you" }
        return "on your left"
    }
}

// MARK: - Engine: GPS + compass, loads the blocks around Ethan, fires the walk-in alerts.

@MainActor
final class WalkInEngine: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var here: CLLocationCoordinate2D?
    @Published var accuracy: Double = -1
    @Published var heading: Double = 0
    @Published var aligned = false               // we know which way the phone points (compass or walking course)
    @Published var spots: [WalkInSpot] = []      // score >= 60, within 2 km, closest first
    @Published var status = "Finding you…"
    @Published var loading = false
    @Published var loaded = false
    @Published var denied = false
    @Published var card: Biz?
    @Published var cardAlert = false             // the card came from a proximity alert (not a tap)
    private var liveAt = Date.distantPast        // last Live Activity update (throttled to one per 5 s)
    @Published var flash = false

    private let lm = CLLocationManager()
    private var hereLoc: CLLocation?
    private var loadPoint: CLLocation?
    private var places: [Biz] = []
    private var retryAt = Date.distantPast
    private var loadTask: Task<Void, Never>?
    private var alerted: [String: Date] = [:]
    private var buzzer: CHHapticEngine?
    private var voicePlayer: AVAudioPlayer?
    private var hasCompass = false
    private var running = false

    var inRange: [WalkInSpot] { spots.filter { $0.meters <= WalkInMath.range } }
    var hotNear: Int { inRange.filter { $0.hot }.count }
    var farHot: WalkInSpot? { spots.first { $0.hot && $0.meters > WalkInMath.range } }

    static func key(_ b: Biz) -> String { (b.name + "|" + b.address).lowercased() }

    static var soundOn: Bool { UserDefaults.standard.object(forKey: "walkInSound") as? Bool ?? true }

    func start() {
        guard !running else { return }
        running = true
        OrbitLive.startWalkIn()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyBest
        lm.distanceFilter = 5
        lm.headingFilter = 3
        lm.activityType = .fitness
        lm.pausesLocationUpdatesAutomatically = false
        let s = lm.authorizationStatus
        if s == .denied || s == .restricted {
            denied = true
            status = "Location is off for ORBIT."
            return
        }
        if s == .notDetermined { lm.requestWhenInUseAuthorization() }
        begin()
    }

    func stop() {
        running = false
        OrbitLive.endWalkIn()
        lm.stopUpdatingLocation()
        lm.stopUpdatingHeading()
        loadTask?.cancel()
        loadTask = nil
        loading = false
        voicePlayer?.stop()
        flash = false
    }

    private func begin() {
        lm.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { lm.startUpdatingHeading() }
    }

    // MARK: CLLocationManagerDelegate (called off the main actor; hop back with plain values)

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in self.authChanged(s) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last else { return }
        let lat = l.coordinate.latitude
        let lon = l.coordinate.longitude
        let acc = l.horizontalAccuracy
        let course = l.course
        let speed = l.speed
        Task { @MainActor in self.moved(lat: lat, lon: lon, acc: acc, course: course, speed: speed) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        guard h.headingAccuracy >= 0 else { return }
        let v = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        Task { @MainActor in
            self.hasCompass = true
            self.heading = v
            if !self.aligned { self.aligned = true }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        let isDenied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            if isDenied {
                self.denied = true
                self.status = "Location is off for ORBIT."
            } else if self.here == nil {
                self.status = "Still looking for GPS. Step outside, away from tall walls."
            }
        }
    }

    private func authChanged(_ s: CLAuthorizationStatus) {
        switch s {
        case .authorizedWhenInUse, .authorizedAlways:
            denied = false
            if running {
                if status == "Location is off for ORBIT." { status = "Finding you…" }
                begin()
            }
        case .denied, .restricted:
            denied = true
            status = "Location is off for ORBIT."
        default:
            break
        }
    }

    private func moved(lat: Double, lon: Double, acc: Double, course: Double, speed: Double) {
        guard running, acc >= 0 else { return }
        let loc = CLLocation(latitude: lat, longitude: lon)
        let first = hereLoc == nil
        hereLoc = loc
        here = loc.coordinate
        accuracy = acc
        if !hasCompass, course >= 0, speed > 0.6 {   // no compass: point the radar where he's walking
            heading = course
            aligned = true
        }
        if first && !loading && places.isEmpty { status = "Got you. Scout is reading the blocks around you…" }
        recompute()
        maybeLoad()
        evaluate()
    }

    // MARK: Businesses around Ethan (same source and scoring as Scout)

    private func maybeLoad() {
        guard let me = hereLoc, !loading, Date() >= retryAt, accuracy <= 300 else { return }
        if let p = loadPoint, me.distance(from: p) <= 400 { return }
        load(lat: me.coordinate.latitude, lon: me.coordinate.longitude)
    }

    private func load(lat: Double, lon: Double) {
        loading = true
        let first = places.isEmpty
        status = first ? "Scout is reading the blocks around you (first scan of an area takes ~15 s)…"
            : "New block. Scout is reading it…"
        loadTask = Task {
            let j: [String: Any]
            do {
                j = try await RoseAPI.json("/api/studio/nearby?lat=\(lat)&lon=\(lon)&r=1500", timeout: 60)
            } catch {
                if Task.isCancelled { return }      // stop() cancelled it; don't clobber a newer load's state
                self.loading = false
                self.retryAt = Date().addingTimeInterval(20)
                self.status = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
                return
            }
            guard self.running, !Task.isCancelled else { return }   // stop() already reset `loading`
            let ps: [Biz] = (j["places"] as? [[String: Any]] ?? []).map { p in
                Biz(name: p["name"] as? String ?? "?", kind: (p["kind"] as? String ?? "").capitalized,
                    address: p["address"] as? String ?? "", phone: p["phone"] as? String ?? "",
                    website: p["website"] as? String ?? "", town: p["town"] as? String ?? "",
                    distance: p["distance"] as? Double ?? -1, lat: p["lat"] as? Double, lon: p["lon"] as? Double,
                    verified: p["verified"] as? Bool ?? false, owner: p["owner"] as? String ?? "",
                    rank: p["score"] as? Double ?? 0, why: p["why"] as? String ?? "")
            }
            self.loading = false
            if ps.isEmpty, let e = j["error"] as? String, !e.isEmpty {
                self.status = "Scout hit a snag: \(e)"
                self.retryAt = Date().addingTimeInterval(45)
                return
            }
            self.loadPoint = CLLocation(latitude: lat, longitude: lon)
            self.places = ps
            self.loaded = true
            let hot = ps.filter { $0.tier == .hot }.count
            self.status = ps.isEmpty ? "No businesses on the map around here."
                : "\(ps.count) businesses around you · \(hot) with no real website"
            let town = j["town"] as? String ?? ""
            if !town.isEmpty && !ps.isEmpty { ScoutHistory.add(name: town, lat: lat, lon: lon, hot: hot) }
            self.recompute()
            self.evaluate()
            SoundFX.shared.play(first ? .swell : .whoosh, volume: 0.5)
        }
    }

    private func recompute() {
        guard let me = hereLoc else { spots = []; return }
        var out: [WalkInSpot] = []
        for b in places {
            guard let c = b.coord else { continue }
            let s = b.score
            guard s >= 60 else { continue }
            let m = me.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
            guard m <= 2000 else { continue }
            out.append(WalkInSpot(biz: b, score: s, color: b.color, meters: m,
                                  bearing: WalkInMath.bearing(from: me.coordinate, to: c)))
        }
        out.sort { $0.meters < $1.meters }
        spots = out
        if Date().timeIntervalSince(liveAt) > 5 {
            liveAt = Date()
            let near = out.filter { $0.hot && $0.meters <= 250 }
            let lead = near.first ?? out.first
            OrbitLive.updateWalkIn(hotNearby: near.count, nearestName: lead?.biz.name ?? "",
                                   nearestMeters: Int(lead?.meters ?? 0))
        }
    }

    /// Live distance and bearing from Ethan to a business.
    func fix(_ b: Biz) -> (meters: Double, bearing: Double)? {
        guard let me = hereLoc, let c = b.coord else { return nil }
        let m = me.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
        return (m, WalkInMath.bearing(from: me.coordinate, to: c))
    }

    // MARK: Alerts

    /// A business scoring 75+ within 60 m that hasn't buzzed in the last 10 minutes: buzz, bell, card, Rose says it.
    private func evaluate() {
        guard running, card == nil, accuracy >= 0, accuracy <= 70 else { return }
        let now = Date()
        let pick = spots.first { s in
            s.score >= WalkInMath.alertScore && s.meters <= WalkInMath.alertMeters
                && now.timeIntervalSince(alerted[WalkInEngine.key(s.biz)] ?? Date.distantPast) > 600
        }
        guard let s = pick else { return }
        alerted[WalkInEngine.key(s.biz)] = now
        CrewStats.record(.walkInAlert)
        TimelapseLog.add(.walkin, lat: s.biz.lat, lon: s.biz.lon, label: s.biz.name)
        cardAlert = true
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { card = s.biz }
        buzz()
        SoundFX.shared.play(.bell)
        flash = true
        announce(s.biz, meters: s.meters, rel: s.bearing - heading)
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            SoundFX.shared.play(.coin, volume: 0.7)
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            self.flash = false
        }
    }

    func open(_ b: Biz) {
        Haptics.tap()
        cardAlert = false
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { card = b }
    }

    func dismissCard() {
        if let b = card { alerted[WalkInEngine.key(b)] = Date() }
        voicePlayer?.stop()
        flash = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { card = nil }
    }

    /// da-da-DA, a heavy rumble that fades, then a sharp tap: you can feel it in a pocket.
    private func buzz() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        do {
            if buzzer == nil {
                let e = try CHHapticEngine()
                e.isAutoShutdownEnabled = true
                buzzer = e
            }
            try buzzer?.start()
            var events: [CHHapticEvent] = []
            for (i, t) in [0.0, 0.12, 0.24].enumerated() {
                events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.75 + 0.1 * Float(i)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85)], relativeTime: t))
            }
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)], relativeTime: 0.4, duration: 0.55))
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 1.0)], relativeTime: 1.0))
            let fade = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 1.0), .init(relativeTime: 0.55, value: 0.15)], relativeTime: 0.4)
            let player = try buzzer?.makePlayer(with: CHHapticPattern(events: events, parameterCurves: [fade]))
            try player?.start(atTime: 0)
        } catch {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }

    /// Rose says who it is and where, so Ethan doesn't even need to look (skipped when sound is muted).
    private func announce(_ b: Biz, meters: Double, rel: Double) {
        guard WalkInEngine.soundOn else { return }
        var line = "\(b.name), \(Int(meters.rounded())) meters \(WalkInMath.way(rel)). "
        line += b.verified ? "Checked: no website anywhere." : (b.website.isEmpty ? "No website." : "Weak website.")
        if !b.owner.isEmpty { line += " Ask for \(b.owner.capitalized)." }
        let key = WalkInEngine.key(b)
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)   // let the bell ring first
            guard let d = await RoseAPI.voice(line), self.running,
                  let c = self.card, WalkInEngine.key(c) == key else { return }
            self.voicePlayer = try? AVAudioPlayer(data: d)
            self.voicePlayer?.play()
        }
    }
}

// MARK: - The screen

struct WalkInView: View {
    /// "Build + Show them": Integrate wires this to the pitch screen. When nil, the card builds a preview site
    /// with Site Studio (/api/studio/quick) and opens it.
    var onShow: ((Biz) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine = WalkInEngine()
    @AppStorage("walkInSound") private var sound = true

    init(onShow: ((Biz) -> Void)? = nil) {
        self.onShow = onShow
    }

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 12) {
                header
                statusPill
                WalkInRadar(engine: engine, sonar: sound, paused: engine.card != nil || engine.denied,
                            onPick: { engine.open($0) })
                    .padding(.horizontal, 8)
                    .layoutPriority(1)
                nearList
            }
            .padding(.top, 6)

            EdgeGlow(level: 0.9, on: engine.flash)

            if engine.card != nil {
                Color.holoVoid.opacity(0.55).ignoresSafeArea()
                    .onTapGesture { engine.dismissCard() }
                    .transition(.opacity)
            }
            if let b = engine.card {
                WalkInCard(b: b, engine: engine, alerted: engine.cardAlert, onShow: onShow,
                           close: { engine.dismissCard() })
                    .id(b.id)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if engine.denied { deniedView }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            engine.start()
            SoundFX.shared.play(.swell, volume: 0.5)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            engine.stop()
        }
    }

    /// The holo stage rendered once (no hero: floor rings, beam and star dust); the radar is the live piece.
    private var backdrop: some View {
        HoloStage(hero: .none, tint: .holoBlue, still: true, camera: .overhead)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    // MARK: header: the count, the money equation, close

    private var equation: String {
        let n = engine.hotNear
        if n == 0 { return "Every hot one is a $500 Starter Site. Keep walking." }
        return "\(n) × $500 = $\((n * 500).formatted()) within walking distance"
    }

    private var header: some View {
        let hot: Bool = engine.hotNear > 0
        let countStyle: AnyShapeStyle = hot ? AnyShapeStyle(Color.orbitHot) : AnyShapeStyle(Holo.title)
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HoloLabel("Walk-in mode", tint: .holoLilac)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(engine.hotNear)")
                        .font(.system(size: 46, weight: .ultraLight, design: .rounded))
                        .foregroundStyle(countStyle)
                        .contentTransition(.numericText())
                        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: engine.hotNear)
                    Text(engine.hotNear == 1 ? "HOT BUSINESS\nWITHIN 250 M" : "HOT BUSINESSES\nWITHIN 250 M")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.6)
                        .foregroundStyle(Color.holoIce.opacity(0.7))
                }
                Text(equation)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.roseGold)          // money values stay gold
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            HoloOrbButton(icon: sound ? "speaker.wave.2.fill" : "speaker.slash.fill", tint: .holoBlue, size: 44,
                          active: sound) { sound.toggle() }
                .accessibilityLabel(Text(sound ? "Mute radar pings and Rose's callouts" : "Turn on radar pings and Rose's callouts"))
            HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 54) { dismiss() }
                .accessibilityLabel("Close Walk-In Mode")
        }
        .padding(.horizontal, 16)
    }

    // MARK: status: what Scout is doing, and how good the GPS fix is

    private var gpsColor: Color {
        if engine.accuracy < 0 || engine.accuracy > 70 { return Color.orbitWarm }
        return engine.accuracy <= 25 ? Color.orbitGood : Color.holoBlue
    }

    private var gpsText: String {
        engine.accuracy < 0 ? "NO GPS" : engine.accuracy > 70 ? "WEAK GPS" : "GPS ±\(Int(engine.accuracy.rounded())) m"
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            if engine.loading {
                ProgressView().controlSize(.small).tint(Color.holoLilac)
            } else {
                Circle().fill(gpsColor).frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.5))
            }
            Text(engine.status).font(.caption).foregroundStyle(Color.holoIce.opacity(0.82)).lineLimit(2)
            Spacer(minLength: 4)
            Text(gpsText).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1)
                .foregroundStyle(gpsColor)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .holoGlass(16)
        .padding(.horizontal, 16)
    }

    // MARK: the closest ones worth a walk-in

    private var emptyLine: String {
        if engine.here == nil { return "Waiting for GPS. Hold the phone up and step away from tall walls." }
        if !engine.loaded { return engine.loading ? "Scout is reading the blocks around you…" : engine.status }
        if let f = engine.farHot {
            return "Nothing hot within 250 m. Nearest: \(f.biz.name), \(WalkInMath.meters(f.meters)) \(WalkInMath.compass(f.bearing)). Follow the red arrow."
        }
        return "No business without a real website within 2 km of here. Try another street."
    }

    private var nearList: some View {
        let list = Array(engine.inRange.prefix(8))
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 8) {
                if list.isEmpty {
                    Text(emptyLine)
                        .font(.footnote).foregroundStyle(Color.holoIce.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .holoGlass(16)
                } else {
                    HoloLabel("Worth walking into", tint: .holoLilac)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(list) { s in
                        Button { engine.open(s.biz) } label: { row(s) }
                            .buttonStyle(PressScale())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func subtitle(_ b: Biz) -> String {
        var parts: [String] = []
        if !b.kind.isEmpty { parts.append(b.kind) }
        if !b.owner.isEmpty { parts.append("Ask for " + b.owner.capitalized) }
        return parts.joined(separator: " · ")
    }

    private func row(_ s: WalkInSpot) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(s.color)
                .rotationEffect(.degrees(s.bearing - engine.heading))     // turns with the compass: no shadow
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(s.biz.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    if s.biz.verified {
                        Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(Color.orbitGood)
                    }
                }
                Text(subtitle(s.biz))
                    .font(.caption2).foregroundStyle(Color.holoIce.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(WalkInMath.meters(s.meters))
                    .font(.system(size: 15, weight: .light, design: .rounded)).foregroundStyle(.white)
                Text(WalkInMath.compass(s.bearing))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1)
                    .foregroundStyle(Color.holoLilac.opacity(0.7))
            }
            ScoreBadge(score: s.score, color: s.color)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .holoGlass(18, tint: s.color)
    }

    // MARK: location denied

    private var deniedView: some View {
        ZStack {
            Color.holoVoid.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "location.slash.fill").font(.system(size: 46, weight: .light))
                    .foregroundStyle(LinearGradient(colors: [Color.white, Color.orbitWarm], startPoint: .top, endPoint: .bottom))
                HoloTitle("Walk-In Mode needs your location", size: 22)
                    .multilineTextAlignment(.center)
                Text("ORBIT uses it only while this screen is open, to buzz you when you walk past a business with no real website. Turn Location on for ORBIT (While Using the App).")
                    .font(.subheadline).foregroundStyle(Color.holoIce.opacity(0.72)).multilineTextAlignment(.center)
                Button {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                } label: {
                    Label("Open Settings", systemImage: "gearshape.fill").font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 13)
                        .walkInCrystal(Capsule(style: .continuous), tint: .holoViolet)
                }
                .buttonStyle(PressScale())
                Button { dismiss() } label: {
                    Text("Not now").font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoIce.opacity(0.7))
                        .padding(10)
                        .frame(minHeight: 44)
                }
            }
            .padding(28)
        }
    }
}

// MARK: - Radar: Ethan at the centre, true bearings turned by the compass, a sweep that lights the blips.

/// Per-frame state the Canvas keeps between frames (smoothed heading, last sweep angle, canvas size for taps).
final class WalkInDial {
    var value = 0.0
    var sweep = 0.0
    var size = CGSize.zero
    private var lastT = 0.0
    private var primed = false

    /// Eases the drawn heading toward the compass the short way round, so the radar turns like glass.
    func follow(_ target: Double, t: Double) -> Double {
        guard primed else {
            primed = true
            value = target
            lastT = t
            return value
        }
        let dt = min(max(t - lastT, 0), 0.1)
        lastT = t
        var d = WalkInMath.norm(target - value)
        if d > 180 { d -= 360 }
        value = WalkInMath.norm(value + d * min(1, dt * 7))
        return value
    }
}

private struct WalkInRadar: View {
    @ObservedObject var engine: WalkInEngine
    var sonar: Bool
    var paused: Bool
    var onPick: (Biz) -> Void
    @State var dial = WalkInDial()

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: paused)) { tl in
            Canvas { ctx, size in
                render(&ctx, size: size, t: tl.date.timeIntervalSinceReferenceDate)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { v in tapped(v.location) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Radar: \(engine.hotNear) hot businesses within 250 meters"))
    }

    private func tapped(_ p: CGPoint) {
        let size = dial.size
        guard size.width > 0 else { return }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = WalkInMath.outer(size)
        var best: (biz: Biz, d: CGFloat)?
        for s in engine.inRange {
            let q = WalkInMath.point(c, WalkInMath.radius(s.meters, outer), s.bearing - dial.value)
            let dx = q.x - p.x
            let dy = q.y - p.y
            let d = (dx * dx + dy * dy).squareRoot()
            if d < 34 && d < (best?.d ?? CGFloat.infinity) { best = (biz: s.biz, d: d) }
        }
        if let b = best?.biz { onPick(b) }
    }

    private func render(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        dial.size = size
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = WalkInMath.outer(size)
        guard outer > 30 else { return }
        let head = dial.follow(engine.heading, t: t)
        let sweep = WalkInMath.norm(t * 72)                 // one turn every 5 s
        let prev = dial.sweep
        dial.sweep = sweep
        // ORBIT HOLO palette: blue glass disc, lilac rings, a violet sweep with an ice leading edge
        let blue = Color.holoBlue
        let lilac = Color.holoLilac
        let violet = Color.holoViolet
        let ice = Color.holoIce

        // disc + GPS accuracy halo
        ctx.fill(WalkInMath.circle(c, outer), with: .radialGradient(
            Gradient(colors: [violet.opacity(0.16), blue.opacity(0.06), blue.opacity(0)]),
            center: c, startRadius: 0, endRadius: outer))
        if engine.accuracy > 0 {
            ctx.fill(WalkInMath.circle(c, WalkInMath.radius(engine.accuracy, outer)), with: .color(blue.opacity(0.08)))
        }

        // crosshair
        var cross = Path()
        cross.move(to: CGPoint(x: c.x - outer, y: c.y))
        cross.addLine(to: CGPoint(x: c.x + outer, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - outer))
        cross.addLine(to: CGPoint(x: c.x, y: c.y + outer))
        ctx.stroke(cross, with: .color(lilac.opacity(0.10)), lineWidth: 0.7)

        // distance rings, the bright glass edge, and the magenta 60 m walk-in zone
        for m in [50.0, 100.0, 200.0] {
            let r = WalkInMath.radius(m, outer)
            ctx.stroke(WalkInMath.circle(c, r), with: .color(lilac.opacity(0.22)), lineWidth: 0.8)
            ctx.draw(Text("\(Int(m)) M").font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundColor(lilac.opacity(0.7)),
                     at: CGPoint(x: c.x + 4, y: c.y - r - 6), anchor: .leading)
        }
        ctx.stroke(WalkInMath.circle(c, outer + 1.5), with: .color(violet.opacity(0.25)), lineWidth: 4)
        ctx.stroke(WalkInMath.circle(c, outer), with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.85), lilac.opacity(0.5), blue.opacity(0.2), Color.white.opacity(0.35)]),
            startPoint: CGPoint(x: c.x - outer, y: c.y - outer), endPoint: CGPoint(x: c.x + outer, y: c.y + outer)),
                   lineWidth: 1.2)
        ctx.stroke(WalkInMath.circle(c, WalkInMath.radius(WalkInMath.alertMeters, outer)),
                   with: .color(Color.holoMagenta.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        // compass bezel: turns so north stays north
        var ticks = Path()
        for i in 0..<72 {
            let a = Double(i) * 5 - head
            let long = i % 6 == 0
            ticks.move(to: WalkInMath.point(c, outer, a))
            ticks.addLine(to: WalkInMath.point(c, outer - (long ? 9 : 4), a))
        }
        ctx.stroke(ticks, with: .color(lilac.opacity(0.5)), lineWidth: 0.8)
        for (i, l) in ["N", "E", "S", "W"].enumerated() {
            ctx.draw(Text(l).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(i == 0 ? Color.orbitHot : ice.opacity(0.75)),
                     at: WalkInMath.point(c, outer + 13, Double(i) * 90 - head), anchor: .center)
        }

        // where the phone points
        var cone = Path()
        cone.move(to: c)
        for k in 0...12 { cone.addLine(to: WalkInMath.point(c, outer * 0.62, -22 + Double(k) * 44 / 12)) }
        cone.closeSubpath()
        ctx.fill(cone, with: .linearGradient(Gradient(colors: [blue.opacity(0.26), blue.opacity(0)]),
                                             startPoint: c, endPoint: CGPoint(x: c.x, y: c.y - outer * 0.62)))

        // the sweep: a fading violet fan behind a bright ice leading edge
        for k in 0..<30 {
            let a1 = sweep - Double(k) * 2
            var w = Path()
            w.move(to: c)
            w.addLine(to: WalkInMath.point(c, outer, a1 - 2.3))
            w.addLine(to: WalkInMath.point(c, outer, a1))
            w.closeSubpath()
            let f = 1 - Double(k) / 30
            ctx.fill(w, with: .color(violet.opacity(0.32 * f * f)))
        }
        var edge = Path()
        edge.move(to: c)
        edge.addLine(to: WalkInMath.point(c, outer, sweep))
        ctx.stroke(edge, with: .color(ice.opacity(0.9)), lineWidth: 1.4)

        // the businesses: far ones first so the near ones sit on top
        let near = engine.inRange
        for s in near.reversed() {
            let rel = s.bearing - head
            let p = WalkInMath.point(c, WalkInMath.radius(s.meters, outer), rel)
            let lit = exp(-WalkInMath.norm(sweep - rel) / 75)
            let dot = CGFloat(3.5 + Double(s.score - 60) / 40 * 5)
            let halo = dot * CGFloat(2.4 + 1.6 * lit)
            ctx.fill(WalkInMath.circle(p, halo), with: .radialGradient(
                Gradient(colors: [s.color.opacity(0.25 + 0.45 * lit), s.color.opacity(0)]),
                center: p, startRadius: 0, endRadius: halo))
            ctx.fill(WalkInMath.circle(p, dot), with: .color(s.color.opacity(0.6 + 0.4 * lit)))
            if s.biz.verified {
                ctx.stroke(WalkInMath.circle(p, dot + 1.5), with: .color(Color.white.opacity(0.9)), lineWidth: 1.2)
            }
            if s.score >= WalkInMath.alertScore && s.meters <= WalkInMath.alertMeters {
                let k = (t * 1.1).truncatingRemainder(dividingBy: 1)
                ctx.stroke(WalkInMath.circle(p, dot + CGFloat(22 * k)), with: .color(Color.holoMagenta.opacity(1 - k)),
                           lineWidth: 1.5)
            }
            if sonar && s.score >= WalkInMath.alertScore && WalkInMath.crossed(rel, from: prev, to: sweep) {
                SoundFX.shared.play(.tick, volume: 0.3, pitch: Float(0.85 + 0.6 * (1 - s.meters / WalkInMath.range)))
            }
        }

        // the closest hot one: a marching arrow from Ethan and its name; none in range -> point at the nearest beyond
        if let s = near.first(where: { $0.hot }) {
            let rel = s.bearing - head
            let r = WalkInMath.radius(s.meters, outer)
            if r > 34 {
                let tip = WalkInMath.point(c, r - 12, rel)
                var shaft = Path()
                shaft.move(to: WalkInMath.point(c, 14, rel))
                shaft.addLine(to: tip)
                let phase = CGFloat(-(t * 20).truncatingRemainder(dividingBy: 9))
                ctx.stroke(shaft, with: .color(Color.orbitHot.opacity(0.9)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4], dashPhase: phase))
                ctx.fill(WalkInMath.arrowHead(tip, rel), with: .color(Color.orbitHot))
            }
            label(&ctx, s, at: WalkInMath.point(c, r, rel), c: c, size: size)
        } else if let f = engine.farHot {
            let rel = f.bearing - head
            let blink = 0.55 + 0.45 * abs(sin(t * 3))
            ctx.fill(WalkInMath.arrowHead(WalkInMath.point(c, outer + 2, rel), rel, size: 7),
                     with: .color(Color.orbitHot.opacity(blink)))
            label(&ctx, f, at: WalkInMath.point(c, outer - 18, rel), c: c, size: size)
        }

        // Ethan: a crystal core with a pulse ring
        let pulse = (t * 0.8).truncatingRemainder(dividingBy: 1)
        ctx.stroke(WalkInMath.circle(c, CGFloat(8 + 26 * pulse)), with: .color(lilac.opacity(0.6 * (1 - pulse))), lineWidth: 1.2)
        ctx.fill(WalkInMath.circle(c, 18), with: .radialGradient(Gradient(colors: [violet.opacity(0.75), blue.opacity(0)]),
                                                                center: c, startRadius: 0, endRadius: 18))
        ctx.fill(WalkInMath.circle(c, 5.5), with: .color(Color.white))
        ctx.stroke(WalkInMath.circle(c, 7), with: .color(ice.opacity(0.7)), lineWidth: 0.8)
        ctx.fill(WalkInMath.arrowHead(CGPoint(x: c.x, y: c.y - 16), 0, size: 4.5), with: .color(ice))

        if !engine.aligned {
            ctx.draw(Text("NORTH UP · NO COMPASS YET").font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.orbitWarm),
                     at: CGPoint(x: c.x, y: c.y + outer - 20), anchor: .center)
        }
    }

    /// Name + distance pill next to a blip, nudged toward the centre and kept inside the canvas.
    private func label(_ ctx: inout GraphicsContext, _ s: WalkInSpot, at p: CGPoint, c: CGPoint, size: CGSize) {
        let name = s.biz.name.count > 22 ? String(s.biz.name.prefix(21)) + "…" : s.biz.name
        let text = Text(name).font(.system(size: 12, weight: .semibold)).foregroundColor(Color.white)
            + Text("  " + WalkInMath.meters(s.meters)).font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(Color.orbitHot)
        let resolved = ctx.resolve(text)
        let m = resolved.measure(in: CGSize(width: size.width, height: 40))
        let w = m.width + 18
        let h = m.height + 8
        let dy: CGFloat = p.y < c.y ? 22 : -22
        let x = min(max(p.x, w / 2 + 4), size.width - w / 2 - 4)
        let y = min(max(p.y + dy, h / 2 + 2), size.height - h / 2 - 2)
        let pill = Path(roundedRect: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), cornerRadius: h / 2)
        ctx.fill(pill, with: .color(Color.holoVoid.opacity(0.82)))
        ctx.stroke(pill, with: .color(Color.orbitHot.opacity(0.8)), lineWidth: 1)
        ctx.draw(resolved, at: CGPoint(x: x, y: y), anchor: .center)
    }
}

// MARK: - The walk-in card

private struct WalkInCard: View {
    let b: Biz
    @ObservedObject var engine: WalkInEngine
    var alerted: Bool
    var onShow: ((Biz) -> Void)?
    var close: () -> Void
    @State var building = false
    @State var note: String?
    @State var siteURL: URL?
    @State var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var callURL: URL? {
        let d = b.phone.filter { $0.isNumber || $0 == "+" }
        return d.isEmpty ? nil : URL(string: "tel:" + d)
    }

    private var mapsURL: URL? {
        guard let c = b.coord else { return nil }
        return URL(string: "maps://?daddr=\(c.latitude),\(c.longitude)&dirflg=w")
    }

    private var showTitle: String {
        if building { return "Building…" }
        if onShow == nil && siteURL != nil { return "Show them" }
        return "Build + Show"
    }

    var body: some View {
        let fix = engine.fix(b)
        let tint: Color = alerted ? Color.holoMagenta : b.color
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if alerted {
                    Label("YOU'RE WALKING PAST", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1.8)
                        .foregroundStyle(Color.holoMagenta)
                        .opacity(glow ? 1 : 0.55)
                } else {
                    HoloLabel(b.tierLabel, tint: b.color)
                }
                if b.verified {
                    Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(Color.orbitGood)
                }
                Spacer()
                HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 36, action: close)
                    .accessibilityLabel("Close card")
            }

            HStack(alignment: .center, spacing: 16) {
                ScoreRing(score: b.score, color: b.color)
                VStack(alignment: .leading, spacing: 5) {
                    Text(b.name).font(.system(size: 24, weight: .light)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    if !b.kind.isEmpty || !b.address.isEmpty {
                        Text([b.kind, b.address].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Color.holoIce.opacity(0.6)).lineLimit(2)
                    }
                    if !b.owner.isEmpty {
                        Label("Ask for \(b.owner.capitalized)", systemImage: "person.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoLilac)
                    }
                    if let f = fix {
                        HStack(spacing: 6) {
                            Image(systemName: "location.north.fill")
                                .foregroundStyle(b.color)
                                .rotationEffect(.degrees(f.bearing - engine.heading))
                            Text("\(WalkInMath.meters(f.meters)) · \(WalkInMath.way(f.bearing - engine.heading))")
                                .foregroundStyle(.white)
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(b.reasons.prefix(3)), id: \.self) { r in
                    Label(r, systemImage: "sparkle").font(.caption).foregroundStyle(Color.holoIce.opacity(0.82))
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "dollarsign.circle.fill")
                Text("Starter Site $500 · Business Site $700 + $79/mo")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.roseGold)          // money values stay gold

            HStack(spacing: 10) {
                bigButton("Call", "phone.fill", tint: .orbitGood, enabled: callURL != nil) {
                    if let u = callURL {
                        Haptics.tap()
                        UIApplication.shared.open(u)
                    }
                }
                bigButton(showTitle, "sparkles", tint: .holoViolet, filled: true, enabled: !building) { show() }
                bigButton("Directions", "figure.walk", tint: .holoIce, enabled: mapsURL != nil) {
                    if let u = mapsURL {
                        Haptics.tap()
                        UIApplication.shared.open(u)
                    }
                }
            }

            if let n = note {
                Text(n).font(.footnote).foregroundStyle(Color.holoIce.opacity(0.85))
            }
        }
        .padding(20)
        .holoGlass(28, tint: tint)
        .background {
            // a neon rim glow that breathes (two soft strokes and an opacity animation: no re-blurred shadow)
            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(tint.opacity(0.14), lineWidth: 12)
                RoundedRectangle(cornerRadius: 31, style: .continuous).stroke(tint.opacity(0.3), lineWidth: 5)
            }
            .padding(-5)
            .opacity(glow ? 1 : 0.35)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
        .onAppear {
            guard !reduceMotion else {
                glow = true
                return
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { glow = true }
        }
    }

    private func bigButton(_ title: String, _ icon: String, tint: Color, filled: Bool = false, enabled: Bool = true,
                           _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(filled ? Color.white : tint)
            .frame(maxWidth: .infinity)
            .frame(height: 66)
            .walkInCrystal(RoundedRectangle(cornerRadius: 18, style: .continuous), tint: tint, lit: filled)
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    /// Integrate's pitch screen when wired; otherwise Site Studio builds their preview and it opens.
    private func show() {
        Haptics.ignite()
        if let onShow {
            onShow(b)
            return
        }
        if let u = siteURL {
            UIApplication.shared.open(u)
            return
        }
        building = true
        note = "Rose is building their site…"
        let name = b.name
        let town = b.town
        let site = b.website
        Task {
            let j = try? await RoseAPI.json("/api/studio/quick", body: ["name": name, "town": town, "website": site], timeout: 90)
            await MainActor.run {
                building = false
                if let j, (j["ok"] as? Bool) == true {
                    let share = j["share"] as? String ?? ""
                    let rel = j["url"] as? String ?? ""
                    siteURL = URL(string: share.isEmpty ? (RoseStore.baseURL ?? "") + rel : share)
                    note = "Preview ready. Hand them the phone."
                    SoundFX.shared.play(.success)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    if let u = siteURL { UIApplication.shared.open(u) }
                } else {
                    note = (j?["error"] as? String) ?? "Rose's PC didn't answer."
                }
            }
        }
    }
}

/// Crystal surface for Walk-In's buttons: a glass body lit from inside, a specular sheen and the bright holo rim.
private struct WalkInCrystal<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color = .holoViolet
    var lit = true

    func body(content: Content) -> some View {
        let top: Color = tint.opacity(lit ? 0.6 : 0.16)
        let low: Color = Color.holoNight.opacity(lit ? 0.9 : 0.62)
        let fill = LinearGradient(colors: [top, low], startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(lit ? 0.2 : 0.1), Color.white.opacity(0.0)],
                                   startPoint: .top, endPoint: .center)
        return content
            .background {
                ZStack {
                    shape.fill(fill)
                    shape.fill(sheen)
                }
            }
            .overlay { shape.strokeBorder(Holo.rim, lineWidth: lit ? 1.1 : 0.7) }
    }
}

private extension View {
    func walkInCrystal<S: InsettableShape>(_ shape: S, tint: Color = .holoViolet, lit: Bool = true) -> some View {
        modifier(WalkInCrystal(shape: shape, tint: tint, lit: lit))
    }
}
