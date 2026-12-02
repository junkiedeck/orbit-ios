import CoreLocation
import SwiftUI
import UIKit

// MARK: - POWER HOUR: a game-feel calling sprint. It goes after the real bottleneck: 0 calls logged this week,
// goal 20 a day. Pick 15/30/60 minutes, the next business slides in, one giant CALL button, one-tap outcome,
// combo multiplier for dials inside 3 minutes, XP, and a holo burst of crystal shards when someone says YES.
//
// Backend: GET /api/orbit/callqueue (the queue) and POST /api/call (logs the call; unknown businesses are added
// to the pipeline from the "lead" dict). If the queue endpoint isn't live yet, it falls back to the pipeline.

/// Fixed numbers for the sprint (kept outside the main-actor model so any view can read them).
enum PowerHourRules {
    static let goal = 20                          // calls a day
    static let comboWindow: TimeInterval = 180    // next dial within 3 minutes keeps the combo
    static let maxMult = 5
    static let dialXP = 10
    static let bestKey = "powerHourBest"

    /// "1 call", "2 calls": never "1 calls".
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) " + (n == 1 ? one : many) }
}

/// Optional wiring for other features (e.g. the Crew). Called on the main thread with the outcome raw value
/// ("no_answer", "voicemail", "callback", "not_interested", "interested", "yes") after every logged call.
enum PowerHourHooks {
    static var onCallLogged: ((String) -> Void)?
}

enum PowerHourJSON {
    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
}

// MARK: - One business to call

struct PowerHourLead: Identifiable {
    let id = UUID()
    let name, trade, city, phone, owner, why, source, stage: String
    let score: Int
    let lastCall: String?

    init(_ d: [String: Any]) {
        name = PowerHourJSON.str(d["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let t = PowerHourJSON.str(d["trade"])
        trade = t.isEmpty ? PowerHourJSON.str(d["kind"]) : t
        let c = PowerHourJSON.str(d["city"])
        city = c.isEmpty ? PowerHourJSON.str(d["town"]) : c
        phone = PowerHourJSON.str(d["phone"])
        owner = PowerHourJSON.str(d["owner"])
        let w = PowerHourJSON.str(d["why"])
        why = w.isEmpty ? PowerHourJSON.str(d["action"]) : w
        stage = PowerHourJSON.str(d["stage"])
        let src = PowerHourJSON.str(d["source"])
        source = src.isEmpty ? (stage.isEmpty ? "verified" : "pipeline") : src
        // pipeline board rows (the fallback) carry "opportunity", not "score": without it every one showed a made-up 60
        let opp = PowerHourJSON.int(d["opportunity"]) ?? 0
        score = max(0, min(100, PowerHourJSON.int(d["score"]) ?? (opp > 0 ? opp : 60)))
        let lc = PowerHourJSON.str(d["last_call"])
        lastCall = lc.isEmpty ? nil : lc
    }

    var key: String { name.lowercased() }
    var digits: String { phone.filter { "0123456789".contains($0) } }

    var prettyPhone: String {
        var d = digits
        if d.count == 11 && d.hasPrefix("1") { d.removeFirst() }
        guard d.count == 10 else { return phone }
        let a = d.prefix(3)
        let b = d.dropFirst(3).prefix(3)
        let c = d.suffix(4)
        return "(\(a)) \(b)-\(c)"
    }

    var color: Color { score >= 70 ? .orbitHot : score >= 45 ? .orbitWarm : .orbitGood }

    var noSite: Bool {
        let w = why.lowercased()
        return source == "verified" || w.contains("no website") || w.contains("no site")
    }

    var badge: String {
        if source == "pipeline" {
            return stage.isEmpty ? "PIPELINE" : "PIPELINE · " + stage.replacingOccurrences(of: "_", with: " ").uppercased()
        }
        return noSite ? "VERIFIED · NO WEBSITE" : source.uppercased()
    }

    var subtitle: String {
        [trade.capitalized, city].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var lastCallText: String? {
        lastCall.map { "Last call " + $0.replacingOccurrences(of: "_", with: " ") }
    }

    /// One honest line to open with (only real prices).
    var opener: String {
        let who = owner.isEmpty ? "the owner" : owner.capitalized
        if ["contacted", "conversation", "demo", "proposal_sent"].contains(stage) {
            return "Hi, is \(who) around? This is Umpqua Web Works following up about the website for \(name). Do you have a minute?"
        }
        if noSite {
            return "Hi, is \(who) around? I'm with Umpqua Web Works here in Douglas County. I couldn't find a website for \(name), "
                + "and we build them for local businesses starting at $500. Got two minutes?"
        }
        return "Hi, is \(who) around? I'm with Umpqua Web Works here in Douglas County. I was looking at \(name) online "
            + "and I think a better site could bring you more calls. Got two minutes?"
    }
}

// MARK: - Call outcomes (raw values are what /api/call expects)

enum PowerHourOutcome: String, CaseIterable, Identifiable {
    case noAnswer = "no_answer"
    case voicemail
    case callback
    case notInterested = "not_interested"
    case interested
    case yes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .noAnswer: return "No answer"
        case .voicemail: return "Voicemail"
        case .callback: return "Call back"
        case .notInterested: return "Not interested"
        case .interested: return "Interested"
        case .yes: return "Said YES"
        }
    }

    var icon: String {
        switch self {
        case .noAnswer: return "phone.down.fill"
        case .voicemail: return "recordingtape"
        case .callback: return "clock.arrow.circlepath"
        case .notInterested: return "hand.raised.fill"
        case .interested: return "flame.fill"
        case .yes: return "dollarsign.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .noAnswer: return Color.holoIce.opacity(0.75)
        case .voicemail: return .holoBlue
        case .callback: return .orbitWarm
        case .notInterested: return .orbitHot
        case .interested: return .orbitGood
        case .yes: return .holoMagenta
        }
    }

    /// XP before the combo multiplier: a conversation beats a dial, a YES beats everything.
    var xp: Int {
        switch self {
        case .noAnswer: return 5
        case .voicemail: return 10
        case .callback: return 40
        case .notInterested: return 25
        case .interested: return 80
        case .yes: return 1000
        }
    }

    /// Did a real person pick up and talk?
    var talk: Bool {
        switch self {
        case .callback, .notInterested, .interested, .yes: return true
        case .noAnswer, .voicemail: return false
        }
    }

    var cue: SoundFX.Cue {
        switch self {
        case .noAnswer: return .tick
        case .voicemail: return .tap
        case .callback: return .chimeUp
        case .notInterested: return .chimeDown
        case .interested: return .success
        case .yes: return .vault
        }
    }
}

/// A floating "+30 XP" that rises off the clock.
struct PowerHourGain: Identifiable {
    let id = UUID()
    let text: String
    let label: String
    let color: Color
    let born: Date
    let dx: Double
}

/// What Umpqua Web Works sells (the only prices ORBIT ever shows).
struct PowerHourPlan: Identifiable {
    let id: String
    let name: String
    let price: String
    let link: String

    var message: String {
        "Great talking with you! Here's the secure link to start your \(name) with Umpqua Web Works. Questions? Call 541-315-5627."
    }

    static let all: [PowerHourPlan] = [
        PowerHourPlan(id: "onetime", name: "Starter Site", price: "$500 one-time", link: "https://umpquawebworks.com/?buy=onetime"),
        PowerHourPlan(id: "starter", name: "Business Site", price: "$700 + $79/mo", link: "https://umpquawebworks.com/?buy=starter"),
        PowerHourPlan(id: "pro", name: "Pro Site", price: "$1,500 one-time", link: "https://umpquawebworks.com/?buy=pro"),
        PowerHourPlan(id: "gbp", name: "Google Profile Setup", price: "$149", link: "https://umpquawebworks.com/?buy=gbp"),
    ]
}

// MARK: - The sprint itself

@MainActor
final class PowerHourRun: ObservableObject {
    enum Stage { case start, live, done }

