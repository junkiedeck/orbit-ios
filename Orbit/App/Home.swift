import AVFoundation
import CoreLocation
import SceneKit
import SwiftUI
import UIKit

@main
struct OrbitApp: App {
    @StateObject private var model = OrbitModel()
    @StateObject private var looks = ChromeLooks.shared         // ORBIT 3.0 #16 Shape-shifter: the look to wear
    @Environment(\.scenePhase) private var scenePhase

    init() {
        SoundFX.shared.warm()
        OrbitLive.endAll()      // a fresh launch has no hour or walk running: clear any the last run left on the Lock Screen
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if model.paired { ShellRoot() } else { PairView() }
            }
            .id(looks.worn)                                           // a new look redraws everything
            .overlay(alignment: .topTrailing) { OrbitFPSMeter() }     // only with the launch argument `-orbitFPS 1`
            .environmentObject(model)
            .preferredColorScheme(.dark)
            .onChange(of: scenePhase) { _, p in
                guard p == .active && model.paired else { return }
                Task { await looks.sync() }                                         // a new look from the PC?
                Task { await GhostHands.shared.cameBack() }                        // 3.0 #15: coming back takes the phone back
            }
            .task { if model.paired { await GhostHands.shared.cameBack() } }       // ... after a cold launch too
            .onOpenURL { url in
                // Pairing first (orbit://pair). Every other orbit:// link names a screen; Home opens it.
                if RoseStore.pair(from: url) {
                    model.paired = true
                    Task { await model.refresh() }
                } else {
                    OrbitRouter.shared.handle(url)
                }
            }
        }
    }
}

/// A screen named in the launch arguments (`-orbitRoute vision`), opened once per launch. Lets the PC open any
/// ORBIT screen over USB (go-ios `launch --arg`) and screenshot it, with no WebDriverAgent.
enum LaunchRoute {
    private static var done = false

    static func consume() {
        guard !done else { return }
        done = true
        guard let r = UserDefaults.standard.string(forKey: "orbitRoute"), !r.isEmpty,
              let u = URL(string: "orbit://" + r) else { return }
        OrbitRouter.shared.handle(u)
    }
}

/// Where Scout is headed next (a typed town, a tapped point on the globe, or right here).
struct ScoutTrip: Identifiable {
    let id = UUID()
    let target: ScoutStore.Target
}

/// The one screen Home has open over the globe. One item-driven cover, so two covers can never stack.
/// (Pipeline is a sheet of its own; Home closes whatever is open before it opens the next thing.)
enum HomeScreen: Identifiable {
    case scout(ScoutTrip), powerHour, walkIn, money, crew, brainLab, rose, timelapse, deals, markets
    case vision, core, palette, capture, missions, copilot, briefing      // ORBIT OS 1.0

    var id: String {
        switch self {
        case .scout(let t): return "scout-" + t.id.uuidString
        case .powerHour: return "powerhour"
        case .walkIn: return "walkin"
        case .money: return "money"
        case .crew: return "crew"
        case .brainLab: return "brainlab"
        case .rose: return "rose"
        case .timelapse: return "timelapse"
        case .deals: return "deals"
        case .markets: return "markets"
        case .vision: return "vision"
        case .core: return "core"
        case .palette: return "palette"
        case .capture: return "capture"
        case .missions: return "missions"
        case .copilot: return "copilot"
        case .briefing: return "briefing"
        }
    }

    var isScout: Bool {
        if case .scout = self { return true }
        return false
    }
}

// MARK: - Home: the globe on its pedestal, ORBIT's stats in small glass chips over it, and ONE glass command dock.
//
// 60 fps rules for this screen (ORBIT HOLO, 2026-11-28): nothing here runs a TimelineView; the only moving SwiftUI
// pieces are repeatForever scale/opacity/rotation animations (no body re-evaluation); no .shadow on anything that moves
// or pulses (RadialGradient halos instead); no blur over the globe except the dock's Liquid Glass (iOS 26+).

struct HomeView: View {
    @EnvironmentObject var model: OrbitModel
    @ObservedObject private var router = OrbitRouter.shared
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var globe = GlobeController()
    @State private var launched = false
    @State private var intro = false                        // the holo opening (first launch each day)
    @State private var finding: String?
    @State private var query = ""
    @State private var screen: HomeScreen?
    @State private var showPipeline = false
    @State private var picked: (name: String, lat: Double, lon: Double)?
    @State private var pending: OrbitRoute?                 // a link that came in while the planet was still forming
    @State private var diving = false                       // the camera is falling into a town
    @State private var tripOpen = false
    @State private var scoutedAt: ScoutHistory.Town?        // where the open Scout trip found businesses
    @State private var markersStale = false
    @State private var moneyGain: Double = 0                // new revenue waiting for its meteor
    @State private var moneyCheckedAt = Date.distantPast
    @State private var refreshedAt = Date.distantPast       // the pipeline numbers and the online flag
    @State private var retrying = false
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            GlobeView(markers: model.markers, controller: globe, onLaunched: arrived, onPick: pickPoint)
                .ignoresSafeArea()

