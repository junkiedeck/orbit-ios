import CoreLocation
import SwiftUI
import UIKit

// MARK: - HOME (ORBIT 2.0): docs/reference/home-mockup.png element for element, with live data.
// Top bar · SYSTEM STATUS + weather · (the background's hero sphere shows through) · the ask bar · five tiles ·
// Business Pulse (new) · Active Mission + Quick Actions · Vision Mode. Every number is real or "–".
// Sizes follow the mockup's proportions, scaled ~1.3x where its text would be too small to read on a phone.

struct ShellHome: View {
    var active: Bool                                   // nothing covers Home: its live lines may animate
    let show: (ShellScreen) -> Void
    let select: (ShellTab) -> Void
    var ns: Namespace.ID? = nil                        // ShellRoot's zoom namespace (tiles grow into screens)
    var ready = true                                   // false while the intro film plays over Home

    @ObservedObject private var data = ShellHomeData.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var entered = ShellHome.shownOnce

    static var shownOnce = false                  // ShellRoot resets it when the intro replays

    private var live: Bool { active && scenePhase == .active }

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            ScrollView(.vertical, showsIndicators: false) {
                layout(w)
            }
            .refreshable { await data.refreshAll() }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task { await data.refresh() }
        .onAppear {
            if ready { enter() }
        }
        .onChange(of: ready) { _, r in
            if r {
                enter()
            } else {
                entered = false                        // the intro is replaying: the cards rise again after it
            }
        }
        .onChange(of: scenePhase) { _, p in
            if p == .active {
                Task { await data.refresh() }
            }
        }
    }

    private func layout(_ w: CGFloat) -> some View {
        let inner: CGFloat = max(0, w - 32)
        // the mockup's 24% / 20% widths, +10% so the text stays legible; both stay clear of the sphere in home_bg
        let statusW: CGFloat = (w * 0.262).rounded()
        let weatherW: CGFloat = (w * 0.225).rounded()
        let quickW: CGFloat = max(118, (inner * 0.345).rounded())
        let missionW: CGFloat = max(0, inner - quickW - 10)
        return VStack(spacing: 0) {
            topBar
                .chromeRise(entered, 0)
            HStack(alignment: .top, spacing: 0) {
                statusCard
                    .frame(width: statusW, height: 90)
                    .chromeRise(entered, 1)
                Spacer(minLength: 0)
                weatherCard
                    .frame(width: weatherW, height: 96)
                    .chromeRise(entered, 2)
            }
            .padding(.top, 12)
            // the background's hero sphere shows through here (the mockup's open middle)
            Color.clear
                .frame(height: 108)
                .accessibilityHidden(true)
            askBar
                .padding(.horizontal, 15)          // the mockup insets the ask bar further than the cards
                .chromeRise(entered, 3)
            tiles
                .padding(.top, 16)
                .chromeRise(entered, 4)
            pulse
                .padding(.top, 8)
                .chromeRise(entered, 5)
            HStack(spacing: 10) {
                missionCard(missionW)
                    .frame(width: missionW)
                quickActions
                    .frame(width: quickW)
            }
            .frame(height: 122)
            .padding(.top, 8)
            .chromeRise(entered, 6)
            visionCard
                .padding(.top, 10)
                .chromeRise(entered, 7)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 112)
    }

    private func enter() {
        guard !entered else { return }
        ShellHome.shownOnce = true
        DispatchQueue.main.async { entered = true }
    }

    // MARK: top bar

    private var topBar: some View {
        HStack(spacing: 0) {
            orbitMenu
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                ChromeCircleButton(icon: "waveform", label: "Talk to Rose") { show(.voice) }
                ChromeCircleButton(icon: "viewfinder", label: "Open the Lens") { show(.vision) }
                ChromeCircleButton(icon: "person", label: data.online == true ? "Settings. Rose's PC is online." : "Settings",
                                   dot: data.online == true) { select(.settings) }
            }
            .padding(.trailing, -3)
        }
        .frame(height: 42)
    }

    /// "ORBIT ⌄": the quick switcher.
    private var orbitMenu: some View {
        Menu {
            Button { select(.home) } label: { Label("Home", systemImage: "house") }
            Button { show(.vision) } label: { Label("Lens", systemImage: "viewfinder") }
            Button { show(.voice) } label: { Label("Rose", systemImage: "waveform") }
            Button { show(.powerHour) } label: { Label("Power Hour", systemImage: "bolt") }
        } label: {
            HStack(spacing: 10) {
                ChromeLogo(size: 22)
                Text("ORBIT")
                    .font(.system(size: 14, weight: .regular))
                    .tracking(1.3)
                    .foregroundStyle(Color.chromeText)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.chromeText2)
            }
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .frame(height: 38)
            .chromeGlassCapsule()
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("ORBIT menu")
    }

    // MARK: system status + weather

    private var statusCard: some View {
        let online: Bool? = data.online
        let state: String = online == nil ? "Checking" : (online == true ? "Online" : "Offline")
        let dot: Color = online == true ? Color.chromeOnline : (online == false ? Color.chromeWarm : Color.white.opacity(0.35))
        let line: String = data.statusLine
        return Button {
            Haptics.tap()
            Task { await data.recheck() }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ChromeCaps("System Status")
                HStack(spacing: 8) {
                    ChromeDot(color: dot, size: 8)
                    Text(state)
                        .font(.system(size: 14.5, weight: .regular))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                }
                .padding(.top, 7)
                Text(line)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 4)
                Spacer(minLength: 2)
                ChromeEKG(running: live, flat: online != true)
                    .frame(height: 18)
                    .padding(.horizontal, -3)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .chromeGlass(radius: 16)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("System status: \(state). \(line)")
        .accessibilityHint("Checks Rose's PC again")
    }

    private var weatherCard: some View {
        let wx: ShellWeather? = data.weather
        let temp: String = wx.map { "\($0.temp)°" } ?? "–"
        let cond: String = wx?.condition ?? "–"
        let highLow: String = "H:\(ShellHome.degrees(wx?.high)) L:\(ShellHome.degrees(wx?.low))"
        let symbol: String = wx?.symbol ?? "cloud.sun"
        let corner: String = wx?.local == true ? "location.fill" : "arrow.clockwise"
        return Button {
            Haptics.tap()
            Task { await data.refreshWeather() }
        } label: {
            VStack(spacing: 0) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .frame(height: 24)
                Text(temp)
                    .font(.system(size: 25, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(Color.chromeText)
                    .padding(.top, 3)
                Text(cond)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 1)
                Text(highLow)
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                Image(systemName: corner)
                    .font(.system(size: 7, weight: .medium))
                    .foregroundStyle(Color.chromeText3)
                    .padding(8)
            }
            .chromeGlass(radius: 16)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(wx == nil ? "Weather loading" : "Weather: \(temp), \(cond). High \(ShellHome.degrees(wx?.high)), low \(ShellHome.degrees(wx?.low)).")
        .accessibilityHint("Refreshes the weather")
    }

    // MARK: ask bar

    private var askBar: some View {
        ZStack(alignment: .trailing) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                SoundFX.shared.play(.palette, volume: 0.6)
                show(.palette)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("How can I help you today?")
                        .font(.system(size: 15, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    ChromeWaveform(running: live)
                        .frame(height: 18)
                }
                .padding(.leading, 20)
                .padding(.trailing, 62)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                .chromeGlass(radius: 31)
                .contentShape(RoundedRectangle(cornerRadius: 31, style: .continuous))
            }
            .buttonStyle(ChromePress())
            .chromeZoomSource("palette", in: ns)
            .accessibilityLabel("Ask ORBIT")
            .accessibilityHint("Opens ORBIT Command")
            Button {
                Haptics.ignite()
                show(.voice)
            } label: {
                ChromeMicOrb(size: 44)
                    .frame(width: 50, height: 50)
                    .contentShape(Circle())
            }
            .buttonStyle(ChromePress())
            .padding(.trailing, 7)
            .accessibilityLabel("Talk to Rose")
        }
    }

    // MARK: tiles

    private var tiles: some View {
        HStack(spacing: 8) {
            ChromeTile(icon: "camera", label: "Vision", radius: 14, height: 58, iconSize: 19) { show(.vision) }
            ChromeTile(icon: "cube", label: "Tools", radius: 14, height: 58, iconSize: 19) { show(.lensTools) }
                .chromeZoomSource("lenstools", in: ns)
            ChromeTile(icon: "paperplane", label: "Missions", radius: 14, height: 58, iconSize: 19) { show(.missions) }
                .chromeZoomSource("missions", in: ns)
            ChromeTile(icon: "brain", label: "Memory", radius: 14, height: 58, iconSize: 19) { show(.memory) }
                .chromeZoomSource("memory", in: ns)
            ChromeTile(icon: "square.grid.2x2", label: "More", radius: 14, height: 58, iconSize: 19) { show(.apps) }
                .chromeZoomSource("apps", in: ns)
        }
    }

    // MARK: business pulse (improvement: the money stays visible)

    private var pulse: some View {
        let r: Reality? = data.reality
        let calls: String = r.map { String($0.calls7d) } ?? "–"
        let leads: String = r.map { String($0.leads) } ?? "–"
        let actual: Double? = data.monthActual
        let target: Double? = r.flatMap { $0.target > 0 ? $0.target : nil }
        let money: String = ShellHome.moneyLine(actual, target)
        var frac: Double = 0
        if let a = actual, let t = target {
            frac = min(1, max(0, a / t))
        }
        return Button {
            Haptics.tap()
            show(.briefing)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                pulseStat(calls, "calls 7d")
                pulseRule
                pulseStat(leads, "leads")
                pulseRule
                VStack(alignment: .leading, spacing: 4) {
                    Text(money)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    ChromeProgress(value: frac, height: 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.chromeText3)
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .chromeGlassCapsule()
            .contentShape(Capsule())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("Business pulse: \(calls) calls in 7 days, \(leads) leads, \(money) this month.")
        .accessibilityHint("Opens today's briefing")
    }

    private func pulseStat(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(Color.chromeText)
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.chromeText2)
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var pulseRule: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 0.6, height: 14)
    }

    // MARK: active mission + quick actions

    private func missionCard(_ w: CGFloat) -> some View {
        let m: MissionInfo? = data.mission
        let loaded: Bool = data.missionsLoaded
        let failed: Bool = data.missionsFailed
        let needsYou: Bool = m?.needsYou == true
        let label: String = m == nil ? "Missions" : (needsYou ? "Needs your OK" : "Active Mission")
        let dot: Color = m == nil ? Color.white.opacity(0.35) : (needsYou ? Color.chromeWarm : Color.chromeIce)
        let empty: String = failed ? "Missions are offline" : "No active mission"
        let title: String = m.map { $0.title.isEmpty ? $0.goal : $0.title } ?? (loaded ? empty : "–")
        let pct: Int = Int(((m?.progress ?? 0) * 100).rounded())
        let textW: CGFloat = max(0, (w - 28) * 0.62)
        return ZStack(alignment: .topLeading) {
            ShellCityArt(width: w * 0.58, height: 122)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    ChromeDot(color: dot, size: 8)
                    Text(label)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                }
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                Spacer(minLength: 4)
                if let m {
                    HStack(spacing: 8) {
                        ChromeProgress(value: m.progress, height: 3)
                        Text("\(pct)%")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(Color.chromeText)
                    }
                    .padding(.bottom, 6)
                    ChromePill(title: "View Details", height: 26, fontSize: 11.5) { show(.missions) }
                        .padding(.vertical, -9)
                } else if loaded {
                    ChromePill(title: failed ? "Open Missions" : "Start one", height: 26, fontSize: 11.5) {
                        show(failed ? .missions : .palette)
                    }
                    .padding(.vertical, -9)
                }
            }
            .frame(width: textW, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
        }
        .chromeGlass(radius: 20)
        .accessibilityElement(children: .contain)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11, weight: .regular))
                Text("Quick Actions")
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.chromeText)
            .padding(.horizontal, 11)
            .frame(height: 18)
            VStack(spacing: 0) {
                quickRow("doc.text", "Summarize", summarize)
                quickRow("calendar", "Create Plan") { show(.palette) }
                quickRow("chart.bar", "Analyze") { show(.palette) }
                quickRow("magnifyingglass", "Search Web") { show(.palette) }
            }
            .padding(.top, 4)
        }
        .padding(.top, 9)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chromeGlass(radius: 20)
    }

    private func quickRow(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .regular))
                    .frame(width: 19, height: 19)
                    .chromeInsetCircle(fill: 0.25)
                Text(title)
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .regular))
                    .foregroundStyle(Color.chromeText2)
            }
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(title)
    }

    /// Summarize what's on the clipboard; with nothing copied, ORBIT Command opens instead.
    private func summarize() {
        let clip: String = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if clip.isEmpty {
            show(.palette)
        } else {
            show(.summarize(String(clip.prefix(12_000))))
        }
    }

    // MARK: vision mode

    private var visionCard: some View {
        let title: String = data.scan.map { $0.title.isEmpty ? "Last scan" : $0.title } ?? "Scanning environment…"
        return Button {
            Haptics.tap()
            show(.vision)
        } label: {
            HStack(spacing: 14) {
                scanPhoto
                    .frame(width: 112, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 6) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Vision Mode")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Color.chromeText)
                                .lineLimit(1)
                            Text(title)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.chromeText2)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        ChromeReticle(size: 36, running: live)
                    }
                    ChromeProgress(value: nil, height: 2, running: live)
                        .padding(.top, 8)
                }
                .padding(.trailing, 40)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .leading)
            .chromeGlass(radius: 20)
            .overlay(alignment: .topTrailing) {
                ChromeChip(text: "Live", dot: .chromeOnline)
                    .padding(10)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel("Vision Mode. \(title)")
        .accessibilityHint("Opens the Lens")
    }

    @ViewBuilder
    private var scanPhoto: some View {
        if let img = data.scanImage {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.12), Color.black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "viewfinder")
                    .font(.system(size: 26, weight: .ultraLight))
                    .foregroundStyle(Color.chromeIce.opacity(0.8))
            }
        }
    }

    // MARK: formatting

    static func degrees(_ v: Int?) -> String {
        v.map { "\($0)°" } ?? "–"
    }

    static func dollars(_ v: Double) -> String {
        let n: Int = Int(v.rounded())
        return "$" + n.formatted()
    }

    static func moneyLine(_ actual: Double?, _ target: Double?) -> String {
        let a: String = actual.map { dollars($0) } ?? "$–"
        let t: String = target.map { dollars($0) } ?? "$–"
        return a + " of " + t
    }
}