    static let home = CLLocationCoordinate2D(latitude: 43.2165, longitude: -123.3417)   // Roseburg

    @Published var stage: Stage = .start
    @Published var minutes = 30
    @Published private(set) var queue: [PowerHourLead] = []
    @Published private(set) var index = 0
    @Published private(set) var loading = false
    @Published private(set) var fetchingMore = false
    @Published private(set) var problem: String?
    @Published private(set) var calledToday = 0
    @Published private(set) var callsWeek = 0
    @Published private(set) var endAt = Date()
    @Published private(set) var awaiting = false      // dialed: waiting for the outcome
    @Published private(set) var howd = false          // back from the Phone app: ask how it went
    @Published private(set) var timeUp = false
    @Published private(set) var dials = 0
    @Published private(set) var talks = 0
    @Published private(set) var yeses = 0
    @Published private(set) var logged = 0
    @Published private(set) var combo = 0
    @Published private(set) var bestCombo = 0
    @Published private(set) var comboAnchor: Date?
    @Published private(set) var xp = 0
    @Published private(set) var best = UserDefaults.standard.integer(forKey: PowerHourRules.bestKey)
    @Published private(set) var newBest = false
    @Published private(set) var pulseAt = Date.distantPast
    @Published private(set) var gains: [PowerHourGain] = []
    @Published private(set) var celebrate: PowerHourLead?
    @Published private(set) var celebrateXP = 0
    @Published private(set) var unsaved: [[String: Any]] = []
    @Published private(set) var toast: String?

    private var toastAt = Date.distantPast
    private var timer: Timer?
    private var awayAt: Date?
    private var lastBeep = -1
    private var didLoad = false
    private let lm = CLLocationManager()

    var current: PowerHourLead? { index < queue.count ? queue[index] : nil }
    var total: TimeInterval { Double(minutes * 60) }
    var mult: Int { min(max(combo, 1), PowerHourRules.maxMult) }
    var heat: Double { min(1, Double(max(0, combo - 1)) / Double(PowerHourRules.maxMult - 1)) }
    var todayTotal: Int { calledToday + logged }
    var noSiteCount: Int { queue.filter { $0.noSite }.count }

    // MARK: queue

    func firstLoad() async {
        guard !didLoad else { return }
        didLoad = true
        await load()
    }

    func load(more: Bool = false) async {
        if more {
            guard !fetchingMore else { return }
            fetchingMore = true
        } else {
            guard !loading else { return }
            loading = true
            problem = nil
        }
        let c = here()
        var j: [String: Any] = [:]
        var failure: String?
        do {
            j = try await RoseAPI.json("/api/orbit/callqueue?lat=\(c.latitude)&lon=\(c.longitude)&n=40", timeout: 45)
        } catch let e {
            failure = (e as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
        }
        if let n = PowerHourJSON.int(j["called_today"]) { calledToday = n }
        if let n = PowerHourJSON.int(j["calls_week"]) { callsWeek = n }
        var raw = j["items"] as? [[String: Any]]
        if raw == nil && failure == nil { raw = await pipelineFallback() }   // queue endpoint not live yet

        var keys = more ? Set(queue.map { $0.key }) : Set<String>()
        var fresh: [PowerHourLead] = []
        let rows: [[String: Any]] = raw ?? []
        for d in rows {
            let l = PowerHourLead(d)
            guard !l.name.isEmpty, !l.digits.isEmpty, !keys.contains(l.key) else { continue }
            keys.insert(l.key)
            fresh.append(l)
        }

        if more {
            queue.append(contentsOf: fresh)
            if let failure {
                flash(failure)
            } else if fresh.isEmpty && index >= queue.count {
                flash("No new businesses to call yet. Scout a town to find more.")
            }
            fetchingMore = false
        } else {
            // offline: keep whoever is left on the list you already have, so a dead signal never blocks dialing
            queue = failure == nil ? fresh : Array(queue.dropFirst(index))
            index = 0
            if let failure {
                problem = failure
            } else if fresh.isEmpty {
                problem = (j["error"] as? String) ?? "No one to call right now. Scout a town to find more businesses with no website."
            }
            loading = false
        }
    }

    /// Before the backend has /api/orbit/callqueue: open pipeline leads with a phone, hot ones first.
    private func pipelineFallback() async -> [[String: Any]] {
        guard let p = try? await RoseAPI.json("/api/pipeline?all=1", timeout: 20) else { return [] }
        var all: [[String: Any]] = p["hot"] as? [[String: Any]] ?? []
        let cols: [[String: Any]] = p["columns"] as? [[String: Any]] ?? []
        for col in cols {
            let leads: [[String: Any]] = col["leads"] as? [[String: Any]] ?? []
            all.append(contentsOf: leads)
        }
        var names = Set<String>()
        var out: [[String: Any]] = []
        for d in all {
            let n = PowerHourJSON.str(d["name"]).lowercased()
            let st = PowerHourJSON.str(d["stage"])
            guard !n.isEmpty, !["won", "lost", "not_fit"].contains(st), !names.contains(n) else { continue }
            names.insert(n)
            var row = d
            row["source"] = "pipeline"
            out.append(row)
        }
        return out
    }

    private func here() -> CLLocationCoordinate2D {
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        if let c = lm.location?.coordinate, CLLocationCoordinate2DIsValid(c) { return c }
        return Self.home
    }

    // MARK: run

    func begin() {
        guard !queue.isEmpty else { return }
        dials = 0
        talks = 0
        yeses = 0
        logged = 0
        combo = 0
        bestCombo = 0
        xp = 0
        comboAnchor = nil
        gains = []
        timeUp = false
        newBest = false
        awaiting = false
        howd = false
        celebrate = nil
        lastBeep = -1
        awayAt = nil
        if index >= queue.count { index = 0 }
        endAt = Date().addingTimeInterval(total)
        OrbitLive.startPowerHour(endsAt: Date().addingTimeInterval(total))
        Haptics.ignite()
        SoundFX.shared.play(.swell, volume: 0.7)
        withAnimation(.easeInOut(duration: 0.5)) { stage = .live }
        halt()
        resume()
    }

    func runItBack() async {
        guard stage == .done else { return }            // a double tap would start two runs
        withAnimation(.easeInOut(duration: 0.4)) { stage = .start }
        await load()
        if !queue.isEmpty && problem == nil { begin() }   // offline: stay on the start screen and say so
    }

    /// The view left the screen: stop the clock timer (the end time is absolute, so nothing is lost).
    func halt() {
        timer?.invalidate()
        timer = nil
    }

    func resume() {
        guard stage == .live, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func dial(open: Bool) {
        guard let l = current, !awaiting else { return }
        let now = Date()
        if let a = comboAnchor, now.timeIntervalSince(a) <= PowerHourRules.comboWindow { combo += 1 } else { combo = 1 }
        bestCombo = max(bestCombo, combo)
        comboAnchor = now
        dials += 1
        pulseAt = now
        award(PowerHourRules.dialXP, combo > 1 ? "COMBO x\(mult)" : "DIAL", .holoLilac)
        awayAt = nil
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
            awaiting = true
            howd = !open
        }
        Haptics.ignite()
        if combo > 1 { SoundFX.shared.play(.tick, volume: 0.8, pitch: min(2, 1 + Float(combo) * 0.1)) }
        if open, let u = URL(string: "tel:" + l.digits) { UIApplication.shared.open(u) }
    }

    /// Busy line or a cancelled prompt: dial the same number again (not a new dial for the combo).
    func redial() {
        guard let l = current, let u = URL(string: "tel:" + l.digits) else { return }
        awayAt = nil
        Haptics.tap()
        UIApplication.shared.open(u)
    }

    func log(_ o: PowerHourOutcome) {
        guard let l = current, awaiting else { return }
        comboAnchor = Date()
        logged += 1
        if o.talk { talks += 1 }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            awaiting = false
            howd = false
        }
        let gained = o.xp * mult
        award(o.xp, o.title.uppercased(), o.color)
        let lead: [String: Any] = ["trade": l.trade, "city": l.city, "phone": l.phone, "owner": l.owner, "why": l.why]
        send(["name": l.name, "outcome": o.rawValue, "note": "Logged from ORBIT Power Hour", "lead": lead])
        PowerHourHooks.onCallLogged?(o.rawValue)
        CrewStats.record(.callLogged(outcome: o.rawValue))
        TimelapseLog.add(o == .yes ? .yes : .call, lat: nil, lon: nil, label: l.name)
        OrbitLive.updatePowerHour(calls: todayTotal, combo: combo, xp: xp, current: l.name)   // today's total vs the daily 20

        switch o {
        case .yes:
            yeses += 1
            celebrateXP = gained
            withAnimation(.easeOut(duration: 0.3)) { celebrate = l }
            OrbitMusic.shared.win()
        case .interested:
            SoundFX.shared.play(.success, volume: 0.8)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            advance()
        default:
            SoundFX.shared.play(o.cue, volume: 0.7)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            advance()
        }
    }

