import AVFoundation
import Charts
import SwiftUI
import UIKit

// MARK: - Money Cockpit (2026-11-24): this month's revenue against the $1,400 goal, the last 30 days, MRR toward
// $500, the pipeline's deals, and "Future You" (what closing N Business Sites a month adds up to).
// Numbers come from Rose's PC: /api/stripe (read-only, in dollars; the Stripe key never leaves the PC) and the
// /api/pipeline counts. When this month's revenue is higher than the last time you looked, the won-deal moment plays.

/// Umpqua Web Works' goals and real prices (Business Site $700 setup + $79/mo, Starter Site $500).
enum MoneyPlan {
    static let monthGoal: Double = 1_400
    static let mrrGoal: Double = 500
    static let clientGoal = 3
    static let businessSetup: Double = 700
    static let businessMonthly: Double = 79
    static let starter: Double = 500
    static let seenKey = "moneyLastSeen"
    static let seenMonthKey = "moneyLastSeenMonth"

    /// Revenue in month `m` (1 = the next month) if `n` Business Sites close every month: their setups, plus
    /// $79/mo from every client signed in an earlier month (billing starts the month after signing).
    static func monthRevenue(_ n: Int, _ m: Int) -> Double {
        Double(n) * businessSetup + Double(n * max(0, m - 1)) * businessMonthly
    }

    static func cumulative(_ n: Int, through m: Int) -> Double {
        var total: Double = 0
        for k in 0..<max(0, m) { total += monthRevenue(n, k + 1) }
        return total
    }

    /// Months of closing `n` a month before the subscriptions alone pass the $500 MRR goal.
    static func monthsToMRRGoal(_ n: Int) -> Int {
        guard n > 0 else { return 0 }
        return Int((mrrGoal / (businessMonthly * Double(n))).rounded(.up))
    }

    /// Days left in this month, today included.
    static func daysLeftInMonth(_ now: Date = Date()) -> Int {
        let cal = Calendar.current
        let total = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        return max(1, total - cal.component(.day, from: now) + 1)
    }

    /// Days until the next Feb 28 (the $500 MRR deadline).
    static func daysToMRRDeadline(_ now: Date = Date()) -> Int {
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        let month = cal.component(.month, from: now)
        let day = cal.component(.day, from: now)
        var dc = DateComponents()
        dc.year = (month > 2 || (month == 2 && day > 28)) ? year + 1 : year
        dc.month = 2
        dc.day = 28
        guard let end = cal.date(from: dc) else { return 0 }
        return max(0, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: end).day ?? 0)
    }

    /// "2026-11": which month a remembered revenue number belongs to.
    static func monthTag(_ now: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: now)
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }

    /// Built once: the Future You card asks for this on every redraw.
    private static let monthYear: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    /// "November 2027": twelve months from now.
    static func yearOut(_ now: Date = Date()) -> String {
        let d = Calendar.current.date(byAdding: .month, value: 12, to: now) ?? now
        return monthYear.string(from: d)
    }
}

/// Dollar strings, cached formatters (the count-up formats every frame).
enum MoneyFormat {
    private static let whole: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "en_US")
        f.currencyCode = "USD"
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 0
        return f
    }()

    private static let withCents: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "en_US")
        f.currencyCode = "USD"
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static let grouped: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.maximumFractionDigits = 0
        return f
    }()

    static func usd(_ v: Double, cents: Bool = false) -> String {
        (cents ? withCents : whole).string(from: NSNumber(value: v)) ?? "$\(Int(v.rounded()))"
    }

    /// "1,400" for Rose to say out loud.
    static func spoken(_ v: Double) -> String {
        grouped.string(from: NSNumber(value: v.rounded())) ?? "\(Int(v.rounded()))"
    }
}

/// JSON numbers arrive as Int or Double (NSNumber either way); read both without guessing.
enum MoneyJSON {
    static func num(_ v: Any?) -> Double {
        var d: Double = 0
        if let n = v as? NSNumber { d = n.doubleValue } else if let s = v as? String { d = Double(s) ?? 0 }
        return d.isFinite ? d : 0                   // "nan"/"inf" would crash Int(...) and the chart domain
    }

    static func int(_ v: Any?) -> Int {
        let d = num(v)
        return abs(d) < 1e15 ? Int(d.rounded()) : 0
    }
}

/// The gold of ORBIT's money moments.
enum MoneyGold {
    static let light = Color(red: 1, green: 0.95, blue: 0.78)
    static let deep = Color(red: 0.62, green: 0.44, blue: 0.18)
    static let face = LinearGradient(colors: [MoneyGold.light, Color.roseGold, MoneyGold.deep], startPoint: .top, endPoint: .bottom)
    // ORBIT HOLO: money lines stay gold; the light under them is the holo violet
    static let area = LinearGradient(colors: [Color.roseGold.opacity(0.34), Color.holoViolet.opacity(0.18), Color.holoViolet.opacity(0)],
                                     startPoint: .top, endPoint: .bottom)
    static let futureArea = LinearGradient(colors: [Color.holoViolet.opacity(0.42), Color.holoBlue.opacity(0)],
                                           startPoint: .top, endPoint: .bottom)
    static let futureLine = LinearGradient(colors: [Color.holoViolet, Color.holoLilac, Color.roseGold], startPoint: .leading, endPoint: .trailing)
}

struct MoneyPayment: Identifiable {
    let id = UUID()
    let amount: Double
    let who: String
    let what: String
    let when: Date
    let refunded: Bool
}