            if launched && !intro {
                VStack(spacing: 0) {
                    top
                    Spacer()
                    if let f = finding {
                        Label(f, systemImage: "scope").font(.callout).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10).holoGlass(18, tint: .holoBlue)
                            .padding(.bottom, 10)
                    }
                    if let p = picked { pickBanner(p) }
                    dock
                }
                .transition(.opacity)
            }
            if intro {
                HoloIntroView(onDone: endIntro)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .background(Color.black)
        .fullScreenCover(item: $screen, onDismiss: coverClosed) { s in cover(s) }
        .sheet(isPresented: $showPipeline, onDismiss: { playMoneyIfReady() }) { PipelineView() }
        .task { refreshSoon() }
        .onAppear {
            OrbitMusic.shared.prepare()      // only caches the theme for win sounds; the holo intro is silent
            let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            if UserDefaults.standard.double(forKey: "introDay") != day {
                UserDefaults.standard.set(day, forKey: "introDay")
                intro = true
            }
            LaunchRoute.consume()                            // `ios launch ... --arg=-orbitRoute --arg=vision` (PC testing)
            consumeRoute()
            checkMoney()
        }
        .onChange(of: router.route) { _, _ in consumeRoute() }
        // the planet stops drawing while something covers it: a full-screen screen, or the intro's own 3D stage
        .onChange(of: screen?.id) { _, id in globe.setPaused(id != nil || intro) }
        .onChange(of: intro) { _, on in globe.setPaused(on || screen != nil) }
        .onChange(of: scenePhase) { _, p in
            if p == .active {
                checkMoney()
                refreshSoon()       // the PC may have come back (or the numbers moved) while ORBIT was away
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .orbitScouted)) { _ in
            markersStale = true
            if screen?.isScout == true { scoutedAt = ScoutHistory.all.last }
        }
    }

    @ViewBuilder
    private func cover(_ s: HomeScreen) -> some View {
        switch s {
        case .scout(let t): CityMapView(target: t.target)
        case .powerHour: PowerHourView()
        case .walkIn: HomeWalkIn()
        case .money: MoneyCockpitView()
        case .crew: CrewView()
        case .brainLab: BrainLabView()
        case .rose: VoiceView()
        case .timelapse: TimelapseView()
        case .deals: DealAnalyzerView()
        case .markets: MarketsView()
        case .vision: VisionView()
        case .core: CoreView()
        case .palette: CommandPaletteView()
        case .capture: CaptureView()
        case .missions: MissionsView()
        case .copilot: CoPilotView()
        case .briefing: BriefingView()
        }
    }

    /// The intro finished (or was tapped away): show the HUD over the planet, then land any money that waited for it.
    private func endIntro() {
        guard intro else { return }
        withAnimation(.easeInOut(duration: 0.8)) { intro = false }
        playMoneyIfReady(after: 1.2)
    }

    // MARK: top HUD

    private var top: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 0) {
                HomeLensButton(icon: "circle.hexagongrid.circle", label: "CORE", tint: .holoViolet) { show(.core) }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    HoloTitle("ORBIT", size: 30)
                        .onLongPressGesture { Haptics.ignite(); intro = true }
                    HoloLabel("See the money around you", tint: .holoLilac)
                }
                Spacer(minLength: 0)
                HomeLensButton(icon: "viewfinder", label: "VISION", tint: .holoBlue, pulse: screen == nil) { show(.vision) }
            }
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 24).onEnded { v in      // pull down from the top: ORBIT COMMAND
                if v.translation.height > 60 && abs(v.translation.width) < 80 {
                    SoundFX.shared.play(.palette, volume: 0.6)
                    show(.palette)
                }
            })
            HStack(spacing: 6) {
                let known = model.online == true || !model.counts.isEmpty      // "–" until the PC answers, never a fake 0
                stat("LEADS", known ? "\(model.total)" : "–", .orbitCyan)
                stat("HOT", known ? "\(model.hot.count)" : "–", .orbitHot)
                stat("WON", known ? "\(model.counts["won"] ?? 0)" : "–", .orbitGood)
                HomeMissionsChip()
            }
            HomeTicker()
            if model.online == false {
                Button {
                    Haptics.tap()
                    retrying = true
                    refreshSoon(force: true)
                } label: {
                    Label(retrying ? "Checking Rose's PC…" : "Rose's PC is offline. Tap to retry.", systemImage: "wifi.slash")
                        .font(.caption).foregroundStyle(Color.orbitWarm)
                        .padding(.horizontal, 12).padding(.vertical, 6).holoGlass(14, tint: .orbitWarm)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .disabled(retrying)
            }
        }
        .padding(.top, 8)
    }

    /// A small holo glass chip: the number in its colour over a tiny tracked readout label.
    private func stat(_ label: String, _ value: String, _ c: Color) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(c)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(Color.holoIce.opacity(0.75))
        }
        .frame(minWidth: 56)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .holoGlass(14, tint: c)
    }

    // MARK: the command dock: ONE glass bar (Apple Liquid Glass on iOS 26) with the Scout field, Power Hour, Rose and
    // Walk-in, then the crystal app buttons (mood board panel 5: the glass control bar under the floating Earth)

    private var dock: some View {
        VStack(spacing: 8) {
            scoutBar
            HStack(alignment: .bottom, spacing: 0) {
                powerHourButton
                roseOrb
                HomeDockButton(label: "WALK-IN", icon: "figure.walk", tint: .orbitHot, size: 50) { show(.walkIn) }
            }
            dockRule
            appRows
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .holoLiquid(30, tint: .holoViolet)
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    /// A hairline of light between the hero buttons and the app buttons.
    private var dockRule: some View {
        Rectangle()
            .fill(LinearGradient(colors: [Color.holoLilac.opacity(0), Color.holoLilac.opacity(0.4), Color.holoLilac.opacity(0)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(height: 0.6)
            .padding(.horizontal, 20)
    }

    /// The two rows of crystal app buttons inside the dock's glass bar.
    private var appRows: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 2) {
                HomeDockButton(label: "MONEY", icon: "dollarsign", tint: .roseGold, size: 38) { show(.money) }
                HomeDockButton(label: "CREW", icon: "person.3.fill", tint: .orbitGood, size: 38) { show(.crew) }
                HomeDockButton(label: "BRAIN LAB", icon: "function", tint: .holoViolet, size: 38) { show(.brainLab) }
                HomeDockButton(label: "TIMELAPSE", icon: "clock.arrow.circlepath", tint: .orbitCyan, size: 38) { show(.timelapse) }
                HomeDockButton(label: "PIPELINE", icon: "chart.bar.xaxis", tint: .orbitWarm, size: 38) { show(.pipeline) }
            }
            HStack(alignment: .top, spacing: 2) {
                HomeDockButton(label: "CAPTURE", icon: "tray.and.arrow.down.fill", tint: .holoBlue, size: 34) { show(.capture) }
                HomeDockButton(label: "MISSIONS", icon: "flag.checkered", tint: .holoLilac, size: 34) { show(.missions) }
                HomeDockButton(label: "DEALS", icon: "house.fill", tint: .roseGold, size: 34) { screen = .deals }
                HomeDockButton(label: "MARKETS", icon: "chart.line.uptrend.xyaxis", tint: .orbitGood, size: 34) { screen = .markets }
            }
        }
    }

    /// The Scout field: an inset well inside the dock's glass (no glass of its own, no blur).
    private var scoutBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "scope").foregroundStyle(Color.holoIce)
            TextField("", text: $query, prompt: Text("Scout a town… Roseburg, OR").foregroundColor(Color.holoLilac.opacity(0.5)))
                .foregroundStyle(.white)
                .focused($typing)
                .submitLabel(.go)
                .onSubmit(scoutQuery)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button(action: scoutQuery) {
                    Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Color.orbitCyan)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Scout this town")
            }
            Rectangle()
                .fill(LinearGradient(colors: [Color.holoLilac.opacity(0), Color.holoLilac.opacity(0.5), Color.holoLilac.opacity(0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 1, height: 26)
            Button {
                typing = false
                go(.here)
            } label: {
                Image(systemName: "location.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.holoIce)
                    .frame(width: 44, height: 44)                  // 44 pt targets
                    .background(Circle().fill(RadialGradient(colors: [Color.orbitCyan.opacity(0.4), Color.orbitCyan.opacity(0)],
                                                             center: .center, startRadius: 2, endRadius: 20)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Scout near me")
        }
        .padding(.leading, 14).padding(.trailing, 2)
        .background(Capsule().fill(Color.holoVoid.opacity(0.5)))
        .overlay(Capsule().strokeBorder(Holo.rim, lineWidth: 0.6))
    }

    /// The money feature: a gold crystal orb (glass rim, light inside), the second biggest button, with a ring that
    /// keeps pulsing out of it (one repeatForever animation; it stops while a screen covers Home).
    private var powerHourButton: some View {
        Button {
            Haptics.ignite()
            show(.powerHour)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.roseGold.opacity(0.42), Color.roseGold.opacity(0)],
                                             center: .center, startRadius: 16, endRadius: 46))
                        .frame(width: 92, height: 92)
                    if screen == nil {
                        HomePulseRing(tint: .roseGold, period: 1.8, grow: 1.5, peak: 0.75, lineWidth: 2)
                    }
                    Circle().fill(Holo.orbFill(.roseGold, active: true))
                    Circle().fill(RadialGradient(colors: [Color.roseGold.opacity(0.55), Color.roseGold.opacity(0)],
                                                 center: UnitPoint(x: 0.5, y: 0.62), startRadius: 1, endRadius: 28))
                    Circle().strokeBorder(Holo.rim, lineWidth: 1.1)
                    Circle().strokeBorder(Color.roseGold.opacity(0.5), lineWidth: 0.8).padding(3)
                    Circle()
                        .trim(from: 0.58, to: 0.86)
                        .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                        .padding(6)
                    Image(systemName: "bolt.fill").font(.system(size: 23, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: [Color.white, Color.roseGold], startPoint: .top, endPoint: .bottom))
                }
                .frame(width: 56, height: 56)
                Text("POWER HOUR").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.4)
                    .foregroundStyle(Color.roseGold)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Start Power Hour")
    }

    /// Rose: the biggest thing on the dock. A crystal core in its own orbit line with a moon riding it.
    private var roseOrb: some View {
        Button {
            Haptics.ignite()
            show(.rose)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.holoViolet.opacity(0.5), Color.holoViolet.opacity(0)],
                                             center: .center, startRadius: 20, endRadius: 58))
                        .frame(width: 116, height: 116)
                        .allowsHitTesting(false)
                    if screen == nil {
                        HomeOrbitRing(diameter: 94, tint: .holoLilac, period: 9)
                    }
                    HomeRoseCrystal()
                        .frame(width: 64, height: 64)
                }
                .frame(width: 74, height: 74)
                .contentShape(Circle())
                Text("ROSE").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(2.4)
                    .foregroundStyle(Color.holoLilac)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Talk to Rose")
    }

    private func pickBanner(_ p: (name: String, lat: Double, lon: Double)) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HoloLabel("SEND SCOUT TO", tint: .holoLilac)
                Text(p.name).font(.headline).foregroundStyle(.white).lineLimit(1)
            }
            Spacer()
            Button {
                go(.coord(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), p.name))
                picked = nil
            } label: {
                // padding inside the label: the whole capsule is the target, not just the word
                Text("Go").font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(LinearGradient(colors: [Color.holoBlue, Color.holoViolet], startPoint: .leading, endPoint: .trailing),
                                in: Capsule())
                    .overlay(Capsule().strokeBorder(Holo.rim, lineWidth: 1))
            }
            .buttonStyle(PressScale())
            Button { withAnimation(.easeOut(duration: 0.2)) { picked = nil } } label: {
                Image(systemName: "xmark").foregroundStyle(Color.holoLilac.opacity(0.8))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
        .padding(14)
        .holoGlass(20)
        .padding(.horizontal, 16).padding(.bottom, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: actions

    private func arrived() {
        withAnimation(.easeOut(duration: 0.8)) { launched = true }
        Greeting.playOnce()
        if let p = pending {
            pending = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { show(p) }
        }
        playMoneyIfReady()
    }

    private func scoutQuery() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        typing = false
        go(.place(q))
    }

    /// Every Scout trip starts with the dive: the planet turns to the town and the camera falls into it.
    private func go(_ t: ScoutStore.Target) {
        guard !diving, finding == nil else { return }       // one trip at a time: no second dive or Scout on top
        Haptics.tap()
        switch t {
        case .coord(let c, _):
            dive(c.latitude, c.longitude) { showTrip(t) }
        case .here:
            // fall toward the last fix the phone already has (no new GPS request); Roseburg when it has none
            let last = CLLocationManager().location?.coordinate
            dive(last?.latitude ?? GlobeView.Rig.home.lat, last?.longitude ?? GlobeView.Rig.home.lon) { showTrip(t) }
        case .place(let q):
            finding = "Finding \(q)…"
            Task {
                let mark = try? await CLGeocoder().geocodeAddressString(q).first
                await MainActor.run {
                    finding = nil
                    guard screen == nil, !showPipeline else { return }     // something else opened while it looked
                    guard let c = mark?.location?.coordinate else {
                        showTrip(t)         // let Scout explain what went wrong
                        return
                    }
                    let name = mark?.locality ?? q
                    dive(c.latitude, c.longitude) { showTrip(.coord(c, name)) }
                }
            }
        }
    }

    private func dive(_ lat: Double, _ lon: Double, then: @escaping () -> Void) {
        diving = true
        globe.dive(lat: lat, lon: lon, then: then)
    }

    private func showTrip(_ t: ScoutStore.Target) {
        diving = false
        tripOpen = true
        scoutedAt = nil
        picked = nil
        screen = .scout(ScoutTrip(target: t))
    }

    /// Whatever was open closed: rise out of a scouted town (with a ring where Scout found businesses), refresh the
    /// globe's town markers, then land any new money.
    private func coverClosed() {
        guard screen == nil else { return }          // it was swapped straight for another screen
        // Power Hour and Walk-in only run inside their screens: with every screen closed, a countdown left on the
        // Lock Screen would be lying (closing Power Hour mid-hour ends its run)
        OrbitLive.endAll()
        UIApplication.shared.isIdleTimerDisabled = false        // the globe never needs to hold the screen awake
        refreshSoon()
        if tripOpen {
            tripOpen = false
            globe.rise()
            if let t = scoutedAt {
                scoutedAt = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    globe.play(GlobeFX.shockwave(lat: t.lat, lon: t.lon, color: UIColor(Color.orbitCyan)))
                }
            }
        }
        if markersStale {
            markersStale = false
            Task { await model.refreshMarkers() }
        }
        playMoneyIfReady(after: 1.6)
    }

    // MARK: routes (orbit:// links, Siri, widgets, Live Activities, and the dock)

    private func consumeRoute() {
        guard let r = router.route else { return }
        router.route = nil
        show(r)
    }

    /// Opens a screen. Waits for the launch sequence on a cold start, and closes whatever is open first.
    private func show(_ r: OrbitRoute) {
        guard launched else { pending = r; return }
        guard !diving else { return }
        // A link to the screen that is already up (the Power Hour Live Activity tapped mid-hour, a double tap) keeps
        // it: closing and reopening would throw away the running hour or walk.
        guard !isOpen(r) else { return }
        guard screen == nil, !showPipeline else {
            screen = nil
            showPipeline = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { present(r) }
            return
        }
        present(r)
    }

    private func isOpen(_ r: OrbitRoute) -> Bool {
        let id: String
        switch r {
        case .scout, .here: return false                 // a new place is a new trip
        case .pipeline: return showPipeline && screen == nil
        case .powerHour: id = "powerhour"
        case .walkIn: id = "walkin"
        case .money: id = "money"
        case .crew: id = "crew"
        case .brainLab: id = "brainlab"
        case .rose: id = "rose"
        case .timelapse: id = "timelapse"
        case .vision: id = "vision"
        case .core: id = "core"
        case .palette: id = "palette"
        case .capture: id = "capture"
        case .missions: id = "missions"
        case .copilot: id = "copilot"
        case .briefing, .radio: id = "briefing"
        case .live, .deck, .whisper, .wingman, .talk, .halo, .spar, .studio, .hunt, .shield, .eye, .bio, .looks, .ghost,
             .genesis, .genesisTool, .town, .avatar, .highlights: id = "rose"   // the legacy Home has no ears screens
        case .lensTool: id = "vision"
        }
        return screen?.id == id
    }

    /// Pipeline numbers and the online flag: on launch, back from a screen, back to the app, and on a retry tap.
    /// At most every 30 s unless forced.
    private func refreshSoon(force: Bool = false) {
        guard force || Date().timeIntervalSince(refreshedAt) > 30 else { return }
        refreshedAt = Date()
        Task {
            await model.refresh()
            await MainActor.run { retrying = false }
        }
    }

    private func present(_ r: OrbitRoute) {
        picked = nil
        switch r {
        case .scout(let town): go(.place(town))
        case .here: go(.here)
        case .powerHour: screen = .powerHour
        case .walkIn: screen = .walkIn
        case .money: screen = .money
        case .crew: screen = .crew
        case .brainLab: screen = .brainLab
        case .pipeline: showPipeline = true
        case .rose: screen = .rose
        case .timelapse: screen = .timelapse
        case .vision: screen = .vision
        case .core: screen = .core
        case .palette: screen = .palette
        case .capture: screen = .capture
        case .missions: screen = .missions
        case .copilot: screen = .copilot
        case .briefing, .radio: screen = .briefing        // the legacy Home has no Radio screen
        case .live, .deck, .whisper, .wingman, .talk, .halo, .spar, .studio, .hunt, .shield, .eye, .bio, .looks, .ghost,
             .genesis, .genesisTool, .town, .avatar, .highlights: screen = .rose   // nor the ears screens
        case .lensTool: screen = .vision                 // the legacy Home has no per-tool screen
        }
    }

    // MARK: money meteor (this month's Stripe total went up since the globe last looked)

    private func checkMoney() {
        guard Date().timeIntervalSince(moneyCheckedAt) > 20 else { return }
        moneyCheckedAt = Date()
        Task {
            guard let j = try? await RoseAPI.json("/api/stripe", timeout: 30), (j["ok"] as? Bool) == true,
                  let month = j["month"] as? Double, month.isFinite else { return }
            await MainActor.run { noteMoney(month) }
        }
    }

    private func noteMoney(_ month: Double) {
        let d = UserDefaults.standard
        let stamp = Self.monthStamp()
        let firstLook = d.string(forKey: "globeMoneySeenMonth") == nil
        // a new calendar month starts from $0, so its first payment still lands
        let seen = d.string(forKey: "globeMoneySeenMonth") == stamp ? d.double(forKey: "globeMoneySeen") : 0
        d.set(month, forKey: "globeMoneySeen")
        d.set(stamp, forKey: "globeMoneySeenMonth")
        // the very first look only remembers the total: the month so far is not one new "Stripe payment"
        guard !firstLook else { return }
        let gain = month - seen
        guard gain >= 0.01 else { return }
        moneyGain += gain
        TimelapseLog.add(.money, lat: GlobeView.Rig.home.lat, lon: GlobeView.Rig.home.lon, label: "Stripe payment", amount: gain)
        playMoneyIfReady()
    }

    /// The meteor only lands on an open, settled globe (not under the intro, whose stage pauses the planet); otherwise
    /// it waits for the next chance.
    private func playMoneyIfReady(after delay: TimeInterval = 0.9) {
        guard moneyGain > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard moneyGain > 0, launched, !intro, screen == nil, !showPipeline, !diving, finding == nil else { return }
            let amount = moneyGain
            moneyGain = 0
            globe.celebrate(amount: amount)
        }
    }

    private static func monthStamp() -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    /// Tapped the planet: name the place under the finger, then offer to send Scout there.
    private func pickPoint(_ lat: Double, _ lon: Double) {
        typing = false
        Task {
            let marks = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon))
            let m = marks?.first
            // a town name when there is one ("Roseburg, OR"); otherwise the state or country, never "Division No. 23"
            let name = m?.locality.map { [$0, m?.administrativeArea].compactMap { $0 }.joined(separator: ", ") }
                ?? m?.administrativeArea ?? m?.country ?? ""
            await MainActor.run {
                guard screen == nil, !diving else { return }        // a trip started meanwhile: no stale banner under it
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    picked = (name.isEmpty ? String(format: "%.2f°, %.2f°", lat, lon) : name, lat, lon)
                }
            }
        }
    }
}