    func closeYes() {
        withAnimation(.easeInOut(duration: 0.35)) { celebrate = nil }
        advance()
    }

    func skip() {
        guard current != nil else { return }
        Haptics.select()
        if awaiting {
            withAnimation(.easeOut(duration: 0.2)) {
                awaiting = false
                howd = false
            }
        }
        advance()
    }

    private func advance() {
        awayAt = nil
        if timeUp {
            finish()
            return
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { index += 1 }
        if queue.count - index <= 5 { Task { await self.load(more: true) } }
    }

    func finish() {
        guard stage == .live else { return }
        halt()
        OrbitLive.endPowerHour()
        awaiting = false
        howd = false
        newBest = xp > best && xp > 0
        if newBest {
            best = xp
            UserDefaults.standard.set(xp, forKey: PowerHourRules.bestKey)
        }
        withAnimation(.easeInOut(duration: 0.6)) { stage = .done }
        SoundFX.shared.play(newBest ? .success : .bell, volume: 0.8)
        if newBest { Haptics.ignite() }
    }

    func retry() {
        let all = unsaved
        unsaved = []
        for b in all { send(b) }
    }

    /// Back from the Phone app after a dial: ask how it went.
    func phase(_ p: ScenePhase) {
        if p == .active {
            if awaiting, !howd, let a = awayAt, Date().timeIntervalSince(a) > 3 {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { howd = true }
                SoundFX.shared.play(.chimeUp, volume: 0.8)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            awayAt = nil
            resume()
            tick()
        } else if awaiting && awayAt == nil {
            awayAt = Date()
        }
    }

    // MARK: internals

    private func award(_ base: Int, _ label: String, _ color: Color) {
        let g = base * mult
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { xp += g }
        gains.append(PowerHourGain(text: "+\(g) XP", label: label, color: color, born: Date(), dx: Double.random(in: -30...30)))
    }

    private func send(_ body: [String: Any]) {
        Task {
            var err: String?
            do {
                let j = try await RoseAPI.json("/api/call", body: body, timeout: 20)
                if (j["ok"] as? Bool) != true { err = (j["error"] as? String) ?? "Rose's PC didn't save it." }
            } catch let e {
                err = (e as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            }
            if let err {
                self.unsaved.append(body)
                self.flash("Call not saved: \(err)")
            }
        }
    }

    private func flash(_ s: String) {
        toastAt = Date()
        withAnimation(.easeOut(duration: 0.25)) { toast = s }
    }

    private func tick() {
        guard stage == .live else { return }
        let now = Date()
        if gains.contains(where: { now.timeIntervalSince($0.born) > 1.6 }) {
            gains.removeAll { now.timeIntervalSince($0.born) > 1.6 }
        }
        if toast != nil, now.timeIntervalSince(toastAt) > 4 {
            withAnimation(.easeOut(duration: 0.25)) { toast = nil }
        }
        if combo > 0, !awaiting, let a = comboAnchor, now.timeIntervalSince(a) > PowerHourRules.comboWindow {
            withAnimation(.easeOut(duration: 0.3)) { combo = 0 }
            SoundFX.shared.play(.chimeDown, volume: 0.4)
        }
        let left = endAt.timeIntervalSince(now)
        if left <= 0 {
            if !timeUp {
                timeUp = true
                SoundFX.shared.play(.bell)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
            if !awaiting && celebrate == nil { finish() }
            return
        }
        let s = Int(left.rounded(.up))
        if s <= 10 && s != lastBeep {
            lastBeep = s
            SoundFX.shared.play(.tick, volume: 0.7, pitch: 1.5)
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
        }
    }
}

// MARK: - The screen (ORBIT HOLO: a still portal stage behind, crystal controls, holo glass cards)

struct PowerHourView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var run = PowerHourRun()
    @StateObject private var lockIn = LockInModel()       // ORBIT 3.0 #21 the Lock-In (kept by Rose's PC)
    @State private var showLockIn = false

    init() {}

    var body: some View {
        ZStack {
            PowerHourBackdrop(pulseAt: run.pulseAt, heat: run.stage == .live ? run.heat : 0.15,
                              paused: run.celebrate != nil)     // the YES burst covers it
                .ignoresSafeArea()

            Group {
                switch run.stage {
                case .start: startScreen
                case .live: liveScreen
                case .done: endScreen
                }
            }
            .transition(.opacity)

            if let t = run.toast, run.stage == .live {
                toastView(t)
            }

            if let l = run.celebrate {
                PowerHourYesBurst(lead: l, xp: run.celebrateXP) { run.closeYes() }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .preferredColorScheme(.dark)
        .task { await run.firstLoad() }
        .task { await lockIn.load() }
        .sheet(isPresented: $showLockIn, onDismiss: { Task { await lockIn.load() } }) {
            LockInSheet(model: lockIn)
        }
        .onAppear { run.resume() }
        .onDisappear {
            run.halt()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, p in run.phase(p) }
        // the clock is running: don't let the screen lock while Ethan reads the opener between calls
        .onChange(of: run.stage) { _, s in
            UIApplication.shared.isIdleTimerDisabled = s == .live
            if s == .done {                                // the calls just logged may have opened the Lock-In
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    await lockIn.load()
                }
            }
        }
    }

    private var closeButton: some View {
        HoloOrbButton(icon: "xmark", tint: .holoLilac, size: 44) { dismiss() }
            .accessibilityLabel("Close Power Hour")
    }

    // MARK: start

    private var startScreen: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack {
                    Spacer()
                    closeButton
                }
                VStack(spacing: 8) {
                    HoloLabel("ORBIT · calling sprint", tint: .holoLilac)
                    Text("POWER HOUR").font(.system(size: 34, weight: .ultraLight)).tracking(10)
                        .foregroundStyle(Holo.title)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("Every dial is XP. Every YES is money.").font(.callout).foregroundStyle(Color.holoIce.opacity(0.68))
                }
                HStack(spacing: 18) {
                    PowerHourGoalRing(done: run.calledToday, goal: PowerHourRules.goal)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(todayLine).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(weekLine).font(.caption)
                            .foregroundStyle(run.callsWeek == 0 ? Color.orbitWarm : Color.holoIce.opacity(0.62))
                        if run.best > 0 {
                            Label("Best run: \(run.best) XP", systemImage: "trophy.fill").font(.caption.weight(.semibold))
                                .foregroundStyle(Color.holoLilac)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .holoGlass(22, tint: .holoViolet)

                LockInCard(model: lockIn) { showLockIn = true }

                durationPicker
                queueStatus

                PowerHourStartButton(minutes: run.minutes, ready: !run.loading && !run.queue.isEmpty) { run.begin() }

                Text("Tap CALL, talk, log it in one tap, and the next one slides in. Dial again within 3 minutes to stack a combo.")
                    .font(.caption).foregroundStyle(Color.holoIce.opacity(0.5)).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
    }

    private var todayLine: String {
        let left = PowerHourRules.goal - run.calledToday
        return left > 0 ? PowerHourRules.count(left, "call", "calls") + " to hit \(PowerHourRules.goal) today"
            : "Goal hit. Every call now is bonus."
    }

    private var weekLine: String {
        run.callsWeek == 0 ? "0 calls logged this week. That ends now."
            : PowerHourRules.count(run.callsWeek, "call", "calls") + " logged this week"
    }

    private var queueDetail: String {
        let first = run.queue.first?.name ?? ""
        let n = run.noSiteCount
        return n > 0 ? "\(n) checked with no website · first up: \(first)" : "First up: \(first)"
    }

    private var durationPicker: some View {
        HStack(spacing: 10) {
            ForEach([15, 30, 60], id: \.self) { m in
                let on = run.minutes == m
                Button {
                    Haptics.select()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { run.minutes = m }
                } label: {
                    VStack(spacing: 0) {
                        Text("\(m)").font(.system(size: 22, weight: on ? .regular : .ultraLight, design: .rounded))
                        Text("MIN").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(2)
                    }
                    .foregroundStyle(on ? Color.white : Color.holoIce.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .powerHourCrystal(RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: on ? .holoViolet : .holoBlue, lit: on)
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("\(m) minutes")
            }
        }
    }

    @ViewBuilder private var queueStatus: some View {
        if run.loading {
            HStack(spacing: 10) {
                ProgressView().tint(Color.holoLilac)
                Text("Lining up businesses to call near you…").font(.footnote).foregroundStyle(Color.holoIce.opacity(0.72))
                Spacer(minLength: 0)
            }
            .padding(14)
            .holoGlass(16)
        } else if let p = run.problem {
            VStack(alignment: .leading, spacing: 10) {
                Label(p, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Color.orbitWarm)
                if !run.queue.isEmpty {
                    Text("You can still call the " + PowerHourRules.count(run.queue.count, "business", "businesses")
                         + " already lined up and retry saving them later.")
                        .font(.caption).foregroundStyle(Color.holoIce.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    Haptics.tap()
                    Task { await run.load() }
                } label: {
                    Label("Try again", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .powerHourCrystal(Capsule(style: .continuous), tint: .orbitWarm)
                }
                .buttonStyle(PressScale())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .holoGlass(16, tint: .orbitWarm)
        } else {
            HStack(spacing: 12) {
                Image(systemName: "person.3.fill").font(.title3).foregroundStyle(Color.holoLilac)
                VStack(alignment: .leading, spacing: 2) {
                    Text(PowerHourRules.count(run.queue.count, "business", "businesses") + " lined up")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text(queueDetail).font(.caption).foregroundStyle(Color.holoIce.opacity(0.62)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .holoGlass(16)
        }
    }

    // MARK: live

    private var liveScreen: some View {
        VStack(spacing: 12) {
            liveTop
            if !run.unsaved.isEmpty {
                Button {
                    Haptics.tap()
                    run.retry()
                } label: {
                    Label("\(run.unsaved.count) not saved yet · tap to retry", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.orbitWarm)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .holoGlass(14, tint: .orbitWarm)
                }
                .buttonStyle(PressScale())
            }
            HStack(alignment: .center, spacing: 0) {
                PowerHourStat(value: "\(run.todayTotal)", label: "TODAY / \(PowerHourRules.goal)",
                              color: run.todayTotal >= PowerHourRules.goal ? Color.holoMagenta : Color.orbitGood)
                Spacer(minLength: 0)
                PowerHourClock(endAt: run.endAt, total: run.total, dials: run.dials, timeUp: run.timeUp,
                               pulseAt: run.pulseAt, tint: PowerHourPaint.tint(run.heat))
                    .frame(width: 156, height: 156)
                    .overlay { PowerHourGains(gains: run.gains) }
                Spacer(minLength: 0)
                PowerHourStat(value: "\(run.talks)", label: "TALKS", color: .holoBlue)
            }
            ZStack {
                if let l = run.current {
                    PowerHourLeadCard(lead: l, place: run.index + 1, total: run.queue.count, compact: run.awaiting)
                        .id(l.id)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))
                } else {
                    emptyCard
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            actionArea
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var liveTop: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                run.finish()
            } label: {
                Text("END").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2.4)
                    .foregroundStyle(Color.holoIce)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .powerHourCrystal(Capsule(style: .continuous), tint: .holoBlue, lit: false)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("End the Power Hour")
            Spacer(minLength: 0)
            PowerHourComboChip(combo: run.combo, anchor: run.comboAnchor, paused: run.awaiting)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text("\(run.xp)").font(.system(size: 18, weight: .light, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text("XP").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.5)
            }
            .foregroundStyle(Color.holoIce)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .holoGlass(16, tint: .holoViolet)
        }
    }

    @ViewBuilder private var actionArea: some View {
        if let l = run.current {
            if run.awaiting {
                PowerHourOutcomePanel(howd: run.howd, timeUp: run.timeUp,
                                      pick: { run.log($0) }, redial: { run.redial() }, skip: { run.skip() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                VStack(spacing: 10) {
                    PowerHourCallButton(phone: l.prettyPhone, enabled: !l.digits.isEmpty) { run.dial(open: true) }
                    HStack {
                        Button {
                            run.skip()
                        } label: {
                            Label("Skip", systemImage: "forward.fill").font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.holoIce.opacity(0.72))
                                .padding(.vertical, 10).padding(.trailing, 16)
                                .contentShape(Rectangle())
                        }
                        Spacer()
                        Button {
                            run.dial(open: false)
                        } label: {
                            Text("Dialed from another phone").font(.caption.weight(.semibold))
                                .foregroundStyle(Color.holoIce.opacity(0.6))
                                .padding(.vertical, 10).padding(.leading, 16)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            if run.fetchingMore {
                ProgressView().tint(Color.holoLilac)
                Text("Finding more businesses to call…").font(.subheadline).foregroundStyle(Color.holoIce.opacity(0.8))
            } else {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 40, weight: .light))
                    .foregroundStyle(LinearGradient(colors: [Color.white, Color.orbitGood], startPoint: .top, endPoint: .bottom))
                Text("You called through the whole list.").font(.headline).foregroundStyle(.white)
                Text("Scout another town for fresh businesses with no website, or finish strong.")
                    .font(.footnote).foregroundStyle(Color.holoIce.opacity(0.65)).multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        Task { await run.load(more: true) }
                    } label: {
                        Text("Look for more").font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoIce)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .powerHourCrystal(Capsule(style: .continuous), tint: .holoBlue, lit: false)
                    }
                    Button {
                        Haptics.tap()
                        run.finish()
                    } label: {
                        Text("Finish").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 22).padding(.vertical, 12)
                            .powerHourCrystal(Capsule(style: .continuous), tint: .holoViolet)
                    }
                }
                .buttonStyle(PressScale())
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .holoGlass(26)
    }

    private func toastView(_ t: String) -> some View {
        VStack {
            Label(t, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .holoGlass(16, tint: .orbitWarm)
                .padding(.horizontal, 20)
            Spacer()
        }
        .padding(.top, 54)
        .transition(.move(edge: .top).combined(with: .opacity))
        .allowsHitTesting(false)
        .zIndex(5)
    }

    // MARK: end

    private var endScreen: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Spacer()
                    closeButton
                }
                Text(endTitle).font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(6)
                    .foregroundStyle(Color.holoLilac)
                if run.newBest {
                    HStack(spacing: 8) {
                        Image(systemName: "trophy.fill").font(.system(size: 13, weight: .semibold))
                        Text("NEW PERSONAL BEST").font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(2)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .powerHourCrystal(Capsule(style: .continuous), tint: .holoMagenta)
                }
                VStack(spacing: 2) {
                    PowerHourCountUp(value: run.xp)
                    HoloLabel("XP earned", tint: .holoIce)
                }
                Text(endLine).font(.callout).foregroundStyle(Color.holoIce.opacity(0.82)).multilineTextAlignment(.center)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    endTile("DIALS", "\(run.dials)", .holoBlue)
                    endTile("CONVERSATIONS", "\(run.talks)", .orbitGood)
                    endTile("SAID YES", "\(run.yeses)", .holoMagenta)
                    endTile("BEST COMBO", "\(run.bestCombo)", .orbitWarm)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HoloLabel("Today", tint: .holoIce)
                        Spacer()
                        Text("\(run.todayTotal) of \(PowerHourRules.goal) calls").font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    ProgressView(value: Double(min(run.todayTotal, PowerHourRules.goal)), total: Double(PowerHourRules.goal))
                        .tint(run.todayTotal >= PowerHourRules.goal ? Color.holoMagenta : Color.orbitGood)
                    if run.best > 0 {
                        Text("Personal best: \(run.best) XP").font(.caption).foregroundStyle(Color.holoLilac)
                    }
                    if let s = lockIn.status, s.deal.on {          // #21: what today's calls did to the Lock-In
                        Label(s.say, systemImage: s.locked ? "lock.fill" : "lock.open.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(s.locked ? Color.orbitWarm : Color.orbitGood)
                    }
                }
                .padding(14)
                .holoGlass(18)

                if !run.unsaved.isEmpty {
                    Button {
                        Haptics.tap()
                        run.retry()
                    } label: {
                        Label(PowerHourRules.count(run.unsaved.count, "call", "calls") + " not saved to the pipeline · Retry",
                              systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Color.orbitWarm)
                            .padding(12)
                            .frame(maxWidth: .infinity)
                            .holoGlass(16, tint: .orbitWarm)
                    }
                    .buttonStyle(PressScale())
                }

                Button {
                    Haptics.ignite()
                    Task { await run.runItBack() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.counterclockwise")
                        Text("RUN IT BACK").tracking(5)
                    }
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 70)
                    .powerHourCrystal(Capsule(style: .continuous), tint: .holoViolet)
                }
                .buttonStyle(PressScale())
                .disabled(run.loading)

                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoIce.opacity(0.72))
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
    }

    private var endTitle: String { run.timeUp ? "TIME" : "POWER HOUR DONE" }

    private var endLine: String {
        if run.yeses > 0 { return "\(run.yeses) said YES. Send the pay link and get paid." }
        if run.talks > 0 {
            return PowerHourRules.count(run.talks, "real conversation", "real conversations") + ". That's how clients start."
        }
        if run.dials > 0 { return PowerHourRules.count(run.dials, "dial", "dials") + ". Volume wins. Run it back." }
        return "No dials this round. The next one counts."
    }

    private func endTile(_ label: String, _ value: String, _ c: Color) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 30, weight: .light, design: .rounded).monospacedDigit())
                .foregroundStyle(c)
            Text(label).font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.6)
                .foregroundStyle(Color.holoIce.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .holoGlass(18, tint: c)
    }
}

/// Drop-in button for any screen: opens Power Hour full screen.
struct PowerHourLauncher: View {
    @State private var open = false

    init() {}

    var body: some View {
        Button {
            Haptics.ignite()
            open = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                Text("POWER HOUR").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(3)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .powerHourCrystal(Capsule(style: .continuous), tint: .holoViolet)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Start a Power Hour calling sprint")
        .fullScreenCover(isPresented: $open) { PowerHourView() }
    }
}

// MARK: - Pieces

/// The holo stage rendered once (a portal: ring tunnel and light beam), an aura that warms from electric blue to
/// magenta as the combo heats up, and shock rings out of the clock on every dial. Nothing here draws per frame.
struct PowerHourBackdrop: View {
    let pulseAt: Date
    let heat: Double
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint: Color = PowerHourPaint.tint(heat)
        let aura = RadialGradient(colors: [tint.opacity(0.2 + 0.22 * heat), tint.opacity(0.05), tint.opacity(0.0)],
                                  center: UnitPoint(x: 0.5, y: 0.27), startRadius: 0, endRadius: 460)
        let fresh: Bool = Date().timeIntervalSince(pulseAt) < 1.0
        ZStack {
            HoloStage(hero: .portal, tint: .holoViolet, still: true, camera: .low)
            aura
            if fresh && !reduceMotion {
                PowerHourShock(tint: tint).id(pulseAt)        // a fresh set of rings for every dial
            }
        }
        .background(Color.holoVoid)
        .allowsHitTesting(false)
    }
}

/// Three rings that burst out of the clock once (an eased scale and fade, started on appear).
private struct PowerHourShock: View {
    let tint: Color
    @State private var out = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                ForEach(0..<3, id: \.self) { k in
                    let grow: CGFloat = 7.6 - CGFloat(k) * 1.2
                    Circle()
                        .stroke(tint.opacity(0.6), lineWidth: 1.5)
                        .frame(width: 140, height: 140)
                        .scaleEffect(out ? grow : 1)
                        .opacity(out ? 0 : 0.9)
                }
            }
            .position(x: g.size.width / 2, y: g.size.height * 0.27)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.4)) { out = true }
        }
    }
}

enum PowerHourPaint {
    static func rnd(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return x - floor(x)
    }

    /// Electric blue (cold) to magenta (on fire).
    static func tint(_ heat: Double) -> Color {
        let k: Double = max(0, min(1, heat))
        let r: Double = 0.30 + 0.58 * k
        let g: Double = 0.52 - 0.14 * k
        return Color(red: r, green: g, blue: 1.0)
    }

    /// The YES explosion: a flash, turning light rays, shock waves, flipping crystal shards and gold coins,
    /// then a short rain of them (the view fades it out and stops drawing after a few seconds).
    static func burst(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 0, h > 0 else { return }
        let cx = w / 2
        let cy = h * 0.34
        let reach = max(w, h)
        let shards: [Color] = [Color.roseGold, Color.holoIce, Color.holoLilac, Color.holoViolet, Color.holoMagenta]
        ctx.blendMode = .plusLighter

        if t < 0.5 {
            let a = 1 - t / 0.5
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(Color.holoLilac.opacity(0.35 * a)))
        }

        var rays = Path()
        let n = 14
        for i in 0..<n {
            let a0 = Double(i) / Double(n) * 2 * Double.pi + t * 0.25
            let a1 = a0 + 0.09
            rays.move(to: CGPoint(x: cx, y: cy))
            rays.addLine(to: CGPoint(x: cx + cos(a0) * reach, y: cy + sin(a0) * reach))
            rays.addLine(to: CGPoint(x: cx + cos(a1) * reach, y: cy + sin(a1) * reach))
            rays.closeSubpath()
        }
        let rayAlpha = min(1, t / 0.6) * 0.2
        ctx.fill(rays, with: .radialGradient(Gradient(colors: [Color.holoViolet.opacity(rayAlpha), .clear]),
                                             center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: reach * 0.7))

        for k in 0..<3 {
            let s = t - Double(k) * 0.15
            guard s > 0, s < 1.3 else { continue }
            let r = 30 + s * 520
            let ring = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            ctx.stroke(ring, with: .color(Color.holoIce.opacity((1 - s / 1.3) * 0.7)), lineWidth: 3 - Double(k))
        }

        let drag = 1.6
        let travel = (1 - exp(-drag * t)) / drag
        let fall = 160 * t * t
        for i in 0..<140 {
            let life = 2.2 + rnd(i, 3) * 1.4
            guard t < life else { continue }
            let a = rnd(i, 1) * 2 * Double.pi
            let v = 280 + rnd(i, 2) * 760
            let x = cx + cos(a) * v * travel
            let y = cy + sin(a) * v * travel + fall
            let spin = t * (4 + rnd(i, 4) * 8) + rnd(i, 5) * 6
            var p = ctx
            p.opacity = 1 - t / life
            p.translateBy(x: x, y: y)
            let color = shards[i % shards.count]
            if i % 3 == 0 {
                let sz = 7 + rnd(i, 6) * 7
                p.scaleBy(x: CGFloat(max(0.15, abs(cos(spin)))), y: 1)
                p.fill(Path(ellipseIn: CGRect(x: -sz, y: -sz, width: sz * 2, height: sz * 2)), with: .color(color))
                let inner = sz * 0.65
                p.stroke(Path(ellipseIn: CGRect(x: -inner, y: -inner, width: inner * 2, height: inner * 2)),
                         with: .color(Color.white.opacity(0.6)), lineWidth: 1)
            } else {
                p.rotate(by: .radians(spin))
                let lw = 3 + rnd(i, 7) * 4
                p.fill(Path(CGRect(x: -lw, y: -lw * 0.4, width: lw * 2, height: lw * 0.8)), with: .color(color))
            }
        }

        for i in 0..<70 {
            let start = 0.4 + rnd(i, 9) * 2.0
            guard t > start else { continue }
            let period = 2.6 + rnd(i, 8) * 1.6
            let local = (t - start).truncatingRemainder(dividingBy: period) / period
            let x = rnd(i, 10) * w + sin(t * 1.3 + Double(i)) * 14
            let y = -30 + local * (h + 60)
            let sz = 4 + rnd(i, 11) * 6
            var p = ctx
            p.opacity = 0.85
            p.translateBy(x: x, y: y)
            p.scaleBy(x: CGFloat(max(0.15, abs(cos(t * 5 + Double(i))))), y: 1)
            p.fill(Path(ellipseIn: CGRect(x: -sz, y: -sz, width: sz * 2, height: sz * 2)), with: .color(shards[(i + 1) % shards.count]))
        }
    }
}

/// The big countdown ring: ticks light up with the time left, and it kicks on every dial. A seconds readout only
/// needs four updates a second (a periodic timeline, not a per-frame one), and the kick is a spring.
struct PowerHourClock: View {
    let endAt: Date
    let total: Double
    let dials: Int
    let timeUp: Bool
    let pulseAt: Date
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var kick = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { tl in
            let left: Double = max(0, endAt.timeIntervalSince(tl.date))
            let frac: Double = total > 0 ? min(1, left / total) : 0
            let urgent: Bool = left <= 10 && !timeUp
            let ring: Color = urgent ? Color.orbitHot : tint
            let readout: String = timeUp ? "TIME" : Self.clock(left)
            let halo = RadialGradient(colors: [ring.opacity(0.3), ring.opacity(0.0)], center: .center,
                                      startRadius: 40, endRadius: 96)
            let arc = AngularGradient(colors: [ring.opacity(0.25), ring], center: .center)
            ZStack {
                Circle().fill(halo).frame(width: 192, height: 192)
                Circle().fill(Holo.orbFill(ring)).padding(24)
                PowerHourTicks(frac: frac, tint: ring)
                Circle().stroke(Color.holoIce.opacity(0.08), lineWidth: 11)
                    .padding(17)
                Circle().trim(from: 0, to: frac)
                    .stroke(arc, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(17)
                Circle().strokeBorder(Holo.rim, lineWidth: 0.8).padding(24)
                VStack(spacing: 2) {
                    Text(readout)
                        .font(.system(size: 38, weight: .ultraLight, design: .rounded).monospacedDigit())
                        .foregroundStyle(urgent ? Color.orbitHot : Color.white)
                    Text(dials == 1 ? "1 CALL" : "\(dials) CALLS").font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .tracking(2)
                        .foregroundStyle(ring)
                }
            }
        }
        .scaleEffect(kick ? 1.07 : 1)
        .onChange(of: pulseAt) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.spring(response: 0.16, dampingFraction: 0.5)) { kick = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 160_000_000)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { kick = false }
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func clock(_ s: Double) -> String {
        let n = max(0, Int(s.rounded(.up)))
        let sec = n % 60
        return "\(n / 60):" + (sec < 10 ? "0" : "") + "\(sec)"
    }
}

struct PowerHourTicks: View {
    let frac: Double
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let w = Double(size.width)
            let h = Double(size.height)
            let cx = w / 2
            let cy = h / 2
            let r = min(w, h) / 2
            for i in 0..<60 {
                let a = Double(i) / 60 * 2 * Double.pi - Double.pi / 2
                let major = i % 5 == 0
                let inner = r - (major ? 9.0 : 5.0)
                var p = Path()
                p.move(to: CGPoint(x: cx + cos(a) * inner, y: cy + sin(a) * inner))
                p.addLine(to: CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r))
                let lit = Double(i) / 60 < frac
                let c = lit ? tint.opacity(major ? 1 : 0.7) : Color.holoIce.opacity(0.14)
                ctx.stroke(p, with: .color(c), lineWidth: major ? 2 : 1)
            }
        }
    }
}