struct MoneyDayPoint: Identifiable {
    let id: Int
    let value: Double
}

struct MoneyMonthPoint: Identifiable {
    let id: Int
    let total: Double
}

/// What the won-deal moment shows.
struct MoneyParty {
    let amount: Double
    let month: Double
    let preview: Bool
}

// MARK: - Data: Stripe + pipeline counts from Rose's PC.

@MainActor
final class MoneyCockpitStore: ObservableObject {
    @Published var loaded = false
    @Published var ok = false
    @Published var problem = ""
    @Published var fix = ""
    @Published var mode = "live"
    @Published var month: Double = 0
    @Published var available: Double = 0
    @Published var pending: Double = 0
    @Published var last30: Double = 0
    @Published var prev30: Double = 0
    @Published var payments30 = 0
    @Published var mrr: Double = 0
    @Published var subscriptions = 0
    @Published var daily: [Double] = Array(repeating: 0, count: 30)
    @Published var nextPayout = ""
    @Published var recent: [MoneyPayment] = []
    @Published var counts: [String: Int] = [:]
    @Published var pipelineError = ""
    @Published var landed: Double?              // set when this month's revenue went up since the last look
    @Published private(set) var busy = false    // a load is in flight (the Try again button shows it)

    func refresh() async {
        guard !busy else { return }
        busy = true
        let pipe = Task { await self.loadPipeline() }
        await loadStripe()
        await pipe.value
        busy = false
        withAnimation(.easeOut(duration: 0.4)) { loaded = true }
    }

    private func loadStripe() async {
        let j: [String: Any]
        do {
            j = try await RoseAPI.json("/api/stripe", timeout: 40)
        } catch {
            ok = false
            problem = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            fix = "Rose's PC needs to be on and online. Pull down to try again."
            if let f = error as? RoseAPI.Failure {
                switch f {
                case .notPaired, .rejected: fix = ""        // the message already says what to do; retrying won't help
                case .offline, .server: break
                }
            }
            return
        }
        ok = (j["ok"] as? Bool) ?? false
        problem = (j["error"] as? String) ?? ""
        fix = (j["fix"] as? String) ?? ""
        guard ok else {
            if problem.isEmpty { problem = "Stripe didn't send any numbers." }
            return
        }
        mode = (j["mode"] as? String) ?? "live"
        available = MoneyJSON.num(j["available"])
        pending = MoneyJSON.num(j["pending"])
        last30 = MoneyJSON.num(j["last30"])
        prev30 = MoneyJSON.num(j["prev30"])
        payments30 = MoneyJSON.int(j["payments30"])
        mrr = MoneyJSON.num(j["mrr"])
        subscriptions = MoneyJSON.int(j["subscriptions"])
        let d = ((j["daily"] as? [Any]) ?? []).map { MoneyJSON.num($0) }
        daily = d.isEmpty ? Array(repeating: 0, count: 30) : d
        if let p = j["next_payout"] as? [String: Any] {
            let arrives = (p["arrives"] as? String) ?? "soon"
            nextPayout = "\(MoneyFormat.usd(MoneyJSON.num(p["amount"]), cents: true)) lands \(arrives)"
        } else {
            nextPayout = ""
        }
        recent = ((j["recent"] as? [[String: Any]]) ?? []).map { r in
            MoneyPayment(amount: MoneyJSON.num(r["amount"]),
                         who: (r["who"] as? String) ?? "Customer",
                         what: (r["what"] as? String) ?? "",
                         when: Date(timeIntervalSince1970: MoneyJSON.num(r["when"])),
                         refunded: (r["refunded"] as? Bool) ?? false)
        }
        month = MoneyJSON.num(j["month"])
        noticeNewMoney()
    }

    /// Compare with the month's revenue the last time the cockpit loaded (a new month starts from zero).
    private func noticeNewMoney() {
        let ud = UserDefaults.standard
        let tag = MoneyPlan.monthTag()
        let seen: Double = ud.string(forKey: MoneyPlan.seenMonthKey) == tag ? ud.double(forKey: MoneyPlan.seenKey) : 0
        if month > seen + 0.5 { landed = month - seen }
        ud.set(month, forKey: MoneyPlan.seenKey)
        ud.set(tag, forKey: MoneyPlan.seenMonthKey)
    }

    private func loadPipeline() async {
        do {
            let j = try await RoseAPI.json("/api/pipeline?all=1", timeout: 20)
            var c: [String: Int] = [:]
            for (k, v) in (j["counts"] as? [String: Any]) ?? [:] { c[k] = MoneyJSON.int(v) }
            counts = c
            pipelineError = (j["error"] as? String) ?? ""
        } catch {
            pipelineError = (error as? LocalizedError)?.errorDescription ?? "The pipeline didn't load."
        }
    }
}

/// Rose says the amount in her own voice (the PC's TTS, no Claude usage). The player is kept here so it plays out.
@MainActor
final class MoneyVoice {
    static let shared = MoneyVoice()
    private var player: AVAudioPlayer?
    private var fetch: Task<Void, Never>?

    func say(_ text: String) {
        fetch?.cancel()
        fetch = Task {
            guard let d = await RoseAPI.voice(text), !Task.isCancelled else { return }
            self.play(d)
        }
    }

    /// The moment closed before Rose's voice arrived: drop it, so it never starts late over another screen
    /// (or over Rose's microphone). A line that's already playing finishes.
    func cancelPending() {
        fetch?.cancel()
        fetch = nil
    }