/// The mission card's holographic wireframe city (a bundled render "mission_city"), faded into the glass on its left.
/// Without the render: an ice building glyph in a soft glow.
private struct ShellCityArt: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if let img = ChromeAssets.image("mission_city") {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
                .mask {
                    LinearGradient(stops: [
                        Gradient.Stop(color: Color.clear, location: 0),
                        Gradient.Stop(color: Color.black, location: 0.38),
                        Gradient.Stop(color: Color.black, location: 1),
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .blendMode(.screen)       // the render is on black: only its light lands on the glass
        } else {
            ZStack {
                RadialGradient(colors: [Color.chromeIce.opacity(0.22), Color.chromeIce.opacity(0.0)],
                               center: .center, startRadius: 2, endRadius: 64)
                Image(systemName: "building.2")
                    .font(.system(size: 46, weight: .ultraLight))
                    .foregroundStyle(Color.chromeIce.opacity(0.9))
            }
            .frame(width: width, height: height)
        }
    }
}

// MARK: - Home's live data (shared, so a tab switch never blanks a card)

@MainActor
final class ShellHomeData: ObservableObject {
    static let shared = ShellHomeData()

    @Published private(set) var online: Bool?
    @Published private(set) var statusLine = "–"
    @Published private(set) var weather: ShellWeather?
    @Published private(set) var mission: MissionInfo?
    @Published private(set) var missionsLoaded = false
    @Published private(set) var missionsFailed = false
    @Published private(set) var scan: ScanItem?
    @Published private(set) var scanImage: UIImage?
    @Published private(set) var reality: Reality?
    @Published private(set) var stripeMonth: Double?