struct PowerHourStat: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 26, weight: .light, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label).font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1.4)
                .foregroundStyle(Color.holoIce.opacity(0.58))
        }
        .frame(width: 80)
    }
}

struct PowerHourGoalRing: View {
    let done: Int
    let goal: Int

    var body: some View {
        let frac: Double = goal > 0 ? min(1, Double(done) / Double(goal)) : 0
        let c: Color = done >= goal ? Color.holoMagenta : Color.orbitGood
        let halo = RadialGradient(colors: [c.opacity(0.28), c.opacity(0.0)], center: .center, startRadius: 30, endRadius: 64)
        let arc = AngularGradient(colors: [c.opacity(0.4), c], center: .center)
        ZStack {
            Circle().fill(halo).frame(width: 128, height: 128)
            Circle().fill(Holo.orbFill(c)).padding(8)
            Circle().stroke(Color.holoIce.opacity(0.1), lineWidth: 8)
            Circle().trim(from: 0, to: frac)
                .stroke(arc, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().strokeBorder(Holo.rim, lineWidth: 0.7).padding(-5)
            VStack(spacing: 0) {
                Text("\(done)").font(.system(size: 30, weight: .light, design: .rounded)).foregroundStyle(.white)
                Text("OF \(goal) TODAY").font(.system(size: 7.5, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(Color.holoIce.opacity(0.65))
            }
        }
        .frame(width: 100, height: 100)
    }
}

/// Combo multiplier with a bar that drains over the 3-minute window (frozen while you're on a call).
struct PowerHourComboChip: View {
    let combo: Int
    let anchor: Date?
    let paused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { tl in
            let window = PowerHourRules.comboWindow
            let left = paused ? window : max(0, window - tl.date.timeIntervalSince(anchor ?? .distantPast))
            let frac = combo > 0 ? left / window : 0
            let live = combo >= 2
            let m = min(max(combo, 1), PowerHourRules.maxMult)
            let title = "COMBO x\(m)"
            let c: Color = live ? Color.orbitWarm : Color.holoBlue
            HStack(spacing: 8) {
                Image(systemName: "flame.fill").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(live ? Color.orbitWarm : Color.holoIce.opacity(0.4))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.5)
                        .foregroundStyle(live ? Color.white : Color.holoIce.opacity(0.55))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.holoIce.opacity(0.12)).frame(width: 64, height: 3)
                        Capsule().fill(c).frame(width: 64 * frac, height: 3)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .holoGlass(16, tint: c)
        }
    }
}

/// "+30 XP" bursts that float up off the clock and fade (each one a few eased animations, no timeline).
struct PowerHourGains: View {
    let gains: [PowerHourGain]