// MARK: - HUD pieces (this file)

/// The day's crew missions and the streak as one small glass chip: the same numbers as Crew's mini pill, drawn without
/// its animated flame, so nothing on Home redraws on a timer.
private struct HomeMissionsChip: View {
    @State private var missions: [CrewMission] = CrewStats.missions()
    @State private var streak: Int = CrewStats.streak

    var body: some View {
        let done: Int = missions.filter(\.done).count
        let all: Bool = done == missions.count
        let tint: Color = all ? Color.orbitGood : Color.roseGold
        let flame: Color = streak > 0 ? Color.orbitWarm : Color.white.opacity(0.4)
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(flame)
                Text("\(streak)").font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(flame)
                Text("\(done)/\(missions.count)").font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
            }
            .frame(height: 20)
            Text("MISSIONS")
                .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(Color.holoIce.opacity(0.75))
        }
        .frame(minWidth: 56)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .holoGlass(14, tint: tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Crew missions: \(done) of \(missions.count) done today. Streak: \(streak) days.")
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .orbitCrewChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in reload() }
    }

    private func reload() {
        missions = CrewStats.missions()
        streak = CrewStats.streak
    }
}

/// Living Earth in one holo line: the day's biggest quake, else the ISS right now. It watches the feed itself, so the
/// ISS updating every few seconds redraws this line only, not all of Home.
private struct HomeTicker: View {
    @ObservedObject private var feed = LivingEarthFeed.shared