    private var refreshedAt = Date.distantPast
    private var weatherAt = Date.distantPast
    private var pulseAt = Date.distantPast
    private var loading = false

    /// This month's revenue: the live Stripe total when the money watch has one, else the briefing's.
    var monthActual: Double? { stripeMonth ?? reality?.actual }

    /// Status, missions and the last scan: at most every 30 s unless forced. The weather keeps 15 minutes and the
    /// briefing numbers an hour (the PC caches the briefing for an hour; asking more often would only re-run it).
    func refresh(force: Bool = false) async {
        guard !loading else { return }
        guard force || Date().timeIntervalSince(refreshedAt) > 30 else { return }
        loading = true
        refreshedAt = Date()
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await self.loadStatus() }
            g.addTask { await self.loadWeather() }
            g.addTask { await self.loadMission() }
            g.addTask { await self.loadScan() }
            g.addTask { await self.loadPulse() }
        }
        loading = false
    }

    /// Pull to refresh: everything, now.
    func refreshAll() async {
        weatherAt = .distantPast
        pulseAt = .distantPast
        await refresh(force: true)
    }

    func refreshWeather() async {
        weatherAt = .distantPast
        await loadWeather()
    }

    func recheck() async {
        online = nil
        statusLine = "Checking…"
        await loadStatus()
    }

    func noteStripe(_ month: Double) {
        stripeMonth = month
    }

    private func loadStatus() async {
        guard RoseStore.isPaired else {
            online = false
            statusLine = "Not paired"
            return
        }
        let ok: Bool = await RoseAPI.ping()
        online = ok
        statusLine = ok ? "All Systems Nominal" : "Rose's PC is offline"
    }

    private func loadWeather() async {
        let maxAge: TimeInterval = weather == nil ? 60 : 900
        guard Date().timeIntervalSince(weatherAt) > maxAge else { return }
        weatherAt = Date()
        let spot: ShellSpot = ShellSpot.current()
        if let w = await ShellWeatherService.fetch(spot) {
            weather = w
        }
    }

    private func loadMission() async {
        guard RoseStore.isPaired else {
            mission = nil
            missionsFailed = true
            missionsLoaded = true
            return
        }
        do {
            let board: MissionBoard = try await OrbitOS.missions()
            mission = board.active.first(where: { $0.running }) ?? board.active.first
            missionsFailed = false
        } catch is CancellationError {
            return
        } catch {
            missionsFailed = mission == nil
        }
        missionsLoaded = true
    }

    private func loadScan() async {
        guard RoseStore.isPaired, let s = (try? await OrbitOS.scans(limit: 1))?.first else { return }
        let changed: Bool = s.scanID != scan?.scanID
        scan = s
        guard changed || scanImage == nil, !s.scanID.isEmpty else { return }
        if let img = await ShellHomeData.photo(scanID: s.scanID) {
            scanImage = img
        } else if changed {
            scanImage = nil
        }
    }

    private func loadPulse() async {
        guard RoseStore.isPaired, Date().timeIntervalSince(pulseAt) > 3600 else { return }
        pulseAt = Date()
        guard let b = try? await OrbitOS.briefing() else {
            pulseAt = Date().addingTimeInterval(-3300)          // failed: try again in about 5 minutes
            return
        }
        if let r = b.reality {
            reality = r
        }
    }

    /// The last scan's photo (GET /api/orbit/scan.jpg with this phone's key, like OrbitOS), shrunk for the card.
    nonisolated static func photo(scanID: String) async -> UIImage? {
        guard let base = RoseStore.baseURL, let key = RoseStore.key else { return nil }
        let id: String = scanID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? scanID
        guard let url = URL(string: base + "/api/orbit/scan.jpg?id=" + id) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue(key, forHTTPHeaderField: "X-Device")
        r.setValue("iphone", forHTTPHeaderField: "X-From")
        guard let res = try? await URLSession.shared.data(for: r),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let img = UIImage(data: res.0) else { return nil }
        let longest: CGFloat = max(img.size.width, img.size.height)
        guard longest > 480 else { return img }
        let scale: CGFloat = 480 / longest
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        return img.preparingThumbnail(of: size) ?? img
    }
}

