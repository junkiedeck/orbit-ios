import CoreLocation
import SwiftUI
import UIKit

// MARK: - ORBIT 2.0 shell: the root after pairing.
// A ZStack of the cinematic background, the current tab and the glass tab bar with Rose's raised crystal orb.
// Every screen opens from HERE (one fullScreenCover + one sheet), so two covers never stack and orbit:// links,
// Siri, widgets and Live Activities open the same screens the buttons do.

enum ShellTab: String, CaseIterable, Identifiable {
    case home, discover, projects, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .discover: return "Discover"
        case .projects: return "Projects"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .discover: return "safari"
        case .projects: return "folder"
        case .settings: return "gearshape"
        }
    }

    var activeIcon: String { icon + ".fill" }
}

/// Every screen the shell can open. Sheets: ORBIT Command, the apps grid, Pipeline, X-Ray, Summarize.
enum ShellScreen: Identifiable {
    case voice, vision, palette, missions, memory, briefing, core, capture, copilot, decisions
    case powerHour, walkIn, money, crew, brainLab, timelapse, pipeline, deals, markets, apps
    case radio                            // ORBIT 3.0 #48 Radio Rose
    case live, deck, whisper, wingman, talk, halo, spar     // ORBIT 3.0 phase 2: in your ears
    case studio                           // ORBIT 3.0 phase 3: camera products
    case hunt                             // ORBIT 3.0 phase 4: Hunt
    case shield                           // ORBIT 3.0 #29 Shield
    case eye                              // ORBIT 3.0 #25 Rose's Eye
    case bio                              // ORBIT 3.0 #17 Bio Mode
    case looks                            // ORBIT 3.0 #16 Shape-shifter
    case ghost                            // ORBIT 3.0 #15 Ghost Hands
    case genesis                          // ORBIT 3.0 #22 Genesis
    case genesisTool(String)              // one of its tools
    case town                             // ORBIT 3.0 #23 Roseburg in a Box
    case avatar                           // ORBIT 3.0 #26 Avatar + The Show
    case highlights                       // ORBIT 3.0 #44 Highlight Factory
    case lensTools                        // the tool picker (sheet)
    case lensTool(LensTool)               // the Lens, opened straight into one tool
    case scout(ScoutTrip)
    case xray(name: String, url: String)
    case summarize(String)

    var id: String {
        switch self {
        case .voice: return "rose"
        case .vision: return "vision"
        case .palette: return "palette"
        case .missions: return "missions"
        case .memory: return "memory"
        case .briefing: return "briefing"
        case .core: return "core"
        case .capture: return "capture"
        case .copilot: return "copilot"
        case .decisions: return "decisions"
        case .powerHour: return "powerhour"
        case .walkIn: return "walkin"
        case .money: return "money"
        case .crew: return "crew"
        case .brainLab: return "brainlab"
        case .timelapse: return "timelapse"
        case .pipeline: return "pipeline"
        case .deals: return "deals"
        case .markets: return "markets"
        case .apps: return "apps"
        case .radio: return "radio"
        case .live: return "live"
        case .deck: return "deck"
        case .whisper: return "whisper"
        case .wingman: return "wingman"
        case .talk: return "talk"
        case .halo: return "halo"
        case .spar: return "spar"
        case .studio: return "studio"
        case .hunt: return "hunt"
        case .shield: return "shield"
        case .eye: return "eye"
        case .bio: return "bio"
        case .looks: return "looks"
        case .ghost: return "ghost"
        case .genesis: return "genesis"
        case .genesisTool(let id): return "genesis-" + id
        case .town: return "town"
        case .avatar: return "avatar"
        case .highlights: return "highlights"
        case .lensTools: return "lenstools"
        case .lensTool(let t): return "lens-" + t.rawValue
        case .scout(let t): return "scout-" + t.id.uuidString
        case .xray(let name, let url): return "xray-" + name + "|" + url
        case .summarize: return "summarize"
        }
    }

    var isSheet: Bool {
        switch self {
        case .palette, .apps, .pipeline, .xray, .summarize, .lensTools: return true
        default: return false
        }
    }
}