    var body: some View {
        if let h = feed.headline ?? feed.iss {
            let quake: Bool = feed.headline != nil
            let tint: Color = quake ? Color.holoMagenta : Color.holoBlue
            HStack(spacing: 7) {
                Image(systemName: quake ? "waveform.path.ecg" : "sparkles")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint)
                Text(h.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(Color.holoIce.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .holoGlass(12, tint: tint)
            .padding(.horizontal, 24)
        }
    }
}

/// A ring that keeps swelling out of a crystal and fading: one repeatForever scale + opacity animation that SwiftUI
/// interpolates (no timeline re-evaluating a view). Hidden under Reduce Motion.
private struct HomePulseRing: View {
    let tint: Color
    var period: Double = 2
    var grow: CGFloat = 1.5
    var peak: Double = 0.7
    var lineWidth: CGFloat = 1.5
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(tint.opacity(peak), lineWidth: lineWidth)
            .scaleEffect(on ? grow : 1)
            .opacity(reduceMotion ? 0 : (on ? 0 : 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: period).repeatForever(autoreverses: false)) { on = true }
                }
            }
    }
}

/// A tilted orbit line with a moon riding it, turned by one repeatForever rotation (no timeline, no shadow).
private struct HomeOrbitRing: View {
    let diameter: CGFloat
    var tint: Color = .holoLilac
    var period: Double = 9
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let line = AngularGradient(colors: [tint.opacity(0.0), tint.opacity(0.9), Color.white.opacity(0.95),
                                            tint.opacity(0.4), tint.opacity(0.0)],
                                   center: .center)
        let moon = RadialGradient(colors: [Color.white, tint.opacity(0.7), tint.opacity(0.0)],
                                  center: .center, startRadius: 0, endRadius: 6)
        return ZStack {
            Circle().stroke(line, lineWidth: 1)
            Circle().fill(moon).frame(width: 12, height: 12).offset(x: diameter / 2)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(spin ? 360 : 0))
        .rotation3DEffect(.degrees(68), axis: (x: 1, y: 0, z: 0), perspective: 0.35)
        .rotationEffect(.degrees(-16))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(.linear(duration: period).repeatForever(autoreverses: false)) { spin = true }
            }
        }
    }
}