// MARK: - Weather (Open-Meteo: free, no key)

/// Where "here" is: the phone's last fix when Location is already allowed (never a new prompt), else Roseburg.
struct ShellSpot {
    let lat: Double
    let lon: Double
    let local: Bool

    static let roseburg = ShellSpot(lat: 43.2165, lon: -123.3417, local: false)

    @MainActor
    static func current() -> ShellSpot {
        let lm = CLLocationManager()
        let s: CLAuthorizationStatus = lm.authorizationStatus
        guard s == .authorizedWhenInUse || s == .authorizedAlways, let c = lm.location?.coordinate,
              CLLocationCoordinate2DIsValid(c) else { return roseburg }
        return ShellSpot(lat: c.latitude, lon: c.longitude, local: true)
    }
}

struct ShellWeather: Equatable {
    let temp: Int
    let code: Int
    let day: Bool
    let high: Int?
    let low: Int?
    let local: Bool

    var condition: String { ShellWeather.describe(code, day: day).text }
    var symbol: String { ShellWeather.describe(code, day: day).symbol }

    /// WMO weather codes -> words and an SF Symbol.
    static func describe(_ code: Int, day: Bool) -> (text: String, symbol: String) {
        switch code {
        case 0: return ("Clear", day ? "sun.max" : "moon.stars")
        case 1: return ("Mostly Clear", day ? "sun.max" : "moon.stars")
        case 2: return ("Partly Cloudy", day ? "cloud.sun" : "cloud.moon")
        case 3: return ("Cloudy", "cloud")
        case 45, 48: return ("Fog", "cloud.fog")
        case 51, 53, 55: return ("Drizzle", "cloud.drizzle")
        case 56, 57, 66, 67: return ("Freezing Rain", "cloud.sleet")
        case 61, 63: return ("Rain", "cloud.rain")
        case 65: return ("Heavy Rain", "cloud.heavyrain")
        case 71, 73, 75, 77: return ("Snow", "cloud.snow")
        case 80, 81: return ("Showers", day ? "cloud.sun.rain" : "cloud.moon.rain")
        case 82: return ("Heavy Showers", "cloud.heavyrain")
        case 85, 86: return ("Snow Showers", "cloud.snow")
        case 95: return ("Thunderstorm", "cloud.bolt")
        case 96, 99: return ("Storm + Hail", "cloud.bolt.rain")
        default: return ("–", "cloud")
        }
    }
}