struct ShellRoot: View {
    @EnvironmentObject var model: OrbitModel
    @ObservedObject private var router = OrbitRouter.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: ShellTab = ShellTab(rawValue: UserDefaults.standard.string(forKey: "orbitTab") ?? "") ?? .home
    @State private var cover: ShellScreen?
    @State private var sheet: ShellScreen?
    @State private var pending: ShellScreen?           // waits for the open screen to finish closing
    @State private var started = false
    @State private var refreshedAt = Date.distantPast
    // the cold-launch intro (Shell/ShellIntro.swift); `-orbitNoIntro 1` skips it for screenshot runs
    @State private var intro = ShellIntroPrefs.enabled
    @State private var awayAt: Date?                   // back after 10+ minutes away = the intro again
    @Namespace private var zoomNS                      // tiles zoom into their screens (iOS 18+)

    var body: some View {
        let covered: Bool = cover != nil
        let backdrop: String = tab == .discover ? "discover_bg" : "home_bg"
        return ZStack(alignment: .bottom) {
            // one video layer at a time: Discover has its own loop (the holographic Earth)
            // held on its first frame while the intro film plays: the film ends on exactly that frame
            ChromeBackground(video: backdrop, paused: covered || intro)
                .id(backdrop)
            // the intro plays over the bare world. Home is already built underneath (hidden, its live lines paused),
            // so the handoff is only a fade; its cards rise in, staggered, once the film is done
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(intro ? 0 : 1)
                .allowsHitTesting(!intro)
                .accessibilityHidden(intro)
            ChromeTabBar(tab: tab, select: select, orb: openRose, ns: zoomNS)
                .padding(.horizontal, 18)
                .padding(.bottom, 4)
                .opacity(intro ? 0 : 1)
                .offset(y: intro ? 24 : 0)
                .allowsHitTesting(!intro)
            if intro {
                ShellIntro(onDone: endIntro)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .background(Color.black)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .fullScreenCover(item: $cover, onDismiss: closed) { s in screen(s).chromeZoomDestination(zoomID(s), in: zoomNS) }
        .sheet(item: $sheet, onDismiss: closed) { s in screen(s).chromeZoomDestination(zoomID(s), in: zoomNS) }
        .onAppear(perform: start)
        .onChange(of: router.route) { _, _ in consumeRoute() }
        .onReceive(NotificationCenter.default.publisher(for: .orbitReplayIntro)) { _ in replayIntroNow() }
        .onReceive(NotificationCenter.default.publisher(for: .orbitShake)) { _ in BugReporter.shared.present() }
        .onChange(of: scenePhase) { _, p in
            if p == .background {
                awayAt = Date()
            }
            if p == .active {
                replayIntroIfAway()
                refreshSoon()
                ShellMoneyWatch.check()
            }
        }
    }

    /// Opening ORBIT again after 10+ minutes plays the intro film again (a fresh launch always does).
    private func replayIntroIfAway() {
        defer { awayAt = nil }
        guard let t = awayAt, Date().timeIntervalSince(t) >= 600, !intro, cover == nil, sheet == nil,
              ShellIntroPrefs.enabled else { return }
        ShellHome.shownOnce = false        // the cards rise in again after it
        intro = true
    }

    /// Settings -> "Play the intro now": back to Home and roll the film.
    private func replayIntroNow() {
        guard !intro else { return }
        cover = nil
        sheet = nil
        tab = .home
        ShellHome.shownOnce = false
        intro = true
    }

    /// Screens that zoom out of their tile (the Lens keeps a plain cover: its own drags stay free).
    private func zoomID(_ s: ShellScreen) -> String? {
        switch s {
        case .voice, .missions, .memory, .apps, .palette, .lensTools: return s.id
        default: return nil
        }
    }

    private func endIntro() {
        withAnimation(.easeOut(duration: 0.45)) { intro = false }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .home:
            ShellHome(active: cover == nil && sheet == nil && !intro, show: show, select: select, ns: zoomNS,
                      ready: !intro)
        case .discover:
            ShellDiscover(show: show)
        case .projects:
            ShellProjects(show: show)
        case .settings:
            ShellSettings()
        }
    }

    @ViewBuilder
    private func screen(_ s: ShellScreen) -> some View {
        switch s {
        case .voice: VoiceView()
        case .vision: VisionView()
        case .palette: CommandPaletteView()
        case .missions: MissionsView()
        case .memory: MemoryView()
        case .briefing: BriefingView()
        case .core: CoreView()
        case .capture: CaptureView()
        case .copilot: CoPilotView()
        case .decisions: DecisionsView()
        case .powerHour: PowerHourView()
        case .walkIn: HomeWalkIn()
        case .money: MoneyCockpitView()
        case .crew: CrewView()
        case .brainLab: BrainLabView()
        case .timelapse: TimelapseView()
        case .pipeline: PipelineView().environmentObject(model)
        case .deals: DealAnalyzerView()
        case .markets: MarketsView()
        case .apps: ShellAppsGrid(show: show)
        case .radio: RadioRoseView()
        case .live: RoseLiveView()
        case .deck: SwipeDeckView()
        case .whisper: WhisperView()
        case .wingman: WingmanView()
        case .talk: TalkMeterView()
        case .halo: HaloView()
        case .spar: SparringView()
        case .studio: StudioHubView()
        case .hunt: HuntView()
        case .shield: ShieldView()
        case .eye: EyeView()
        case .bio: BioView()
        case .looks: LooksView()
        case .ghost: GhostView()
        case .genesis: GenesisView()
        case .genesisTool(let id): GenesisToolView(id: id)
        case .town: TownView()
        case .avatar: AvatarView()
        case .highlights: HighlightsView()
        case .lensTools: ShellLensTools(show: show)
        case .lensTool(let t): ShellLensWithTool(tool: t)
        case .scout(let t): CityMapView(target: t.target)
        case .xray(let name, let url): XRayView(name: name, url: url)
        case .summarize(let text): ShellThinkSheet(title: "Summarize", source: text, prompt: "Summarize this:\n" + text)
        }
    }

    // MARK: opening and closing

    private func select(_ t: ShellTab) {
        guard t != tab else { return }
        Haptics.select()
        tab = t
    }

    private func openRose() {
        Haptics.ignite()
        show(.voice)
    }

    /// Opens a screen. A link to the screen that is already up keeps it (a Power Hour Live Activity tapped mid-hour
    /// must not restart the hour); anything else open closes first, then this one opens.
    private func show(_ s: ShellScreen) {
        if cover?.id == s.id || sheet?.id == s.id { return }
        if cover != nil || sheet != nil {
            pending = s
            cover = nil
            sheet = nil
            // onDismiss presents it; this is the safety net if a dismissal never reports back
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if let p = pending, cover == nil, sheet == nil {
                    pending = nil
                    present(p)
                }
            }
            return
        }
        present(s)
    }