/// Rose's crystal: a glass sphere with a violet-blue nebula and a magenta spark inside, all static gradients.
private struct HomeRoseCrystal: View {
    var body: some View {
        let nebula = RadialGradient(colors: [Color.holoLilac.opacity(0.95), Color.holoViolet.opacity(0.8),
                                             Color.holoBlue.opacity(0.42), Color.holoNight.opacity(0.95)],
                                    center: UnitPoint(x: 0.42, y: 0.36), startRadius: 1, endRadius: 38)
        let spark = RadialGradient(colors: [Color.holoMagenta.opacity(0.5), Color.holoMagenta.opacity(0.0)],
                                   center: UnitPoint(x: 0.64, y: 0.72), startRadius: 1, endRadius: 24)
        let glyph = LinearGradient(colors: [Color.white, Color.holoIce], startPoint: .top, endPoint: .bottom)
        return ZStack {
            Circle().fill(nebula)
            Circle().fill(spark)
            Circle().strokeBorder(Holo.rim, lineWidth: 1.1)
            Circle()
                .trim(from: 0.58, to: 0.86)
                .stroke(Color.white.opacity(0.65), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .padding(6)
            Image(systemName: "waveform")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(glyph)
        }
    }
}

/// The crystal face of Home's lens buttons: HoloOrbButton's look (a halo in its colour, light inside the glass, the
/// bright rim, a specular arc, a white-to-tint glyph). The halo is a RadialGradient, not a shadow.
private struct HomeCrystal: View {
    let icon: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        let halo = RadialGradient(colors: [tint.opacity(0.34), tint.opacity(0.0)], center: .center,
                                  startRadius: size * 0.3, endRadius: size * 0.85)
        let glyph = LinearGradient(colors: [Color.white, tint.opacity(0.9)], startPoint: .top, endPoint: .bottom)
        return ZStack {
            Circle().fill(halo).frame(width: size * 1.7, height: size * 1.7)
            Circle().fill(Holo.orbFill(tint))
            Circle().strokeBorder(Holo.rim, lineWidth: 1)
            Circle()
                .trim(from: 0.58, to: 0.86)
                .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .padding(size * 0.09)
            Image(systemName: icon)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(glyph)
        }
        .frame(width: size, height: size)
    }
}