    var body: some View {
        ZStack {
            ForEach(gains) { g in
                PowerHourGainFloat(gain: g)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct PowerHourGainFloat: View {
    let gain: PowerHourGain
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popped = false
    @State private var risen = false
    @State private var faded = false

    var body: some View {
        VStack(spacing: 0) {
            Text(gain.text).font(.system(size: 24, weight: .light, design: .rounded))
            Text(gain.label).font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(2).opacity(0.85)
        }
        .foregroundStyle(gain.color)
        .scaleEffect(popped ? 1 : 0.7)
        .offset(x: gain.dx, y: risen ? -110 : -40)
        .opacity(faded ? 0 : 1)
        .onAppear {
            if reduceMotion {
                popped = true
                withAnimation(.easeIn(duration: 1.3)) { faded = true }
                return
            }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) { popped = true }
            withAnimation(.linear(duration: 1.3)) { risen = true }
            withAnimation(.easeIn(duration: 1.3)) { faded = true }
        }
    }
}

struct PowerHourLeadCard: View {
    let lead: PowerHourLead
    let place: Int
    let total: Int
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(lead.badge).font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(lead.color)
                    .lineLimit(1)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .powerHourCrystal(Capsule(style: .continuous), tint: lead.color, lit: false)
                Spacer(minLength: 0)
                Text("\(place) OF \(total)").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(Color.holoIce.opacity(0.55))
            }
            HStack(alignment: .top, spacing: 14) {
                ScoreRing(score: lead.score, color: lead.color)
                VStack(alignment: .leading, spacing: 5) {
                    Text(lead.name).font(.system(size: 24, weight: .light)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    if !lead.subtitle.isEmpty {
                        Text(lead.subtitle).font(.subheadline).foregroundStyle(Color.holoIce.opacity(0.65)).lineLimit(1)
                    }
                    if !lead.owner.isEmpty {
                        Label("Ask for \(lead.owner.capitalized)", systemImage: "person.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.holoLilac).lineLimit(1)
                    }
                }
            }
            if !compact && !lead.why.isEmpty {
                Label(lead.why, systemImage: "sparkle").font(.footnote).foregroundStyle(Color.holoIce.opacity(0.85)).lineLimit(2)
            }
            if let lc = lead.lastCallText {
                Label(lc, systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(Color.orbitWarm).lineLimit(1)
            }
            if !compact {
                VStack(alignment: .leading, spacing: 4) {
                    HoloLabel("Say this", tint: .holoLilac)
                    Text(lead.opener).font(.footnote).italic().foregroundStyle(Color.holoIce.opacity(0.82)).lineLimit(4)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.holoVoid.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.holoLilac.opacity(0.22), lineWidth: 0.6))
            }
        }
        .padding(16)
        .holoGlass(26, tint: lead.color)
    }
}

/// The giant CALL button: a crystal capsule with a mint phone orb, breathing through a neon rim's opacity
/// (a repeat-forever animation instead of a 30 fps timeline re-blurring a big shadow for an hour).
struct PowerHourCallButton: View {
    let phone: String
    let enabled: Bool
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        Button {
            action()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Holo.orbFill(.orbitGood, active: true))
                    Circle().strokeBorder(Holo.rim, lineWidth: 1)
                    Circle()
                        .trim(from: 0.58, to: 0.86)
                        .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                        .padding(5)
                    Image(systemName: "phone.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 1) {
                    Text("CALL").font(.system(size: 28, weight: .light)).tracking(8).foregroundStyle(Holo.title)
                    Text(phone).font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.holoIce.opacity(0.75))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right.2").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.holoLilac.opacity(0.75))
            }
            .padding(.leading, 14).padding(.trailing, 24)
            .frame(maxWidth: .infinity)
            .frame(height: 86)
            .powerHourCrystal(Capsule(style: .continuous), tint: .holoViolet)
            .background {
                Capsule(style: .continuous)
                    .stroke(Color.orbitGood.opacity(0.35), lineWidth: 10)
                    .padding(-5)
                    .opacity(breathe ? 1 : 0.25)
            }
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel("Call \(phone)")
        .onAppear {
            guard !reduceMotion else {
                breathe = true
                return
            }
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

/// One tap to log how it went. Lights up magenta when you come back from the Phone app.
struct PowerHourOutcomePanel: View {
    let howd: Bool
    let timeUp: Bool
    var pick: (PowerHourOutcome) -> Void
    var redial: () -> Void
    var skip: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                PowerHourPanelTitle(howd: howd, timeUp: timeUp)
                Spacer(minLength: 0)
                Button {
                    redial()
                } label: {
                    Label("Redial", systemImage: "phone.arrow.up.right").font(.caption.weight(.semibold))
                        .foregroundStyle(Color.orbitGood)
                        .padding(.vertical, 10).padding(.horizontal, 4)      // a real target mid-call
                        .contentShape(Rectangle())
                }
                Button {
                    skip()
                } label: {
                    Text("Skip").font(.caption.weight(.semibold)).foregroundStyle(Color.holoIce.opacity(0.65))
                        .padding(.vertical, 10).padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
            }
            HStack(spacing: 8) {
                outcome(.noAnswer)
                outcome(.voicemail)
                outcome(.notInterested)
            }
            HStack(spacing: 8) {
                outcome(.callback)
                outcome(.interested)
            }
            Button {
                pick(.yes)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: PowerHourOutcome.yes.icon).font(.system(size: 22, weight: .semibold))
                    Text("SAID YES").font(.system(size: 20, weight: .light)).tracking(5)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .powerHourCrystal(RoundedRectangle(cornerRadius: 18, style: .continuous), tint: .holoMagenta)
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("They said yes")
        }
        .padding(14)
        .holoGlass(24, tint: howd ? Color.holoMagenta : Color.holoBlue)
        .scaleEffect(howd ? 1.02 : 1)
    }

    private func outcome(_ o: PowerHourOutcome) -> some View {
        Button {
            pick(o)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: o.icon).font(.system(size: 18, weight: .semibold))
                Text(o.title).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(o.color)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .powerHourCrystal(RoundedRectangle(cornerRadius: 16, style: .continuous), tint: o.color, lit: false)
        }
        .buttonStyle(PressScale())
    }
}

/// The outcome panel's title: a quiet mono label, or "HOW'D IT GO?" breathing in holo light once you're back.
private struct PowerHourPanelTitle: View {
    let howd: Bool
    let timeUp: Bool