enum ShellWeatherService {
    static func fetch(_ spot: ShellSpot) async -> ShellWeather? {
        let format: String = "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
            + "&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min"
            + "&temperature_unit=fahrenheit&timezone=auto"
        guard let url = URL(string: String(format: format, spot.lat, spot.lon)) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let res = try? await URLSession.shared.data(for: r),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let j = (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any],
              let cur = j["current"] as? [String: Any],
              let temp = (cur["temperature_2m"] as? NSNumber)?.doubleValue else { return nil }
        let code: Int = (cur["weather_code"] as? NSNumber)?.intValue ?? -1
        let day: Bool = ((cur["is_day"] as? NSNumber)?.intValue ?? 1) == 1
        let daily: [String: Any]? = j["daily"] as? [String: Any]
        let hi: Double? = ((daily?["temperature_2m_max"] as? [Any])?.first as? NSNumber)?.doubleValue
        let lo: Double? = ((daily?["temperature_2m_min"] as? [Any])?.first as? NSNumber)?.doubleValue
        return ShellWeather(temp: Int(temp.rounded()), code: code, day: day,
                            high: hi.map { Int($0.rounded()) }, low: lo.map { Int($0.rounded()) }, local: spot.local)
    }
}

// MARK: - Summarize: a quick action's answer in a glass sheet (ORBIT Command has no prefill, so this asks the core)