    private func present(_ s: ShellScreen) {
        BugTrail.add("open " + s.id)
        if s.isSheet {
            sheet = s
        } else {
            cover = s
        }
    }

    private func closed() {
        if let next = pending {
            pending = nil
            DispatchQueue.main.async { present(next) }
            return
        }
        guard cover == nil, sheet == nil else { return }
        BugTrail.add("closed the screen")
        // Power Hour and Walk-in only run inside their screens: with every screen closed, a countdown left on the
        // Lock Screen would be lying (closing Power Hour mid-hour ends its run)
        OrbitLive.endAll()
        UIApplication.shared.isIdleTimerDisabled = false
        refreshSoon()
        ShellMoneyWatch.check()
        Task { await ShellHomeData.shared.refresh(force: true) }      // a mission may have started, a scan landed
    }

    private func start() {
        guard !started else { return }
        started = true
        OrbitMusic.shared.prepare()      // caches the theme for win sounds
        Greeting.playOnce()              // Rose's one-time welcome
        Task { await ShellHomeData.shared.refresh() }     // Home's cards have their data when the intro hands over
        refreshSoon()
        ShellMoneyWatch.check()
        LaunchRoute.consume()            // `-orbitRoute vision` launch argument (PC testing)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { consumeRoute() }
    }

    /// The pipeline numbers and the online flag (OrbitModel): on launch, back to the app, after a screen. 30 s apart.
    private func refreshSoon() {
        guard Date().timeIntervalSince(refreshedAt) > 30 else { return }
        refreshedAt = Date()
        Task { await model.refresh() }
    }

    // MARK: routes (orbit:// links, Siri, widgets, Live Activities)