    var body: some View {
        let title: String = howd ? "HOW'D IT GO?" : (timeUp ? "LAST ONE: LOG IT" : "LOG THE OUTCOME")
        if howd {
            PowerHourBreathingText(text: title)
        } else {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2.4)
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(Color.holoIce.opacity(0.65))
        }
    }
}

/// A title whose light breathes (a repeat-forever opacity; it only exists while the panel asks how it went).
private struct PowerHourBreathingText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Text(text)
            .font(.system(size: 18, weight: .light)).tracking(3)
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac, Color.holoMagenta],
                                            startPoint: .top, endPoint: .bottom))
            .opacity(dim ? 0.55 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.63).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

/// A big crystal START orb in a breathing halo, rings rippling out of it (repeat-forever transforms, no timeline).
struct PowerHourStartButton: View {
    let minutes: Int
    let ready: Bool
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        Button {
            action()
        } label: {
            let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.55), Color.holoBlue.opacity(0.18), Color.holoBlue.opacity(0.0)],
                                      center: .center, startRadius: 60, endRadius: 125)
            let core = RadialGradient(colors: [Color.holoLilac.opacity(0.95), Color.holoViolet.opacity(0.75), Color.holoNight.opacity(0.95)],
                                      center: UnitPoint(x: 0.5, y: 0.34), startRadius: 4, endRadius: 100)
            ZStack {
                Circle().fill(halo).frame(width: 250, height: 250)
                    .opacity(breathe ? 1 : 0.55)
                ForEach(0..<3, id: \.self) { i in
                    PowerHourRipple(delay: Double(i) * 0.66, run: !reduceMotion)
                }
                Circle().fill(core).frame(width: 170, height: 170)
                Circle().strokeBorder(Holo.rim, lineWidth: 1.5).frame(width: 170, height: 170)
                Circle()
                    .trim(from: 0.58, to: 0.86)
                    .stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 150, height: 150)
                VStack(spacing: 2) {
                    Text("START").font(.system(size: 30, weight: .light)).tracking(8)
                    Text("\(minutes) MIN").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2)
                        .opacity(0.75)
                }
                .foregroundStyle(.white)
            }
            .frame(width: 250, height: 250)
        }
        .buttonStyle(PressScale())
        .disabled(!ready)
        .opacity(ready ? 1 : 0.4)
        .accessibilityLabel("Start a \(minutes) minute Power Hour")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

