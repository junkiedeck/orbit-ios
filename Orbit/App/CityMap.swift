import CoreLocation
import MapKit
import SwiftUI
import UIKit

// MARK: - City zoom: a 3D satellite flyover of the scouted town. Every business lands as a pin coloured by its
// Opportunity Score (red = no real site, amber = weak, green = solid). Tap one for its card.

struct CityMapView: View {
    let target: ScoutStore.Target
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = ScoutStore()
    @State private var cam: MapCameraPosition = .automatic
    @State private var heading: Double = 20
    @State private var picked: Biz?
    @State private var orbiting = true
    @State private var span: Double = 2600
    @State private var heat = true
    @State private var started = false

    var body: some View {
        let shown = Array(store.places.prefix(store.revealed))
        // places are sorted best first: only the top hot pins pulse (a forever animation on every pin costs frames)
        let pulsing = Set(shown.prefix(12).filter { $0.tier == .hot }.map(\.id))
        ZStack(alignment: .top) {
            Map(position: $cam, selection: Binding(get: { picked?.id }, set: { id in
                picked = store.places.first { $0.id == id }
                if picked != nil { Haptics.tap(); orbiting = false }
            })) {
                UserAnnotation()
                HeatmapLayer(places: heat && store.done && picked == nil ? shown : [])   // hidden while zoomed into one business
                ForEach(shown.filter { p in p.coord.map { CLLocationCoordinate2DIsValid($0) } ?? false }) { b in
                    Annotation(b.name, coordinate: b.coord ?? CLLocationCoordinate2D(), anchor: .bottom) {
                        ScorePin(b: b, selected: picked?.id == b.id, pulses: pulsing.contains(b.id))
                    }
                    .tag(b.id)
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControls { MapCompass(); MapPitchToggle() }
            .safeAreaPadding(.top, 110)
            .ignoresSafeArea()
            .onChange(of: store.center?.latitude) { _, _ in flyIn() }
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in orbiting = false })

            if !store.done {
                Radar(status: store.status, done: store.done).allowsHitTesting(false)
            }
            header
            if let b = picked {
                // .id: a new business gets a fresh card, so one shop's built site, note or "Adding…" never shows on the next
                BizCard(b: b) { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { picked = nil } }
                    .id(b.id)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            } else if store.revealed > 0 {
                strip.frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .onAppear {
            // onAppear fires again when a cover on top (the pitch) closes: scan once, never twice
            guard !started else { return }
            started = true
            store.start(target)
        }
        .task {
            // Slow orbit every 8 s. A task, not Timer.publish in body: that timer restarted on every redraw (so it
            // never fired while the pins rained in), and this one stops when the map closes.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if Task.isCancelled { break }
                await MainActor.run { orbit() }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HoloLabel("Scout · opportunity scan", tint: .holoLilac)
                HoloTitle(store.town.isEmpty ? "Scanning…" : store.town, size: 24)
                    .lineLimit(2).minimumScaleFactor(0.75)
                Text(store.status).font(.caption).foregroundStyle(Color.holoIce.opacity(0.8)).lineLimit(4)
                if store.done && store.places.isEmpty {
                    Button {
                        Haptics.tap()
                        store.start(target)
                    } label: {
                        Label("Try again", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                            .foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 44)
                            .cityMapCrystal(Capsule(style: .continuous), tint: .holoBlue)
                    }
                    .buttonStyle(PressScale())
                }
                if store.done, let z = HeatmapMath.zones(from: Array(store.places.prefix(store.revealed)), top: 1).first {
                    Label("Hot zone: \(z.count) \(z.count == 1 ? "lead" : "leads") near \(z.label)", systemImage: "flame.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.orbitWarm)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if store.done && !store.places.isEmpty {
                    // the pin colours are Opportunity Score bands (Biz.tier), which is what the numbers on the pins say
                    HStack(spacing: 9) {
                        Text("SCORE").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.6)
                            .foregroundStyle(Color.holoIce.opacity(0.55))
                        legend(.orbitHot, "70+")
                        legend(.orbitWarm, "45–69")
                        legend(.orbitGood, "under 45")
                    }.padding(.top, 2)
                }
            }
            .padding(14)
            .holoGlass(22)
            Spacer()
            VStack(spacing: 10) {
                HoloOrbButton(icon: "globe.americas.fill", tint: .holoBlue, size: 44) { dismiss() }
                    .accessibilityLabel("Back to the globe")
                HeatmapToggle(on: $heat)
            }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.5))
            Text(t).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Color.holoIce.opacity(0.75))
        }
    }

    /// The best opportunities as swipeable cards (some businesses have no map position).
    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.places.prefix(min(store.revealed, 20))) { b in
                    Button { pick(b) } label: {
                        HStack(spacing: 10) {
                            ScoreBadge(score: b.score, color: b.color)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(b.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                    if b.verified {
                                        Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(Color.orbitGood)
                                    }
                                }
                                Text([b.kind, b.away].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption2).foregroundStyle(Color.holoIce.opacity(0.65)).lineLimit(1)
                            }
                        }
                        .frame(width: 210, alignment: .leading)
                        .padding(12)
                        .holoGlass(18, tint: b.color)
                    }
                    .buttonStyle(PressScale())
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 20)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func pick(_ b: Biz) {
        Haptics.tap()
        orbiting = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { picked = b }
        if let c = b.coord, CLLocationCoordinate2DIsValid(c) {      // server data: never aim the camera at a bad point
            withAnimation(.easeInOut(duration: 1.6)) {
                cam = .camera(MapCamera(centerCoordinate: c, distance: 480, heading: heading, pitch: 65))
            }
        }
    }

    /// From orbit height down to a low 3D angle over the town.
    private func flyIn() {
        guard let c = store.center else { return }
        cam = .camera(MapCamera(centerCoordinate: c, distance: 14000, heading: 0, pitch: 0))
        withAnimation(.easeInOut(duration: 3.4)) {
            cam = .camera(MapCamera(centerCoordinate: c, distance: span, heading: heading, pitch: 55))
        }
    }

    /// Slow orbit until you touch the map.
    private func orbit() {
        guard orbiting, let c = store.center else { return }
        heading += 25
        withAnimation(.linear(duration: 8)) {
            cam = .camera(MapCamera(centerCoordinate: c, distance: span, heading: heading, pitch: 55))
        }
    }
}