    private func play(_ d: Data) {
        guard let p = try? AVAudioPlayer(data: d) else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        player = p
        p.play()
        // When she's done, hand the audio back so the music that was playing resumes.
        let wait = UInt64(min(60, max(0.5, p.duration + 0.4)) * 1_000_000_000)
        Task {
            try? await Task.sleep(nanoseconds: wait)
            guard self.player === p else { return }
            self.player = nil
            let s = AVAudioSession.sharedInstance()
            guard s.category == .playback else { return }      // another screen (Rose's mic) owns the audio now
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

// MARK: - The cockpit.

struct MoneyCockpitView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = MoneyCockpitStore()
    @State private var shownMonth: Double = 0
    @State private var clients = 2
    @State private var appeared = false
    @State private var party: MoneyParty?

    init() {}

    var body: some View {
        ZStack {
            MoneyBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    header
                    hero
                    if !store.problem.isEmpty { problemCard }
                    curve
                    tiles
                    deals
                    future
                    if !store.recent.isEmpty { payments }
                    previewButton
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 40)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 24)
            }
            .refreshable { await store.refresh() }

            if let p = party {
                MoneyCelebration(party: p) {
                    withAnimation(.easeOut(duration: 0.45)) { party = nil }
                }
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .preferredColorScheme(.dark)
        .task { await store.refresh() }
        .onAppear {
            SoundFX.shared.play(.swell, volume: 0.45)
            withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { appeared = true }
        }
        .onChange(of: store.month) { _, v in
            if v > 0 { SoundFX.shared.play(.coin, volume: 0.35) }
            withAnimation(.easeOut(duration: 1.8)) { shownMonth = v }
        }
        .onChange(of: store.landed) { _, v in
            guard let amount = v else { return }
            store.landed = nil
            withAnimation(.easeOut(duration: 0.3)) {
                party = MoneyParty(amount: amount, month: store.month, preview: false)
            }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HoloTitle("MONEY", size: 28)
                Text(verbatim: statusLine)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.holoLilac.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer()
            if store.ok && store.mode != "live" {
                Text("TEST DATA")
                    .font(.caption2.weight(.heavy)).tracking(1.5)
                    .foregroundStyle(Color.orbitWarm)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .holoGlass(14, tint: .orbitWarm)
            }
            VerticalsOrbClose { dismiss() }
        }
        .padding(.top, 14)
    }

    private var statusLine: String {
        if !store.loaded { return "Reading Stripe…" }
        if !store.ok { return "Stripe didn't answer" }
        return store.mode == "live" ? "Live from Stripe" : "Stripe test mode"
    }

    // MARK: hero: this month inside the goal ring

    private var hero: some View {
        let month = store.month
        let gap = max(0, MoneyPlan.monthGoal - month)
        let days = MoneyPlan.daysLeftInMonth()
        let sites = Int((gap / MoneyPlan.businessSetup).rounded(.up))
        let starters = Int((gap / MoneyPlan.starter).rounded(.up))
        let pace = gap / Double(max(1, days))
        let progress = shownMonth / MoneyPlan.monthGoal
        let line = heroLine(month: month, gap: gap, sites: sites, starters: starters)
        let daysLabel: String = days == 1 ? "DAY LEFT" : "DAYS LEFT"
        let paceValue: String = gap > 0 ? MoneyFormat.usd(pace) : "Done"
        let paceLabel: String = gap > 0 ? "A DAY TO HIT IT" : "GOAL HIT"
        let sitesValue: String = gap > 0 ? "\(sites)" : "+" + MoneyFormat.usd(month - MoneyPlan.monthGoal)
        let sitesLabel: String = gap <= 0 ? "OVER GOAL" : (sites == 1 ? "SITE CLOSES IT" : "SITES CLOSE IT")
        return VStack(spacing: 16) {
            ZStack {
                MoneyGoalRing(progress: progress, paused: party != nil)
                VStack(spacing: 6) {
                    HoloLabel("This month")
                    // counts up every frame for 1.8 s: no shadow on it (the ring's still gold glow sits behind it)
                    MoneyCountUp(value: shownMonth)
                        .font(.system(size: 54, weight: .ultraLight, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .foregroundStyle(MoneyGold.face)
                        .frame(maxWidth: 190)
                    MoneyCountUp(value: progress * 100, percent: true, suffix: " of \(MoneyFormat.usd(MoneyPlan.monthGoal))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.holoIce.opacity(0.8))
                }
            }
            HStack(spacing: 0) {
                heroStat("\(days)", daysLabel)
                heroDivider
                heroStat(paceValue, paceLabel, gold: gap > 0)
                heroDivider
                heroStat(sitesValue, sitesLabel)
            }
            .padding(.vertical, 12)
            .holoGlass(18, tint: .holoViolet)
            Text(verbatim: line)
                .font(.footnote)
                .foregroundStyle(Color.holoIce.opacity(0.85))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    private func heroLine(month: Double, gap: Double, sites: Int, starters: Int) -> String {
        if gap <= 0 { return "Goal crushed. Every dollar from here is extra." }
        if month <= 0 {
            let pct = Int((MoneyPlan.businessSetup / MoneyPlan.monthGoal * 100).rounded())
            return "One Business Site ($700 setup) gets you \(pct)% of the way. It starts with today's 20 calls."
        }
        return "\(MoneyFormat.usd(gap)) to go: \(sites) Business Site\(sites == 1 ? "" : "s") or \(starters) Starter Site\(starters == 1 ? "" : "s")."
    }

    private func heroStat(_ value: String, _ label: String, gold: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(verbatim: value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(gold ? Color.roseGold : Color.holoIce)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                .foregroundStyle(Color.holoLilac.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private var heroDivider: some View {
        Rectangle()
            .fill(LinearGradient(colors: [Color.holoLilac.opacity(0), Color.holoLilac.opacity(0.4), Color.holoLilac.opacity(0)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 1, height: 30)
    }

    // MARK: Stripe said no (or the PC is off)

    private var problemCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(verbatim: store.problem)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.orbitWarm)
            if !store.fix.isEmpty {
                Text(verbatim: store.fix)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Haptics.tap()
                Task { await store.refresh() }
            } label: {
                HStack(spacing: 6) {
                    if store.busy { ProgressView().controlSize(.small).tint(Color.white) }
                    Text(verbatim: store.busy ? "Checking…" : "Try again")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .verticalsCrystalCapsule()
                .opacity(store.busy ? 0.6 : 1)
            }
            .buttonStyle(PressScale())
            .disabled(store.busy)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(20, tint: .orbitWarm)
    }

    // MARK: last 30 days

    private var curve: some View {
        let values = store.daily
        let points: [MoneyDayPoint] = values.enumerated().map { MoneyDayPoint(id: $0.offset, value: $0.element) }
        let peak = values.max() ?? 0
        let top = max(peak, 50) * 1.25
        let low = -top * 0.08
        let today = points.last ?? MoneyDayPoint(id: 29, value: 0)
        let empty = peak <= 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HoloLabel("Last 30 days")
                Spacer()
                Text(verbatim: MoneyFormat.usd(store.last30))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(Color.roseGold)
            }
            ZStack {
                // the glow is a wide faint line under the gold one (a chart-wide shadow re-renders while scrolling)
                Chart {
                    ForEach(points) { p in
                        AreaMark(x: .value("Day", p.id), y: .value("Revenue", p.value))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(MoneyGold.area)
                        LineMark(x: .value("Day", p.id), y: .value("Revenue", p.value), series: .value("Layer", "glow"))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Color.roseGold.opacity(0.22))
                            .lineStyle(StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                        LineMark(x: .value("Day", p.id), y: .value("Revenue", p.value), series: .value("Layer", "line"))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Color.roseGold)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                    PointMark(x: .value("Day", today.id), y: .value("Revenue", today.value))
                        .symbolSize(60)
                        .foregroundStyle(MoneyGold.light)
                }
                .chartYScale(domain: low...top)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 150)

                if empty {
                    VStack(spacing: 4) {
                        Text("First sale lights this up")
                            .font(.headline.weight(.light))
                            .foregroundStyle(MoneyGold.face)
                        Text("Every payment lands on this line the day it clears.")
                            .font(.caption2)
                            .foregroundStyle(Color.holoIce.opacity(0.55))
                    }
                    .offset(y: -18)
                }
            }
            HStack {
                Text("30 days ago")
                Spacer()
                Text("Today")
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.holoLilac.opacity(0.55))
        }
        .padding(18)
        .holoGlass(24, tint: .holoViolet)
    }

    // MARK: tiles

    private var tiles: some View {
        let mrrGap = max(0, MoneyPlan.mrrGoal - store.mrr)
        let subsNeeded = Int((mrrGap / MoneyPlan.businessMonthly).rounded(.up))
        let deadline = MoneyPlan.daysToMRRDeadline()
        let deadlineNote = deadline == 0 ? "Feb 28 is today" : deadline == 1 ? "1 day to Feb 28" : "\(deadline) days to Feb 28"
        let mrrNote = mrrGap <= 0
            ? "Goal hit: $500 a month on autopilot."
            : "\(subsNeeded) more Business Site\(subsNeeded == 1 ? "" : "s") at $79/mo reach $500 · " + deadlineNote
        var balanceNote = "\(MoneyFormat.usd(store.pending)) pending"
        if !store.nextPayout.isEmpty { balanceNote += " · " + store.nextPayout }
        var delta = ""
        if store.prev30 > 0 {
            let pct = Int(((store.last30 - store.prev30) / store.prev30 * 100).rounded())
            delta = " · \(pct >= 0 ? "▲" : "▼") \(abs(pct))% vs the 30 days before"
        }
        let paymentsNote = MoneyFormat.usd(store.last30) + " in 30 days" + delta
        let subsNote = store.subscriptions == 0 ? "Every Business Site adds one at $79/mo." : "Paying every month, on their own."
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            MoneyTile(icon: "arrow.triangle.2.circlepath", title: "MRR", value: MoneyFormat.usd(store.mrr), note: mrrNote,
                      progress: min(1, store.mrr / MoneyPlan.mrrGoal), tint: .holoBlue, gold: true)
            MoneyTile(icon: "building.columns.fill", title: "BALANCE", value: MoneyFormat.usd(store.available),
                      note: balanceNote, tint: .holoViolet, gold: true)
            MoneyTile(icon: "creditcard.fill", title: "PAYMENTS · 30D", value: "\(store.payments30)",
                      note: paymentsNote, tint: .holoLilac)
            MoneyTile(icon: "repeat", title: "SUBSCRIPTIONS", value: "\(store.subscriptions)",
                      note: subsNote, tint: .holoMagenta)
        }
    }

    // MARK: deals: pipeline counts as money

    private var deals: some View {
        let won = store.counts["won"] ?? 0
        let talking = store.counts["conversation"] ?? 0
        let demos = store.counts["demo"] ?? 0
        let proposals = store.counts["proposal_sent"] ?? 0
        let inPlay = talking + demos + proposals
        let onTable = Double(inPlay) * MoneyPlan.businessSetup
        let line = inPlay > 0
            ? "\(inPlay) deal\(inPlay == 1 ? "" : "s") in motion: \(MoneyFormat.usd(onTable)) if they close as Business Sites."
            : "No deals in motion yet. Every call is a shot at the first one."
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HoloLabel("Paying clients", tint: .holoIce)
                Spacer()
                Text(verbatim: won >= MoneyPlan.clientGoal ? "\(won) · goal hit" : "\(won) of \(MoneyPlan.clientGoal)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            HStack(spacing: 10) {
                ForEach(0..<MoneyPlan.clientGoal, id: \.self) { i in
                    clientSlot(filled: i < won)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                dealStat(talking, "TALKING")
                dealStat(demos, "MEETING")          // same stage names as the Pipeline and Rose's board
                dealStat(proposals, "PROPOSAL")
            }
            Text(verbatim: line)
                .font(.footnote)
                .foregroundStyle(Color.holoIce.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            if !store.pipelineError.isEmpty {
                Text(verbatim: store.pipelineError)
                    .font(.caption2)
                    .foregroundStyle(Color.orbitWarm)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .holoGlass(24, tint: .holoBlue)
    }

    /// A client as a crystal orb: lit violet-ice glass when they pay, a dashed empty socket until then.
    private func clientSlot(filled: Bool) -> some View {
        let halo = RadialGradient(colors: [Color.holoViolet.opacity(filled ? 0.5 : 0), Color.holoViolet.opacity(0)],
                                  center: .center, startRadius: 10, endRadius: 34)
        return ZStack {
            Circle().fill(halo).frame(width: 66, height: 66)
            Circle().fill(filled ? AnyShapeStyle(Holo.orbFill(.holoViolet, active: true)) : AnyShapeStyle(Color.holoNight.opacity(0.6)))
            Circle().strokeBorder(filled ? AnyShapeStyle(Holo.rim) : AnyShapeStyle(Color.holoLilac.opacity(0.3)),
                                  style: StrokeStyle(lineWidth: 1.2, dash: filled ? [] : [3, 4]))
            Image(systemName: filled ? "person.fill.checkmark" : "person.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(filled ? Color.holoIce : Color.holoLilac.opacity(0.3))
        }
        .frame(width: 46, height: 46)
    }

    private func dealStat(_ n: Int, _ label: String) -> some View {
        let cell = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 2) {
            Text(verbatim: "\(n)")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(n > 0 ? Color.holoIce : Color.holoLilac.opacity(0.35))
            Text(verbatim: label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                .foregroundStyle(Color.holoLilac.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.holoViolet.opacity(n > 0 ? 0.14 : 0.05), in: cell)
        .overlay(cell.strokeBorder(Color.holoLilac.opacity(n > 0 ? 0.35 : 0.12), lineWidth: 0.6))
    }

    // MARK: Future You: N Business Sites a month for a year

    private var future: some View {
        let n = clients
        let points: [MoneyMonthPoint] = (1...12).map { MoneyMonthPoint(id: $0, total: MoneyPlan.cumulative(n, through: $0)) }
        let total = MoneyPlan.cumulative(n, through: 12)
        let mrrThen = Double(n * 12) * MoneyPlan.businessMonthly
        let top = MoneyPlan.cumulative(5, through: 12) * 1.06
        let months = MoneyPlan.monthsToMRRGoal(n)
        let line = "\(n) client\(n == 1 ? "" : "s") a month = \(MoneyFormat.usd(total)) by \(MoneyPlan.yearOut())"
        let sub = "Plus \(MoneyFormat.usd(mrrThen))/mo coming in on its own. You'd pass the $500 MRR goal after \(months) month\(months == 1 ? "" : "s") of this."
        return VStack(alignment: .leading, spacing: 12) {
            HoloLabel("Future you")
            MoneyCountUp(value: total)
                .font(.system(size: 40, weight: .ultraLight, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(MoneyGold.face)
            Text(verbatim: line)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Chart {
                ForEach(points) { p in
                    AreaMark(x: .value("Month", p.id), y: .value("Total", p.total))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(MoneyGold.futureArea)
                    LineMark(x: .value("Month", p.id), y: .value("Total", p.total), series: .value("Layer", "glow"))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.holoViolet.opacity(0.28))
                        .lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                    LineMark(x: .value("Month", p.id), y: .value("Total", p.total), series: .value("Layer", "line"))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(MoneyGold.futureLine)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                PointMark(x: .value("Month", 12), y: .value("Total", total))
                    .symbolSize(90)
                    .foregroundStyle(MoneyGold.light)
            }
            .chartYScale(domain: 0...top)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 150)
            HStack {
                Text("Next month")
                Spacer()
                Text("12 months")
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.holoLilac.opacity(0.55))
            stepper
            Text(verbatim: sub)
                .font(.footnote)
                .foregroundStyle(Color.holoIce.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            Text("Business Site: $700 setup + $79/mo per client. Subscriptions start the month after signing.")
                .font(.caption2)
                .foregroundStyle(Color.holoLilac.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .holoGlass(24, tint: .holoViolet)
    }

    private var stepper: some View {
        HStack(spacing: 14) {
            stepButton("minus", enabled: clients > 1) { setClients(clients - 1) }
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { k in
                    let lit = k <= clients
                    let glow = RadialGradient(colors: [Color.holoViolet.opacity(lit ? 0.6 : 0), Color.holoViolet.opacity(0)],
                                              center: .center, startRadius: 3, endRadius: 13)
                    ZStack {
                        Circle().fill(glow).frame(width: 26, height: 26)
                        Circle()
                            .fill(lit ? AnyShapeStyle(LinearGradient(colors: [Color.holoIce, Color.holoViolet],
                                                                    startPoint: .top, endPoint: .bottom))
                                  : AnyShapeStyle(Color.holoLilac.opacity(0.14)))
                            .frame(width: 12, height: 12)
                    }
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
                    .onTapGesture { setClients(k) }
                }
            }
            .frame(maxWidth: .infinity)
            stepButton("plus", enabled: clients < 5) { setClients(clients + 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New clients a month")
        .accessibilityValue(Text(verbatim: "\(clients)"))
        .accessibilityAdjustableAction { dir in
            var step = 0
            switch dir {
            case .increment: step = 1
            case .decrement: step = -1
            default: break
            }
            if step != 0 { setClients(clients + step) }
        }
    }

    /// A crystal orb button (mood board: the round glass buttons around the core).
    private func stepButton(_ icon: String, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            ZStack {
                Circle().fill(Holo.orbFill(.holoViolet, active: enabled))
                Circle().strokeBorder(Holo.rim, lineWidth: 1)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.3))
            }
            .frame(width: 44, height: 44)
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(PressScale())
        .disabled(!enabled)
        .accessibilityLabel(icon == "minus" ? "Fewer clients" : "More clients")
    }

    private func setClients(_ k: Int) {
        let v = min(5, max(1, k))
        guard v != clients else { return }
        Haptics.select()
        SoundFX.shared.play(.coin, volume: 0.3, pitch: 0.8 + Float(v) * 0.1)
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { clients = v }
    }

    // MARK: recent payments

    private var payments: some View {
        VStack(alignment: .leading, spacing: 10) {
            HoloLabel("Recent payments")
            ForEach(store.recent) { p in
                MoneyPaymentRow(payment: p)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: see the won-deal moment before the first sale

    private var previewButton: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeOut(duration: 0.3)) {
                party = MoneyParty(amount: MoneyPlan.businessSetup, month: store.month + MoneyPlan.businessSetup, preview: true)
            }
        } label: {
            Label("Preview the won-deal moment", systemImage: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.holoLilac)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .holoGlass(22, tint: .holoViolet)
        }
        .buttonStyle(PressScale())
        .padding(.top, 6)
    }
}

// MARK: - Pieces

/// A number that counts up (or down) to its new value: SwiftUI interpolates `animatableData` every frame.
struct MoneyCountUp: View, Animatable {
    var value: Double
    var percent = false
    var suffix = ""

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        let shown = max(0, value)
        let text = percent ? "\(Int(shown.rounded()))%" : MoneyFormat.usd(shown)
        Text(verbatim: text + suffix)
    }
}

/// The goal ring in holo glass: ice ticks, a violet track, the gold money arc with a bright head, a still gold glow
/// behind the number, and an ice comet that keeps circling (so the ring feels alive at $0). No per-frame redraws:
/// the comet is a transform animation and the glows are gradients, not shadows.
struct MoneyGoalRing: View {
    var progress: Double
    var size: CGFloat = 264
    var paused = false                   // the won-deal moment covers the ring: stop the comet underneath

    var body: some View {
        let width: CGFloat = 12
        let radius: CGFloat = (size - 40) / 2
        let p = progress.isFinite ? max(0, min(1, progress)) : 0
        let halo = RadialGradient(colors: [Color.holoViolet.opacity(0.32), Color.holoViolet.opacity(0)],
                                  center: .center, startRadius: radius * 0.6, endRadius: size * 0.62)
        let goldGlow = RadialGradient(colors: [Color.roseGold.opacity(0.2), Color.roseGold.opacity(0)],
                                      center: .center, startRadius: 4, endRadius: radius * 0.8)
        let arc = AngularGradient(colors: [Color.roseGold.opacity(0.3), Color.roseGold, MoneyGold.light], center: .center)
        let head = RadialGradient(colors: [Color.white, MoneyGold.light, Color.roseGold.opacity(0)],
                                  center: .center, startRadius: 0, endRadius: width * 1.3)
        return ZStack {
            Circle().fill(halo).frame(width: size * 1.2, height: size * 1.2)
            Circle().fill(goldGlow).frame(width: radius * 1.7, height: radius * 1.7)
            MoneyTicks()
                .stroke(Color.holoIce.opacity(0.24), lineWidth: 1)
                .frame(width: size - 6, height: size - 6)
            Circle()
                .stroke(Color.holoViolet.opacity(0.16), lineWidth: width)
                .frame(width: radius * 2, height: radius * 2)
            Circle()
                .strokeBorder(Holo.rim, lineWidth: 0.6)
                .frame(width: radius * 2 + width, height: radius * 2 + width)
            Circle()
                .trim(from: 0, to: p)
                .stroke(Color.roseGold.opacity(0.22), style: StrokeStyle(lineWidth: width * 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: radius * 2, height: radius * 2)
            Circle()
                .trim(from: 0, to: p)
                .stroke(arc, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: radius * 2, height: radius * 2)
            Circle()
                .fill(head)
                .frame(width: width * 2.6, height: width * 2.6)
                .offset(y: -radius)
                .rotationEffect(.degrees(360 * p))
                .opacity(p > 0.004 ? 1 : 0)
            if !paused {
                MoneyRingComet(radius: radius + width)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The ice comet circling the goal ring: one rotation animation (no timeline, no shadow). Removed while paused, and
/// a fresh copy starts spinning again when it comes back.
struct MoneyRingComet: View {
    let radius: CGFloat
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dot = RadialGradient(colors: [Color.white, Color.holoIce.opacity(0.8), Color.holoViolet.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: 8)
        return Circle()
            .fill(dot)
            .frame(width: 16, height: 16)
            .offset(y: -radius)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(reduceMotion ? nil : Animation.linear(duration: 7).repeatForever(autoreverses: false), value: spin)
            .onAppear { spin = true }
            .allowsHitTesting(false)
    }
}

/// 60 ticks around the ring, every fifth one longer.
struct MoneyTicks: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        let outer = min(r.width, r.height) / 2
        for i in 0..<60 {
            let a = Double(i) / 60 * 2 * Double.pi
            let len: CGFloat = i % 5 == 0 ? 9 : 4
            let dx = CGFloat(cos(a))
            let dy = CGFloat(sin(a))
            p.move(to: CGPoint(x: c.x + dx * outer, y: c.y + dy * outer))
            p.addLine(to: CGPoint(x: c.x + dx * (outer - len), y: c.y + dy * (outer - len)))
        }
        return p
    }
}

struct MoneyTile: View {
    let icon: String
    let title: String
    let value: String
    let note: String
    var progress: Double? = nil
    var tint: Color = .holoViolet
    var gold = false                     // a money value: shown in gold

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ZStack {
                    Circle().fill(Holo.orbFill(tint, active: true))
                    Circle().strokeBorder(Holo.rim, lineWidth: 0.7)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.white)
                }
                .frame(width: 26, height: 26)
                Spacer()
                Text(verbatim: title)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(Color.holoLilac.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(verbatim: value)
                .font(.system(size: 26, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(gold ? AnyShapeStyle(MoneyGold.face) : AnyShapeStyle(Color.holoIce))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let p = progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.holoViolet.opacity(0.16))
                        Capsule()
                            .fill(LinearGradient(colors: [tint.opacity(0.6), Color.holoIce], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, g.size.width * CGFloat(max(0, min(1, p)))))
                    }
                }
                .frame(height: 4)
            }
            Text(verbatim: note)
                .font(.caption2)
                .foregroundStyle(Color.holoIce.opacity(0.68))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
        .holoGlass(20, tint: tint)
    }
}

struct MoneyPaymentRow: View {
    let payment: MoneyPayment

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(MoneyGold.face)
                Image(systemName: "dollarsign")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(Color.roseBlack)
            }
            .frame(width: 36, height: 36)
            .overlay(Circle().strokeBorder(Holo.rim, lineWidth: 0.7))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: payment.who)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(Color.holoLilac.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer()
            Text(verbatim: MoneyFormat.usd(payment.amount, cents: true))
                .strikethrough(payment.refunded)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(payment.refunded ? Color.white.opacity(0.4) : Color.roseGold)
        }
        .padding(14)
        .holoGlass(18, tint: .holoViolet)
    }

    private var detail: String {
        let when = payment.when.formatted(.relative(presentation: .named))
        return [payment.what, when].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// ORBIT HOLO: the still holo stage with the crystal diamond on its pedestal (rendered once, so the glass above
/// stays cheap) and a faint gold breath of money from the top.
struct MoneyBackdrop: View {
    var body: some View {
        ZStack {
            VerticalsStage(hero: .diamond, tint: .holoViolet)
            RadialGradient(colors: [Color.roseGold.opacity(0.10), Color.clear], center: UnitPoint(x: 0.5, y: 0.16),
                           startRadius: 4, endRadius: 360)
                .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum MoneyStars {
    struct Star {
        let x: CGFloat
        let y: CGFloat
        let r: CGFloat
        let a: Double
    }

    static let list: [Star] = (0..<150).map { _ in
        Star(x: .random(in: 0...1), y: .random(in: 0...1), r: .random(in: 0.6...1.9), a: .random(in: 0.06...0.45))
    }
}

// MARK: - The won-deal moment: a light burst, gold coins raining, the vault, the coins, and Rose saying the amount.

struct MoneyCelebration: View {
    let party: MoneyParty
    var onDone: () -> Void
    @State private var start = Date()
    @State private var shown = false
    @State private var calm = false              // the burst and the last coin are gone: no more Canvas frames

    var body: some View {
        ZStack {
            Color.holoVoid.opacity(0.82).ignoresSafeArea()
            RadialGradient(colors: [Color.holoViolet.opacity(0.3), Color.holoViolet.opacity(0)], center: UnitPoint(x: 0.5, y: 0.42),
                           startRadius: 10, endRadius: 420)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            if !calm {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSince(start)
                    Canvas { ctx, size in
                        MoneyRain.burst(&ctx, size, t)
                        MoneyRain.rain(&ctx, size, t)
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            VStack(spacing: 10) {
                HoloLabel(party.preview ? "Preview · a Business Site closes" : "Money in", tint: .holoIce)
                // the amount springs in: its glow is a still gradient behind it, not a shadow on the moving text
                Text(verbatim: "+" + MoneyFormat.usd(party.amount))
                    .font(.system(size: 72, weight: .ultraLight, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(MoneyGold.face)
                    .background {
                        Ellipse()
                            .fill(RadialGradient(colors: [Color.roseGold.opacity(0.35), Color.roseGold.opacity(0)],
                                                 center: .center, startRadius: 4, endRadius: 150))
                            .frame(width: 320, height: 170)
                    }
                Text(verbatim: MoneyFormat.usd(party.month) + " this month")
                    .font(.title3.weight(.light))
                    .foregroundStyle(Color.roseGold)
                Text("Tap to keep going")
                    .font(.caption)
                    .foregroundStyle(Color.holoLilac.opacity(0.6))
                    .padding(.top, 18)
            }
            .padding(.horizontal, 24)
            .scaleEffect(shown ? 1 : 0.4)
            .opacity(shown ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { onDone() }
        .task { await play() }
        .onDisappear { MoneyVoice.shared.cancelPending() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var spokenLine: String {
        if party.preview {
            return "This is what closing a Business Site sounds like, boss. Plus seven hundred dollars."
        }
        return "Cha-ching! Plus \(MoneyFormat.spoken(party.amount)) dollars just landed, boss. "
            + "That makes \(MoneyFormat.spoken(party.month)) dollars this month."
    }

    @MainActor
    private func play() async {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.6)) { shown = true }
        Haptics.ignite()
        SoundFX.shared.play(.vault)
        OrbitMusic.shared.win()
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard !Task.isCancelled else { return }
        SoundFX.shared.play(.coin)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        MoneyVoice.shared.say(spokenLine)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        guard !Task.isCancelled else { return }
        calm = true                              // 4.6 s in: every coin has fallen off the screen
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard !Task.isCancelled else { return }
        onDone()
    }
}

/// Procedural drawing for the won-deal moment (Canvas): a flash with god rays and a shock ring, then gold coins
/// that fall, sway and tumble (each coin's face narrows and widens as it flips).
enum MoneyRain {
    private struct Coin {
        let x, delay, speed, sway, spin, size, phase: CGFloat
    }

    private static let coins: [Coin] = (0..<90).map { _ in
        Coin(x: .random(in: 0...1), delay: .random(in: 0...1.8), speed: .random(in: 240...520), sway: .random(in: 6...28),
             spin: .random(in: 3...9), size: .random(in: 8...16), phase: .random(in: 0...6.28))
    }

    private static let face = Gradient(colors: [MoneyGold.light, Color.roseGold, MoneyGold.deep])
    private static let rim = Color(red: 0.5, green: 0.34, blue: 0.12).opacity(0.75)

    static func burst(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        guard t < 3 else { return }
        let c = CGPoint(x: size.width / 2, y: size.height * 0.42)
        let grow = CGFloat(min(1, t / 0.45))
        let reach: CGFloat = max(size.width, size.height) * 0.8 * grow
        var g = ctx
        g.blendMode = .plusLighter
        g.opacity = t < 0.35 ? 1 : max(0, 1 - (t - 0.35) / 2.4)

        let core = CGRect(x: c.x - reach, y: c.y - reach, width: reach * 2, height: reach * 2)
        let flash = Gradient(colors: [Color.white.opacity(0.9), Color.holoViolet.opacity(0.5), Color.holoBlue.opacity(0)])
        g.fill(Path(ellipseIn: core), with: .radialGradient(flash, center: c, startRadius: 0, endRadius: max(1, reach * 0.6)))

        let ring = CGFloat(t) * 900
        let ringRect = CGRect(x: c.x - ring, y: c.y - ring, width: ring * 2, height: ring * 2)
        g.stroke(Path(ellipseIn: ringRect), with: .color(Color.holoIce.opacity(max(0, 0.8 - t * 0.6))), lineWidth: 3)

        var rays = g
        rays.translateBy(x: c.x, y: c.y)
        rays.rotate(by: .radians(t * 0.3))
        let beam = Gradient(colors: [Color.holoIce.opacity(0.55), Color.holoViolet.opacity(0)])
        let far = Double(reach)
        let n = 16
        for i in 0..<n {
            let a = Double(i) / Double(n) * 2 * Double.pi
            let half = i % 2 == 0 ? 0.06 : 0.035
            var p = Path()
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: cos(a - half) * far, y: sin(a - half) * far))
            p.addLine(to: CGPoint(x: cos(a + half) * far, y: sin(a + half) * far))
            p.closeSubpath()
            rays.fill(p, with: .radialGradient(beam, center: .zero, startRadius: 0, endRadius: max(1, reach)))
        }
    }

    static func rain(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let now = CGFloat(t)
        for c in coins {
            let u: CGFloat = now - c.delay - 0.2
            if u <= 0 { continue }
            let fall: CGFloat = c.speed * u + 140 * u * u
            let y: CGFloat = fall - 30
            if y > size.height + 40 { continue }
            let x: CGFloat = c.x * size.width + sin(u * 2.2 + c.phase) * c.sway
            let flip: CGFloat = max(0.12, abs(cos(u * c.spin + c.phase)))
            let w: CGFloat = c.size * 2 * flip
            let h: CGFloat = c.size * 2
            var g = ctx
            g.translateBy(x: x, y: y)
            g.rotate(by: .radians(Double(sin(u + c.phase)) * 0.5))
            let r = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            g.fill(Path(ellipseIn: r), with: .linearGradient(face, startPoint: CGPoint(x: r.minX, y: r.minY),
                                                             endPoint: CGPoint(x: r.maxX, y: r.maxY)))
            g.stroke(Path(ellipseIn: r.insetBy(dx: w * 0.2, dy: h * 0.2)), with: .color(rim), lineWidth: 0.8)
        }
    }
}