/// One ring rippling out of the START orb (scaled, so only a transform animates).
private struct PowerHourRipple: View {
    let delay: Double
    let run: Bool
    @State private var out = false

    var body: some View {
        Circle().stroke(Color.holoLilac.opacity(0.6), lineWidth: 1.2)
            .frame(width: 170, height: 170)
            .scaleEffect(out ? 1.47 : 1)
            .opacity(out ? 0 : 0.9)
            .onAppear {
                guard run else { return }
                withAnimation(.easeOut(duration: 2.0).repeatForever(autoreverses: false).delay(delay)) { out = true }
            }
    }
}

struct PowerHourCountUp: View {
    let value: Int
    @State private var born = Date()
    @State private var settled = false

    var body: some View {
        // counts up for 1.4 s, then stops redrawing (it used to re-render a 64 pt glowing number every frame forever)
        TimelineView(.animation(minimumInterval: nil, paused: settled)) { tl in
            let k = settled ? 1 : min(1, max(0, tl.date.timeIntervalSince(born) / 1.4))
            let e = 1 - pow(1 - k, 3)
            Text("\(Int(Double(value) * e))")
                .font(.system(size: 64, weight: .ultraLight, design: .rounded).monospacedDigit())
                .foregroundStyle(Holo.title)
        }
        .onAppear {
            born = Date()
            settled = false
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            settled = true
        }
    }
}