    private func consumeRoute() {
        guard let r = router.route else { return }
        router.route = nil
        switch r {
        case .scout(let town):
            tab = .discover
            show(.scout(ScoutTrip(target: .place(town))))
        case .here:
            tab = .discover
            show(.scout(ScoutTrip(target: .here)))
        case .powerHour: show(.powerHour)
        case .walkIn: show(.walkIn)
        case .money: show(.money)
        case .crew: show(.crew)
        case .brainLab: show(.brainLab)
        case .pipeline: show(.pipeline)
        case .rose: show(.voice)
        case .timelapse: show(.timelapse)
        case .vision: show(.vision)
        case .core: show(.core)
        case .palette: show(.palette)
        case .capture: show(.capture)
        case .missions: show(.missions)
        case .copilot: show(.copilot)
        case .briefing: show(.briefing)
        case .radio: show(.radio)
        case .live: show(.live)
        case .deck: show(.deck)
        case .whisper: show(.whisper)
        case .wingman: show(.wingman)
        case .talk: show(.talk)
        case .halo: show(.halo)
        case .spar: show(.spar)
        case .studio: show(.studio)
        case .hunt: show(.hunt)
        case .shield: show(.shield)
        case .eye: show(.eye)
        case .bio: show(.bio)
        case .looks: show(.looks)
        case .ghost: show(.ghost)
        case .genesis: show(.genesis)
        case .genesisTool(let id): show(.genesisTool(id))
        case .town: show(.town)
        case .avatar: show(.avatar)
        case .highlights: show(.highlights)
        case .lensTool(let t): show(.lensTool(t))
        }
    }
}

// MARK: - Tab bar: a glass capsule with Rose's crystal raised in the middle

struct ChromeTabBar: View {
    let tab: ShellTab
    let select: (ShellTab) -> Void
    let orb: () -> Void
    var ns: Namespace.ID? = nil

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                item(.home)
                item(.discover)
                Color.clear.frame(width: 70)
                item(.projects)
                item(.settings)
            }
            .padding(.horizontal, 6)
            .frame(height: 52)
            .chromeGlassCapsule()
            Button(action: orb) {
                ChromeOrb(size: 60)
                    .frame(width: 66, height: 66)
                    .contentShape(Circle())
                    .chromeZoomSource("rose", in: ns)
            }
            .buttonStyle(ChromePress())
            .offset(y: -12)
            .accessibilityLabel("Talk to Rose")
        }
        .frame(height: 52)
    }

    private func item(_ t: ShellTab) -> some View {
        let on: Bool = t == tab
        let tint: Color = on ? Color.chromeText : Color.white.opacity(0.5)
        return Button {
            select(t)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: on ? t.activeIcon : t.icon)
                    .font(.system(size: 17, weight: .light))
                    .frame(height: 20)
                Text(t.title)
                    .font(.system(size: 10, weight: on ? .medium : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if on {
                    ChromeTabGlow().offset(y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(t.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The active tab's underline: a white-to-ice line with a soft glow band behind it.
private struct ChromeTabGlow: View {
    var body: some View {
        ZStack {
            Capsule().fill(Chrome.glow).frame(width: 46, height: 10)
            Capsule().fill(Chrome.fill).frame(width: 30, height: 2.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Money watch (kept from the globe Home): this month's Stripe total went up since ORBIT last looked

enum ShellMoneyWatch {
    private static var checkedAt = Date.distantPast

    @MainActor
    static func check() {
        guard RoseStore.isPaired, Date().timeIntervalSince(checkedAt) > 20 else { return }
        checkedAt = Date()
        Task { @MainActor in
            guard let j = try? await RoseAPI.json("/api/stripe", timeout: 30), (j["ok"] as? Bool) == true,
                  let month = j["month"] as? Double, month.isFinite else { return }
            note(month)
        }
    }

    /// Same bookkeeping as before (the keys stay, so nothing lands twice): the first look only remembers the total,
    /// a new calendar month starts from $0, and new money is logged for Timelapse with a coin and a haptic.
    @MainActor
    private static func note(_ month: Double) {
        ShellHomeData.shared.noteStripe(month)
        let d = UserDefaults.standard
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        let stamp: String = "\(c.year ?? 0)-\(c.month ?? 0)"
        let firstLook: Bool = d.string(forKey: "globeMoneySeenMonth") == nil
        let seen: Double = d.string(forKey: "globeMoneySeenMonth") == stamp ? d.double(forKey: "globeMoneySeen") : 0
        d.set(month, forKey: "globeMoneySeen")
        d.set(stamp, forKey: "globeMoneySeenMonth")
        guard !firstLook else { return }
        let gain: Double = month - seen
        guard gain >= 0.01 else { return }
        TimelapseLog.add(.money, lat: TimelapsePath.home.lat, lon: TimelapsePath.home.lon, label: "Stripe payment", amount: gain)
        SoundFX.shared.play(.coin, volume: 0.8)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