/// The two lenses beside the wordmark: CORE (the intelligence) and VISION (the camera), always one tap away.
/// Crystal orbs; VISION keeps a ring pulsing out of the glass.
struct HomeLensButton: View {
    let icon: String
    let label: String
    var tint: Color = .orbitCyan
    var pulse = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.ignite()
            action()
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    if pulse {
                        HomePulseRing(tint: tint, period: 2.2, grow: 1.45, peak: 0.6, lineWidth: 1.5)
                    }
                    HomeCrystal(icon: icon, tint: tint, size: 46)
                }
                .frame(width: 46, height: 46)
                Text(label).font(.system(size: 8.5, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            .frame(minWidth: 52, minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label == "VISION" ? "Open ORBIT Vision" : "Open the ORBIT Core")
    }
}

/// A crystal dock button with a tiny tracked label: HoloKit's HoloOrbButton, spread evenly across its row.
struct HomeDockButton: View {
    let label: String
    let icon: String
    var tint: Color = .orbitCyan
    var size: CGFloat = 46
    let action: () -> Void

    var body: some View {
        HoloOrbButton(icon: icon, label: label, tint: tint, size: size, action: action)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(label.capitalized)
    }
}

/// Walk-in Mode with "Build + Show" wired to Show Mode. The pitch opens over the radar (its own cover, never a second
/// one from Home), so closing it lands back on the street.
struct HomeWalkIn: View {
    @State private var pitch: Biz? = nil