struct ShellThinkSheet: View {
    let title: String
    let source: String
    let prompt: String
    @Environment(\.dismiss) private var dismiss
    @State private var result: ThinkResult?
    @State private var failure: String?
    @State private var busy = false
    @State private var copied = false

    var body: some View {
        ZStack {
            ChromeStill(name: "home_bg")
                .ignoresSafeArea()
            Color.black.opacity(0.6)
                .ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    sourceCard
                    if busy {
                        busyCard
                    }
                    if let f = failure {
                        failureCard(f)
                    }
                    if let r = result {
                        answerCard(r)
                    }
                }
                .padding(16)
            }
        }
        .presentationBackground(Color.black)
        .preferredColorScheme(.dark)
        .task { await run() }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("Quick Action")
                Text(title)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChromeCaps("From your clipboard")
            Text(source)
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
                .lineLimit(4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 20)
    }

    private var busyCard: some View {
        HStack(spacing: 12) {
            ChromeWaveform(bars: 28, running: busy)
                .frame(width: 70, height: 18)
            Text("Rose is reading…")
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText)
            Spacer()
        }
        .padding(14)
        .chromeGlass(radius: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rose is reading")
    }

    private func failureCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeWarm)
            ChromePill(title: "Try again", trailing: "arrow.clockwise") {
                Task { await run() }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 20)
    }

    private func answerCard(_ r: ThinkResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("Summary")
            Text(r.answer.isEmpty ? "Rose had nothing to add." : r.answer)
                .font(.system(size: 15.5))
                .foregroundStyle(Color.chromeText)
                .textSelection(.enabled)
            if !r.detail.isEmpty {
                Text(r.detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.chromeText2)
                    .textSelection(.enabled)
            }
            ChromePill(title: copied ? "Copied" : "Copy", trailing: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = r.detail.isEmpty ? r.answer : r.answer + "\n\n" + r.detail
                copied = true
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 22)
    }

    private func run() async {
        guard !busy else { return }
        busy = true
        failure = nil
        SoundFX.shared.play(.think, volume: 0.5)
        do {
            let r: ThinkResult = try await OrbitOS.think(prompt, context: "chat")
            result = r
            SoundFX.shared.play(.done, volume: 0.7)
        } catch is CancellationError {
            busy = false
            return
        } catch {
            failure = OrbitOS.explain(error)
            SoundFX.shared.play(.error, volume: 0.6)
        }
        busy = false
    }
}