/// A crystal pin that drops in, coloured by score; the best hot ones keep a soft pulse ring.
/// The map orbits under the pins, so the glow is a gradient halo (no shadows re-blurred every frame).
private struct ScorePin: View {
    let b: Biz
    var selected: Bool
    var pulses = false
    @State private var landed = false
    @State private var pulse = false

    var body: some View {
        let big: Bool = selected || b.tier == .hot
        let d: CGFloat = selected ? 30 : (big ? 24 : 16)
        let core = RadialGradient(colors: [Color.white.opacity(0.85), b.color, b.color.opacity(0.78)],
                                  center: UnitPoint(x: 0.38, y: 0.3), startRadius: 0, endRadius: d * 0.66)
        let halo = RadialGradient(colors: [b.color.opacity(0.5), b.color.opacity(0.0)], center: .center,
                                  startRadius: d * 0.3, endRadius: d * 1.05)
        let rim: Color = b.verified ? Color.white : Color.holoIce.opacity(0.75)
        ZStack {
            if pulses {
                Circle().strokeBorder(b.color.opacity(0.85), lineWidth: 1.4).frame(width: 34, height: 34)
                    .scaleEffect(pulse ? 1.6 : 0.7).opacity(pulse ? 0 : 1)
            }
            Circle().fill(core).frame(width: d, height: d)
                .background { Circle().fill(halo).frame(width: d * 2.1, height: d * 2.1) }
                .overlay(Circle().strokeBorder(rim, lineWidth: b.verified ? 2.2 : 1.2))
                .overlay(Text(big ? "\(b.score)" : "").font(.system(size: selected ? 12 : 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(.black))
        }
        .offset(y: landed ? 0 : -60)
        .opacity(landed ? 1 : 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: selected)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { landed = true }
            guard pulses else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

struct ScoreBadge: View {
    let score: Int
    let color: Color
    var body: some View {
        let core = RadialGradient(colors: [Color.white.opacity(0.85), color, color.opacity(0.72)],
                                  center: UnitPoint(x: 0.38, y: 0.3), startRadius: 0, endRadius: 25)
        let halo = RadialGradient(colors: [color.opacity(0.42), color.opacity(0.0)], center: .center,
                                  startRadius: 12, endRadius: 30)
        Text("\(score)").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.black)
            .frame(width: 38, height: 38)
            .background {
                ZStack {
                    Circle().fill(halo).frame(width: 60, height: 60)
                    Circle().fill(core)
                    Circle().strokeBorder(Holo.rim, lineWidth: 1)
                }
            }
    }
}

/// Animated ring that fills to the Opportunity Score.
struct ScoreRing: View {
    let score: Int
    let color: Color
    @State private var shown = 0.0

    var body: some View {
        let halo = RadialGradient(colors: [color.opacity(0.3), color.opacity(0.0)], center: .center,
                                  startRadius: 22, endRadius: 50)
        let arc = AngularGradient(colors: [color.opacity(0.35), color, Color.white.opacity(0.9)], center: .center)
        ZStack {
            Circle().fill(halo).frame(width: 100, height: 100)
            Circle().fill(Holo.orbFill(color)).padding(7)
            Circle().stroke(Color.holoIce.opacity(0.12), lineWidth: 7)
            Circle().trim(from: 0, to: shown)
                .stroke(arc, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().strokeBorder(Holo.rim, lineWidth: 0.7).padding(-4)
            VStack(spacing: 0) {
                Text("\(Int(shown * 100))").font(.system(size: 24, weight: .light, design: .rounded)).foregroundStyle(.white)
                Text("SCORE").font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(Color.holoIce.opacity(0.65))
            }
        }
        .frame(width: 78, height: 78)
        .onAppear { withAnimation(.easeOut(duration: 1.1)) { shown = Double(score) / 100 } }
        .id(score)
    }
}

/// One business: why it scored what it did, and the Crew's actions (call, build their site, add to pipeline, go).
struct BizCard: View {
    let b: Biz
    var close: () -> Void
    @State private var building = false
    @State private var adding = false
    @State private var added = false
    @State private var note: String?
    @State private var siteURL: URL?
    @State private var showPitch = false
    @State private var showXRay = false
    @State private var street = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HoloLabel(b.tierLabel, tint: b.color)
                if b.verified {
                    Label("VERIFIED", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.orbitGood)
                }
                Spacer()
                Text(b.away).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Color.holoIce.opacity(0.65))
                HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 30, action: close)     // a full 44 pt target
                    .padding(-7)
                    .accessibilityLabel("Close")
            }
            HStack(alignment: .top, spacing: 14) {
                ScoreRing(score: b.score, color: b.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.name).font(.system(size: 22, weight: .light)).foregroundStyle(.white).lineLimit(2)
                    Text([b.kind, b.address].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Color.holoIce.opacity(0.6)).lineLimit(2)
                    if !b.owner.isEmpty {
                        Label("Ask for \(b.owner.capitalized)", systemImage: "person.fill").font(.caption.weight(.semibold))
                            .foregroundStyle(Color.holoLilac)
                    }
                    ForEach(b.reasons, id: \.self) { r in
                        Label(r, systemImage: "sparkle").font(.caption2).foregroundStyle(Color.holoIce.opacity(0.82))
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if b.phone.contains(where: \.isNumber), let u = URL(string: "tel:" + b.phone.filter { $0.isNumber || $0 == "+" }) {
                        Link(destination: u) { chip("Call", "phone.fill", filled: false) }
                    }
                    Button { build() } label: {
                        chip(building ? "Building…" : (siteURL == nil ? "Build their site" : "Show their site"), "sparkles", filled: true)
                    }.disabled(building)
                    if !b.website.isEmpty {
                        Button { Haptics.tap(); showXRay = true } label: { chip("X-Ray", "waveform.path.ecg.rectangle", filled: false) }
                    }
                    Button {
                        CrewStats.record(.pitchShown)
                        showPitch = true
                    } label: { chip("Show them", "person.wave.2.fill", filled: false) }
                    if b.coord != nil {
                        Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { street.toggle() } } label: {
                            chip(street ? "Hide street" : "Street view", "binoculars.fill", filled: false)
                        }
                    }
                    Button { addToPipeline() } label: {
                        chip(adding ? "Adding…" : (added ? "In pipeline" : "Add to pipeline"),
                             added ? "checkmark.circle.fill" : "plus.circle.fill", filled: false)
                    }
                    .disabled(adding || added)
                    if let c = b.coord, let u = URL(string: "maps://?daddr=\(c.latitude),\(c.longitude)&dirflg=d") {
                        Link(destination: u) { chip("Go", "location.fill", filled: false) }
                    }
                }
            }
            if street, let c = b.coord {
                StorefrontLookAround(coord: c, height: 130).transition(.opacity)
            }
            if let n = note { Text(n).font(.footnote).foregroundStyle(Color.holoIce.opacity(0.85)).lineLimit(4) }
        }
        .fullScreenCover(isPresented: $showPitch) { PitchView(biz: b, siteURL: siteURL) }
        .fullScreenCover(isPresented: $showXRay) { XRayView(name: b.name, url: b.website) }
        .padding(18)
        .holoGlass(26, tint: b.color)
        .padding(.horizontal, 12).padding(.bottom, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func chip(_ t: String, _ icon: String, filled: Bool) -> some View {
        Label(t, systemImage: icon).font(.subheadline.weight(.semibold))
            .foregroundStyle(filled ? Color.white : Color.holoIce.opacity(0.9))
            .padding(.horizontal, 14).padding(.vertical, 12)                 // 44 pt tall: easy to hit while walking
            .cityMapCrystal(Capsule(style: .continuous), tint: filled ? .holoViolet : .holoBlue, lit: filled)
    }

    /// Builder: Site Studio makes a real-info preview site for them in seconds.
    private func build() {
        if let u = siteURL { UIApplication.shared.open(u); return }
        building = true
        Haptics.ignite()
        Task {
            let j = try? await RoseAPI.json("/api/studio/quick", body: ["name": b.name, "town": b.town, "website": b.website], timeout: 90)
            await MainActor.run {
                building = false
                if let j, (j["ok"] as? Bool) == true {
                    let share = j["share"] as? String ?? ""
                    let rel = j["url"] as? String ?? ""
                    siteURL = URL(string: share.isEmpty ? (RoseStore.baseURL ?? "") + rel : share)
                    if (j["existing"] as? Bool) != true {
                        CrewStats.record(.siteBuilt)
                        TimelapseLog.add(.site, lat: b.lat, lon: b.lon, label: b.name)
                    }
                    note = (j["existing"] as? Bool) == true ? "Their preview site already exists. Tap to show it." :
                        "Preview site built. Walk in and show them."
                    SoundFX.shared.play(.success)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    note = (j?["error"] as? String) ?? "Rose's PC didn't answer."
                }
            }
        }
    }

    /// Rose adds the lead to the pipeline on the PC (she checks for duplicates and picks the stage).
    private func addToPipeline() {
        guard !adding, !added else { return }
        adding = true
        Haptics.tap()
        let line = "Add this business to the pipeline as a new lead from ORBIT Scout: \(b.name), \(b.kind) in \(b.town.isEmpty ? "Oregon" : b.town). "
            + "Phone: \(b.phone.isEmpty ? "unknown" : b.phone). Website: \(b.website.isEmpty ? "none" : b.website). "
            + "Opportunity score \(b.score)/100 (\(b.reasons.joined(separator: "; "))). Reply in one short sentence."
        Task {
            // ask (not say): when the PC is offline the card says so, and no coin or Crew XP lands for a lead that wasn't added
            let result: (ok: Bool, text: String)
            do {
                let a = try await RoseAPI.ask(line, wait: 30)
                result = (true, a.isEmpty ? "Added to the pipeline." : a)
            } catch {
                result = (false, (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer.")
            }
            await MainActor.run {
                adding = false
                note = result.text
                if result.ok {
                    added = true
                    CrewStats.record(.leadAdded)
                    SoundFX.shared.play(.coin, volume: 0.8)
                }
            }
        }
    }
}

/// While Scout reads the town: a holo radar over the map (a turning violet sweep, rings rippling out, a crystal
/// core) and what it's doing right now. Driven by repeat-forever animations, not a per-frame timeline.
private struct Radar: View {
    let status: String
    let done: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    var body: some View {
        let beam = AngularGradient(colors: [Color.holoViolet.opacity(0.5), Color.holoBlue.opacity(0.14),
                                            Color.clear, Color.clear, Color.holoLilac.opacity(0.55)],
                                   center: .center)
        let core = RadialGradient(colors: [Color.holoIce, Color.holoViolet.opacity(0.6), Color.holoViolet.opacity(0.0)],
                                  center: .center, startRadius: 0, endRadius: 15)
        ZStack {
            Color.holoVoid.opacity(0.45).ignoresSafeArea()
            ForEach(0..<3, id: \.self) { i in
                CityMapRipple(delay: Double(i) * 0.75, run: !reduceMotion)
            }
            Circle().fill(beam).frame(width: 300, height: 300)
                .rotationEffect(.degrees(sweep ? 360 : 0))
            Circle().stroke(Color.holoLilac.opacity(0.22), lineWidth: 0.8).frame(width: 200, height: 200)
            Circle().stroke(Color.holoLilac.opacity(0.16), lineWidth: 0.8).frame(width: 100, height: 100)
            Circle().strokeBorder(Holo.rim, lineWidth: 1).frame(width: 300, height: 300)
            Circle().fill(core).frame(width: 30, height: 30)
            Text(status).font(.callout.weight(.medium)).foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16).padding(.vertical, 10).holoGlass(16)
                .padding(.horizontal, 30)
                .offset(y: 200)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) { sweep = true }
        }
        .transition(.opacity)
    }
}

/// One ring rippling out of the radar core (scaled, so only a transform animates).
private struct CityMapRipple: View {
    let delay: Double
    let run: Bool
    @State private var out = false

    var body: some View {
        Circle().stroke(Color.holoLilac.opacity(0.7), lineWidth: 0.8)
            .frame(width: 60, height: 60)
            .scaleEffect(out ? 5.6 : 1)
            .opacity(out ? 0 : 0.9)
            .onAppear {
                guard run else { return }
                withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false).delay(delay)) { out = true }
            }
    }
}

/// Crystal surface for Scout's buttons and chips: a glass body lit from inside, a specular sheen and the holo rim.
private struct CityMapCrystal<S: InsettableShape>: ViewModifier {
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
    func cityMapCrystal<S: InsettableShape>(_ shape: S, tint: Color = .holoViolet, lit: Bool = true) -> some View {
        modifier(CityMapCrystal(shape: shape, tint: tint, lit: lit))
    }
}