/// Full-screen holo celebration when someone says YES, with the pay links ready to text them.
struct PowerHourYesBurst: View {
    let lead: PowerHourLead
    let xp: Int
    var onDone: () -> Void
    @State private var born = Date()
    @State private var pop = false
    @State private var rainFade = false     // the shard rain fades after its first few seconds...
    @State private var rainStop = false     // ...then the canvas stops drawing (it used to run until you moved on)

    var body: some View {
        ZStack {
            Color.holoVoid.opacity(0.82).ignoresSafeArea()
            TimelineView(.animation(minimumInterval: nil, paused: rainStop)) { tl in
                let t = max(0, tl.date.timeIntervalSince(born))
                Canvas { ctx, size in
                    PowerHourPaint.burst(&ctx, size: size, t: t)
                }
            }
            .opacity(rainFade ? 0 : 1)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 12) {
                Spacer(minLength: 20)
                Text("THEY SAID").font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(8)
                    .foregroundStyle(Color.holoLilac)
                Text("YES")
                    .font(.system(size: 110, weight: .thin, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color.white, Color.holoLilac, Color.holoMagenta],
                                                    startPoint: .top, endPoint: .bottom))
                    .scaleEffect(pop ? 1 : 0.3)
                    .opacity(pop ? 1 : 0)
                Text(lead.name).font(.title3.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                Text("+\(xp) XP").font(.system(size: 22, weight: .light, design: .rounded)).foregroundStyle(Color.holoIce)
                Spacer(minLength: 10)
                VStack(alignment: .leading, spacing: 8) {
                    HoloLabel("Close it now · text them the pay link", tint: .holoLilac)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(PowerHourPlan.all) { p in
                            if let u = URL(string: p.link) {
                                ShareLink(item: u, message: Text(p.message)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                            .lineLimit(1).minimumScaleFactor(0.75)      // "Google Profile Setup" fits
                                        Text(p.price).font(.caption.weight(.bold)).foregroundStyle(Color.roseGold)   // money: gold
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .holoGlass(14, tint: .holoViolet)
                                }
                            }
                        }
                    }
                }
                Button {
                    Haptics.tap()
                    onDone()
                } label: {
                    Text("NEXT CALL").font(.system(size: 18, weight: .light)).tracking(5).foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .powerHourCrystal(Capsule(style: .continuous), tint: .holoViolet)
                }
                .buttonStyle(PressScale())
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .onAppear {
            born = Date()
            withAnimation(.spring(response: 0.55, dampingFraction: 0.5)) { pop = true }
            Haptics.ignite()
            SoundFX.shared.play(.vault)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 550_000_000)
                SoundFX.shared.play(.coin)
                try? await Task.sleep(nanoseconds: 750_000_000)
                SoundFX.shared.play(.coin, volume: 0.7, pitch: 1.2)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_600_000_000)
                withAnimation(.easeOut(duration: 0.9)) { rainFade = true }
                try? await Task.sleep(nanoseconds: 950_000_000)
                rainStop = true
            }
        }
    }
}

/// Power Hour's crystal surface: a glass body lit from inside, a specular sheen and the bright holo rim
/// (no shadow: these sit over a screen that animates).
private struct PowerHourCrystal<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color = .holoViolet
    var lit = true

    func body(content: Content) -> some View {
        let top: Color = tint.opacity(lit ? 0.62 : 0.16)
        let low: Color = Color.holoNight.opacity(lit ? 0.9 : 0.62)
        let fill = LinearGradient(colors: [top, low], startPoint: .top, endPoint: .bottom)
        let sheen = LinearGradient(colors: [Color.white.opacity(lit ? 0.22 : 0.1), Color.white.opacity(0.0)],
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
    func powerHourCrystal<S: InsettableShape>(_ shape: S, tint: Color = .holoViolet, lit: Bool = true) -> some View {
        modifier(PowerHourCrystal(shape: shape, tint: tint, lit: lit))
    }
}