    var body: some View {
        WalkInView(onShow: { b in
            CrewStats.record(.pitchShown)
            pitch = b
        })
        .fullScreenCover(item: $pitch, onDismiss: {
            // back on the street: the pitch let the screen sleep as it closed, Walk-in wants it awake (it sets this
            // back to false itself when it closes)
            UIApplication.shared.isIdleTimerDisabled = true
        }) { b in
            PitchView(biz: b, siteURL: nil)
                .onAppear {
                    // Walk-in lets the screen sleep again as it goes under this cover; the owner is still reading.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        UIApplication.shared.isIdleTimerDisabled = true
                    }
                }
        }
    }
}

/// Rose welcomes you aboard once, in her own voice (from the PC); later launches stay quiet.
enum Greeting {
    private static var player: AVAudioPlayer?

    static func playOnce() {
        guard !UserDefaults.standard.bool(forKey: "greeted") else { return }
        Task {
            guard let d = await RoseAPI.voice("ORBIT is online, boss. Pick a town and I'll send Scout.") else { return }
            await MainActor.run {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try? AVAudioSession.sharedInstance().setActive(true)
                player = try? AVAudioPlayer(data: d)
                player?.play()
                UserDefaults.standard.set(true, forKey: "greeted")
            }
        }
    }
}

// MARK: - Pairing: ORBIT uses Rose's PC as its brain, with its own device key.

struct PairView: View {
    @EnvironmentObject var model: OrbitModel
    @State private var link = ""
    @State private var error: String?

    var body: some View {
        ZStack {
            // the 3D stage behind everything: the crystal orb on its pedestal over the glossy floor
            HoloStage(hero: .orb, camera: .standard)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                HoloTitle("ORBIT", size: 40)
                    .padding(.top, 12)
                Spacer(minLength: 0)             // the stage's orb shows through here
                Text("Connect ORBIT to Rose's PC").font(.headline).foregroundStyle(.white)
                Text("On the PC, double-click **Pair ORBIT**, then scan the QR code with the Camera. Or paste the pairing link here.")
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(Color.holoIce.opacity(0.75))
                TextField("", text: $link, prompt: Text("orbit://pair?…").foregroundColor(.white.opacity(0.4)))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .foregroundStyle(.white)
                    .padding(14).holoGlass(16)
                Button {
                    if let u = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), RoseStore.pair(from: u) {
                        model.paired = true
                        Task { await model.refresh() }
                    } else {
                        error = "That isn't a pairing link. It starts with orbit://pair"
                    }
                } label: {
                    Text("Pair").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(LinearGradient(colors: [Color.holoBlue, Color.holoViolet], startPoint: .leading, endPoint: .trailing),
                                    in: Capsule())
                        .overlay(Capsule().strokeBorder(Holo.rim, lineWidth: 1))
                }
                if let e = error { Text(e).font(.caption).foregroundStyle(Color.orbitHot) }
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
    }
}
