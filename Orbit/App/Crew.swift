import Combine
import SwiftUI
import UIKit

// MARK: - THE CREW: four AI workers (Scout, Builder, Closer, Analyst) that only level up from real work,
// three-plus-one daily missions (calls are the big one: 0 calls in 7 days is the real bottleneck) and a streak.
// Everything is kept on the phone (UserDefaults). Other screens report work with `CrewStats.record(...)`.

extension Notification.Name {
    /// Posted on the main thread after every `CrewStats.record(...)`.
    /// userInfo: "levelUps": [String] (worker raw values), "missions": [String] (mission ids finished just now).
    static let orbitCrewChanged = Notification.Name("orbitCrewChanged")
}

/// Something real happened in ORBIT.
enum CrewEvent {
    case scouted(town: String, found: Int, hot: Int)
    case siteBuilt
    case leadAdded
    case callLogged(outcome: String)
    case walkInAlert
    case pitchShown
}

/// Lifetime and per-day counters (today's reset at local midnight).
enum CrewCounter: String, CaseIterable {
    case towns, found, hot, sites, leads, calls, yes, pitches, walkins
}

// MARK: - The workers

enum CrewWorker: String, CaseIterable, Identifiable {
    case scout, builder, closer, analyst

    var id: String { rawValue }
    var name: String { rawValue.uppercased() }

    var role: String {
        switch self {
        case .scout: return "Finds every business around you with no real website."
        case .builder: return "Builds their preview site in seconds."
        case .closer: return "Turns calls and walk-ins into money."
        case .analyst: return "Tracks leads and spots walk-in chances."
        }
    }

    var color: Color {
        switch self {
        case .scout: return .holoBlue
        case .builder: return .holoViolet
        case .closer: return .roseGold          // the money worker stays gold
        case .analyst: return .holoIce
        }
    }

    var symbol: String {
        switch self {
        case .scout: return "scope"
        case .builder: return "hammer.fill"
        case .closer: return "phone.fill"
        case .analyst: return "brain.head.profile"
        }
    }

    /// What earns this worker XP (matches `gain(_:)`).
    var earns: String {
        switch self {
        case .scout: return "+25 XP a town · +1 a business · +3 a hot one"
        case .builder: return "+60 XP a preview site"
        case .closer: return "+12 XP a call · +80 interested · +300 a YES · +45 a site shown"
        case .analyst: return "+30 XP a lead added · +15 a walk-in alert"
        }
    }

    var levelLine: String {
        switch self {
        case .scout: return "Every town you scout puts more no-website businesses on your map."
        case .builder: return "Every preview site is a pitch you can walk in with."
        case .closer: return "Calls turn into money. 20 a day is how a $1,400 month happens."
        case .analyst: return "Every lead you add is one you won't forget to follow up."
        }
    }

    /// XP this worker earns for an event (0 when the event isn't its job).
    func gain(_ e: CrewEvent) -> Int {
        switch (self, e) {
        case (.scout, .scouted(town: _, found: let found, hot: let hot)):
            return 25 + min(max(found, 0), 60) + 3 * min(max(hot, 0), 30)
        case (.builder, .siteBuilt):
            return 60
        case (.closer, .callLogged(outcome: let o)):
            return CrewStats.callXP(o)
        case (.closer, .pitchShown):
            return 45
        case (.analyst, .leadAdded):
            return 30
        case (.analyst, .walkInAlert):
            return 15
        default:
            return 0
        }
    }

    /// One line from the real counters.
    func stat(_ s: CrewSnapshot) -> String {
        switch self {
        case .scout:
            let towns = s.total(.towns)
            if towns == 0 { return "No towns scouted yet. Send Scout from the globe." }
            let last = s.lastTown.isEmpty ? "" : " · last: \(s.lastTown)"
            return CrewStats.plural(towns, "town") + " · " + CrewStats.plural(s.total(.found), "business", "businesses")
                + " · \(s.total(.hot)) hot" + last
        case .builder:
            let n = s.total(.sites)
            if n == 0 { return "No preview sites yet. Build one for a hot business." }
            return CrewStats.plural(n, "preview site") + " built · \(s.total(.pitches)) shown to owners"
        case .closer:
            let n = s.total(.calls)
            if n == 0 { return "No calls logged from ORBIT yet. The first one counts the most." }
            return CrewStats.plural(n, "call") + " logged · \(s.total(.yes)) YES · " + CrewStats.plural(s.total(.pitches), "site") + " shown"
        case .analyst:
            return CrewStats.plural(s.total(.leads), "lead") + " added · " + CrewStats.plural(s.total(.walkins), "walk-in alert")
        }
    }
}

// MARK: - Missions, progress, snapshot

struct CrewMission: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let worker: CrewWorker
    let symbol: String
    let progress: Int
    let goal: Int

    var done: Bool { progress >= goal }
    var fraction: Double { min(1, Double(progress) / Double(max(goal, 1))) }
}

struct CrewProgress: Equatable {
    let xp: Int
    let level: Int
    let base: Int        // XP where this level started
    let next: Int        // XP where the next level starts

    var fraction: Double { next > base ? min(1, max(0, Double(xp - base) / Double(next - base))) : 1 }
}

/// Everything the Crew screen shows, read once from CrewStats.
struct CrewSnapshot {
    var missions: [CrewMission] = []
    var streak = 0
    var bestStreak = 0
    var lastTown = ""
    var progress: [CrewWorker: CrewProgress] = [:]
    var totals: [CrewCounter: Int] = [:]

    var done: Int { missions.filter(\.done).count }
    func total(_ c: CrewCounter) -> Int { totals[c] ?? 0 }
    func prog(_ w: CrewWorker) -> CrewProgress { progress[w] ?? CrewStats.progress(for: w) }

    static func now() -> CrewSnapshot {
        var s = CrewSnapshot()
        s.missions = CrewStats.missions()
        s.streak = CrewStats.streak
        s.bestStreak = CrewStats.bestStreak
        s.lastTown = CrewStats.lastTown
        for w in CrewWorker.allCases { s.progress[w] = CrewStats.progress(for: w) }
        for c in CrewCounter.allCases { s.totals[c] = CrewStats.total(c) }
        return s
    }
}

/// This week vs last week from Rose's PC (GET /api/score).
struct CrewWeek: Equatable {
    var calls = 0
    var lastCalls = 0
    var talks = 0
    var meetings = 0
    var won = 0
}

// MARK: - CrewStats: the counters, XP and level math, missions and streak (thread-safe, UserDefaults)

enum CrewStats {
    private static let lock = NSRecursiveLock()
    private static var ud: UserDefaults { UserDefaults.standard }

    private enum K {
        static let day = "crew.day"
        static let streak = "crew.streak"
        static let streakDay = "crew.streakDay"
        static let best = "crew.bestStreak"
        static let lastTown = "crew.lastTown"
        static let levelUpAt = "crew.levelUpAt"
        static func total(_ c: CrewCounter) -> String { "crew.n." + c.rawValue }
        static func today(_ c: CrewCounter) -> String { "crew.t." + c.rawValue }
        static func xp(_ w: CrewWorker) -> String { "crew.xp." + w.rawValue }
        static func seen(_ w: CrewWorker) -> String { "crew.seen." + w.rawValue }
    }

    // MARK: record

    /// Call from anywhere (any thread) when real work happens. Plays the mission/level-up sounds and
    /// posts `.orbitCrewChanged` on the main thread.
    static func record(_ event: CrewEvent) {
        let r = apply(event)
        let info: [AnyHashable: Any] = ["levelUps": r.ups.map { $0.rawValue }, "missions": r.fresh]
        DispatchQueue.main.async {
            if !r.ups.isEmpty { OrbitMusic.shared.sting() }
            if !r.fresh.isEmpty {
                SoundFX.shared.play(.chimeUp)
                Haptics.ignite()
            }
            if r.allDone {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { SoundFX.shared.play(.coin, volume: 0.9) }
            }
            if !r.ups.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    SoundFX.shared.play(.swell, volume: 0.9)
                    if r.fresh.isEmpty { Haptics.ignite() }
                }
            }
            NotificationCenter.default.post(name: .orbitCrewChanged, object: nil, userInfo: info)
        }
    }

    private static func apply(_ event: CrewEvent) -> (fresh: [String], ups: [CrewWorker], allDone: Bool) {
        lock.lock()
        defer { lock.unlock() }
        rollDay()
        let doneBefore = Set(missions().filter(\.done).map(\.id))
        var levelsBefore: [CrewWorker: Int] = [:]
        for w in CrewWorker.allCases { levelsBefore[w] = level(for: w) }

        switch event {
        case .scouted(town: let town, found: let found, hot: let hot):
            bump(.towns)
            bump(.found, by: found)
            bump(.hot, by: hot)
            let t = town.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { ud.set(t, forKey: K.lastTown) }
        case .siteBuilt:
            bump(.sites)
        case .leadAdded:
            bump(.leads)
        case .callLogged(outcome: let outcome):
            bump(.calls)
            if outcome.lowercased() == "yes" { bump(.yes) }
        case .walkInAlert:
            bump(.walkins)
        case .pitchShown:
            bump(.pitches)
        }

        for w in CrewWorker.allCases {
            let g = w.gain(event)
            if g > 0 { ud.set(xp(for: w) + g, forKey: K.xp(w)) }
        }

        let all = missions()
        let doneNow = all.filter(\.done).map(\.id)
        let fresh = doneNow.filter { !doneBefore.contains($0) }
        if !doneNow.isEmpty { touchStreak() }
        let ups = CrewWorker.allCases.filter { level(for: $0) > (levelsBefore[$0] ?? 1) }
        if !ups.isEmpty { ud.set(Date().timeIntervalSince1970, forKey: K.levelUpAt) }
        let allDone = !fresh.isEmpty && doneNow.count == all.count
        return (fresh: fresh, ups: ups, allDone: allDone)
    }

    private static func bump(_ c: CrewCounter, by n: Int = 1) {
        guard n > 0 else { return }
        ud.set(ud.integer(forKey: K.total(c)) + n, forKey: K.total(c))
        ud.set(ud.integer(forKey: K.today(c)) + n, forKey: K.today(c))
    }

    /// Today's counters start over at local midnight.
    private static func rollDay() {
        let d = dayKey(Date())
        guard ud.integer(forKey: K.day) != d else { return }
        for c in CrewCounter.allCases { ud.removeObject(forKey: K.today(c)) }
        ud.set(d, forKey: K.day)
    }

    // MARK: counters

    static func total(_ c: CrewCounter) -> Int { ud.integer(forKey: K.total(c)) }

    static func today(_ c: CrewCounter) -> Int {
        lock.lock()
        defer { lock.unlock() }
        rollDay()
        return ud.integer(forKey: K.today(c))
    }

    static var lastTown: String { ud.string(forKey: K.lastTown) ?? "" }

    // MARK: XP and levels (level n starts at 100 * (n - 1)^1.5 XP: 2 at 100, 3 at 283, 4 at 520, 5 at 800, 10 at 2,700)

    static func xp(for worker: CrewWorker) -> Int { ud.integer(forKey: K.xp(worker)) }

    static func xpToReach(level n: Int) -> Int {
        guard n > 1 else { return 0 }
        return Int((100 * pow(Double(n - 1), 1.5)).rounded())
    }

    static func level(forXP points: Int) -> Int {
        var n = 1
        while n < 99 && points >= xpToReach(level: n + 1) { n += 1 }
        return n
    }

    static func level(for worker: CrewWorker) -> Int { level(forXP: xp(for: worker)) }

    static func progress(for worker: CrewWorker) -> CrewProgress {
        let x = xp(for: worker)
        let lv = level(forXP: x)
        return CrewProgress(xp: x, level: lv, base: xpToReach(level: lv), next: xpToReach(level: lv + 1))
    }

    static func callXP(_ outcome: String) -> Int {
        switch outcome.lowercased() {
        case "yes": return 300
        case "interested": return 80
        case "callback": return 40
        case "not_interested": return 15
        case "voicemail": return 14
        default: return 12
        }
    }

    // MARK: missions and streak

    static func missions() -> [CrewMission] {
        [
            CrewMission(id: "calls", title: "Log 5 calls", detail: "The real bottleneck. 20 a day is the goal.",
                        worker: .closer, symbol: "phone.fill", progress: today(.calls), goal: 5),
            CrewMission(id: "scout", title: "Scout 1 town", detail: "Send Scout to a town from the globe.",
                        worker: .scout, symbol: "scope", progress: today(.towns), goal: 1),
            CrewMission(id: "build", title: "Build 1 preview site", detail: "Tap Build their site on a hot business.",
                        worker: .builder, symbol: "hammer.fill", progress: today(.sites), goal: 1),
            CrewMission(id: "show", title: "Show 1 business their site", detail: "Walk in or text it. Seeing it sells it.",
                        worker: .closer, symbol: "eye.fill", progress: today(.pitches), goal: 1),
        ]
    }

    static var missionsDoneToday: Int { missions().filter(\.done).count }

    /// Consecutive days with at least one mission done (still alive until the end of tomorrow).
    static var streak: Int {
        let last = ud.integer(forKey: K.streakDay)
        guard last == dayKey(Date()) || last == dayKey(yesterday) else { return 0 }
        return ud.integer(forKey: K.streak)
    }

    static var bestStreak: Int { ud.integer(forKey: K.best) }

    private static func touchStreak() {
        let today = dayKey(Date())
        let last = ud.integer(forKey: K.streakDay)
        guard last != today else { return }
        let s = last == dayKey(yesterday) ? ud.integer(forKey: K.streak) + 1 : 1
        ud.set(s, forKey: K.streak)
        ud.set(today, forKey: K.streakDay)
        if s > ud.integer(forKey: K.best) { ud.set(s, forKey: K.best) }
    }

    private static var yesterday: Date {
        Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date().addingTimeInterval(-86_400)
    }

    static func dayKey(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    // MARK: level-up celebrations (the Crew screen shows each one once)

    static func takeUnseenLevelUp() -> (worker: CrewWorker, level: Int)? {
        lock.lock()
        defer { lock.unlock() }
        for w in CrewWorker.allCases {
            let lv = level(for: w)
            let seen = max(1, ud.integer(forKey: K.seen(w)))
            if lv > seen {
                ud.set(lv, forKey: K.seen(w))
                return (worker: w, level: lv)
            }
        }
        return nil
    }

    /// True right after record() leveled someone up (its sound already played).
    static var levelUpIsFresh: Bool { Date().timeIntervalSince1970 - ud.double(forKey: K.levelUpAt) < 4 }

    // MARK: helpers

    static func number(_ v: Any?) -> Int {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let s = v as? String, let d = Double(s) { return Int(d) }
        return 0
    }

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) " + (n == 1 ? one : (many ?? one + "s"))
    }
}

// MARK: - CrewView: the Crew screen

struct CrewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @State private var snap = CrewSnapshot.now()
    @State private var week: CrewWeek?
    @State private var weekNote = "Loading this week from Rose's PC…"
    @State private var celebrate: CrewWorker?
    @State private var celebrateLevel = 1
    @State private var logging = false

    init() {}

    var body: some View {
        ZStack {
            CrewBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    strip
                    CrewHeroCard(mission: hero, week: week, logging: logging) {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { logging.toggle() }
                    }
                    if logging {
                        CrewCallLogger()
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    sectionTitle("TODAY'S MISSIONS", "resets at midnight")
                    ForEach(snap.missions.filter { $0.id != "calls" }) { m in
                        CrewMissionRow(mission: m)
                    }
                    sectionTitle("YOUR CREW", "LV \(crewLevel) combined")
                    ForEach(CrewWorker.allCases) { w in
                        CrewWorkerCard(worker: w, snap: snap, week: week, weekNote: weekNote)
                    }
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)

            if let w = celebrate {
                CrewLevelUp(worker: w, level: celebrateLevel) { finishCelebration() }
                    .id(w)
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .orbitCrewChanged)) { _ in
            reload()
            Task { await loadWeek() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in reload() }
        .task { await loadWeek() }
    }

    private var hero: CrewMission {
        snap.missions.first { $0.id == "calls" }
            ?? CrewMission(id: "calls", title: "Log 5 calls", detail: "", worker: .closer, symbol: "phone.fill", progress: 0, goal: 5)
    }

    private var crewLevel: Int { CrewWorker.allCases.reduce(0) { $0 + snap.prog($1).level } }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HoloTitle("THE CREW", size: 30)
                Text("Four AI workers. They only level up when you do the real work.")
                    .font(.caption).foregroundStyle(Color.holoIce.opacity(0.65))
            }
            Spacer()
            if isPresented {
                VerticalsOrbClose(label: "Close the Crew") { dismiss() }
            }
        }
    }

    private var strip: some View {
        let allDone = snap.done == snap.missions.count
        return HStack(spacing: 10) {
            VStack(spacing: 3) {
                CrewFlame(streak: snap.streak, size: 22).frame(height: 26)
                Text("\(snap.streak)").font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(snap.streak > 0 ? Color.holoIce : Color.white.opacity(0.5))
                Text(snap.bestStreak > snap.streak ? "STREAK · BEST \(snap.bestStreak)" : "DAY STREAK")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1)
                    .foregroundStyle(Color.holoLilac.opacity(0.8)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .holoGlass(18, tint: .holoMagenta)

            VStack(spacing: 3) {
                Image(systemName: allDone ? "checkmark.seal.fill" : "target").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(allDone ? Color.holoIce : Color.holoBlue).frame(height: 26)
                Text("\(snap.done)/\(snap.missions.count)").font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(allDone ? Color.holoIce : Color.white)
                Text("MISSIONS TODAY").font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1)
                    .foregroundStyle(Color.holoLilac.opacity(0.8))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .holoGlass(18, tint: allDone ? Color.holoIce : Color.holoBlue)

            VStack(spacing: 3) {
                Image(systemName: "person.3.fill").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.holoLilac).frame(height: 26)
                Text("LV \(crewLevel)").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(Holo.title)
                Text("CREW POWER").font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1)
                    .foregroundStyle(Color.holoLilac.opacity(0.8))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .holoGlass(18, tint: .holoViolet)
        }
    }

    private func sectionTitle(_ t: String, _ sub: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            HoloLabel(t)
            Spacer()
            Text(sub).font(.caption2).foregroundStyle(Color.holoLilac.opacity(0.55))
        }
        .padding(.top, 6)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            HoloLabel("Lv(n) = 100 · (n − 1)^1.5 XP", tint: .holoLilac.opacity(0.7))
            Text("XP only comes from real work: scouting, building, calling, showing.")
                .font(.caption2).foregroundStyle(Color.holoIce.opacity(0.45)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    // MARK: data

    private func reload() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { snap = CrewSnapshot.now() }
        checkLevelUps()
    }

    private func checkLevelUps() {
        guard celebrate == nil, let up = CrewStats.takeUnseenLevelUp() else { return }
        celebrateLevel = up.level
        if !CrewStats.levelUpIsFresh {
            SoundFX.shared.play(.swell, volume: 0.9)
            Haptics.ignite()
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) { celebrate = up.worker }
    }

    private func finishCelebration() {
        withAnimation(.easeOut(duration: 0.35)) { celebrate = nil }
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            await MainActor.run { checkLevelUps() }
        }
    }

    private func loadWeek() async {
        do {
            let j = try await RoseAPI.json("/api/score", timeout: 15)
            let a = j["this"] as? [String: Any] ?? [:]
            let b = j["last"] as? [String: Any] ?? [:]
            let w = CrewWeek(calls: CrewStats.number(a["calls"]), lastCalls: CrewStats.number(b["calls"]),
                             talks: CrewStats.number(a["talks"]), meetings: CrewStats.number(a["meetings"]),
                             won: CrewStats.number(a["won"]))
            let empty = a.isEmpty && b.isEmpty
            await MainActor.run {
                if empty {
                    week = nil
                    weekNote = "Rose's PC has no call score for this week yet."
                } else {
                    week = w
                }
            }
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
            await MainActor.run {
                week = nil
                weekNote = msg
            }
        }
    }
}

// MARK: - CrewMissionsMini: one glass pill for the Home HUD (missions x/4 and the streak)

struct CrewMissionsMini: View {
    @State private var missions: [CrewMission] = CrewStats.missions()
    @State private var streak: Int = CrewStats.streak

    init() {}

    var body: some View {
        let done = missions.filter(\.done).count
        let all = done == missions.count
        HStack(spacing: 9) {
            CrewFlame(streak: streak, size: 14)
            Text("\(streak)").font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(streak > 0 ? Color.holoIce : Color.white.opacity(0.5))
            Rectangle().fill(Color.holoLilac.opacity(0.3)).frame(width: 1, height: 14)
            Text("MISSIONS").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.6)
                .foregroundStyle(Color.holoLilac.opacity(0.85))
            Text("\(done)/\(missions.count)").font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(all ? Color.holoIce : Color.holoLilac)
            HStack(spacing: 4) {
                ForEach(missions) { m in
                    Circle()
                        .fill(m.done ? AnyShapeStyle(RadialGradient(colors: [Color.white, m.worker.color], center: .center,
                                                                    startRadius: 0, endRadius: 3.5))
                              : AnyShapeStyle(Color.holoLilac.opacity(0.18)))
                        .frame(width: 6, height: 6)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .holoGlass(18, tint: all ? Color.holoIce : Color.holoViolet)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Crew missions: \(done) of \(missions.count) done today. Streak: \(streak) days.")
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .orbitCrewChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in reload() }
    }

    private func reload() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            missions = CrewStats.missions()
            streak = CrewStats.streak
        }
    }
}

// MARK: - Reusable pieces

/// A worker as a hologram (each worker has its own procedural look). `still` draws one frame and stops (the list
/// cards: four 30 fps canvases scrolling together cost frames); the level-up moment keeps it alive at 30 fps.
struct CrewHologram: View {
    let worker: CrewWorker
    var level: Int = 1
    var size: CGFloat = 88
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still || reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, sz in
                CrewHoloArt.draw(worker, level: level, t: t, ctx: &ctx, size: sz)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The streak flame in crystal fire (ice, lilac, magenta): a soft system pulse while the streak is alive, grey at 0.
/// No timeline and no shadow on the moving symbol (it also sits on the Home HUD over the live stage).
struct CrewFlame: View {
    let streak: Int
    var size: CGFloat = 22

    var body: some View {
        let lit = streak > 0
        let fire = LinearGradient(colors: [Color.holoIce, Color.holoLilac, Color.holoMagenta], startPoint: .top, endPoint: .bottom)
        let glow = RadialGradient(colors: [Color.holoMagenta.opacity(lit ? 0.45 : 0), Color.holoMagenta.opacity(0)],
                                  center: .center, startRadius: 1, endRadius: size)
        return Image(systemName: "flame.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(lit ? AnyShapeStyle(fire) : AnyShapeStyle(Color.white.opacity(0.3)))
            .symbolEffect(.pulse, isActive: lit)
            .background {
                Circle().fill(glow).frame(width: size * 2, height: size * 2)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Screen parts (this file only)

/// "Log 5 calls": the biggest card, pulsing until it's done.
private struct CrewHeroCard: View {
    let mission: CrewMission
    let week: CrewWeek?
    let logging: Bool
    var onLog: () -> Void
    @State private var pulse = false

    var body: some View {
        let done = mission.done
        let tint: Color = done ? .holoIce : .holoViolet
        let lit = pulse && !done
        let breathe: Animation = .easeInOut(duration: 1.2).repeatForever(autoreverses: true)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HoloLabel(done ? "Bottleneck broken today" : "Mission 1 · the bottleneck",
                          tint: done ? Color.holoIce : Color.holoMagenta)
                Spacer()
                Image(systemName: "bolt.fill").font(.caption).foregroundStyle(tint)
                    .opacity(lit ? 1 : 0.4)
                    .animation(breathe, value: pulse)
            }
            HStack(spacing: 16) {
                CrewSegmentRing(progress: mission.progress, goal: mission.goal, color: tint)
                    .frame(width: 98, height: 98)
                VStack(alignment: .leading, spacing: 6) {
                    Text(mission.title).font(.system(size: 26, weight: .light)).foregroundStyle(Holo.title)
                    Text(subline).font(.caption).foregroundStyle(Color.holoIce.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                    weekLine
                }
            }
            Button(action: onLog) {
                Label(logging ? "Hide the call log" : "Log a call", systemImage: logging ? "chevron.up" : "phone.fill.arrow.up.right")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .verticalsCrystalCapsule()
            }
            .buttonStyle(PressScale())
        }
        .padding(18)
        .background(RadialGradient(colors: [tint.opacity(0.22), Color.clear], center: .topLeading, startRadius: 0, endRadius: 320),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .holoGlass(26, tint: tint)
        .overlay {
            // the breathing rim: an opacity animation on a stroke (the old animated shadow redrew the card every frame)
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(tint, lineWidth: 1.4)
                .opacity(done ? 0.35 : (lit ? 0.95 : 0.2))
                .animation(breathe, value: pulse)
                .allowsHitTesting(false)
        }
        .onAppear { pulse = true }
    }

    private var subline: String {
        if mission.done { return "\(mission.progress) logged today. 20 a day is the real goal: keep dialing." }
        let left = max(0, mission.goal - mission.progress)
        return "\(left) to go today. Every YES is a $500+ site. 20 calls a day is the goal."
    }

    @ViewBuilder private var weekLine: some View {
        if let w = week {
            let up = w.calls >= w.lastCalls
            HStack(spacing: 5) {
                Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                Text("\(w.calls) this week · \(w.lastCalls) last week")
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(w.calls == 0 ? Color.orbitHot : (up ? Color.orbitGood : Color.orbitWarm))
        }
    }
}

/// A ring cut into one segment per step (5 for the calls mission).
private struct CrewSegmentRing: View {
    let progress: Int
    let goal: Int
    let color: Color

    var body: some View {
        let n = max(goal, 1)
        ZStack {
            ForEach(0..<n, id: \.self) { i in
                let from = CGFloat(i) / CGFloat(n) + 0.03
                let to = CGFloat(i + 1) / CGFloat(n) - 0.03
                Circle()
                    .trim(from: from, to: to)
                    .stroke(i < progress ? color.opacity(0.25) : Color.clear, style: StrokeStyle(lineWidth: 17, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle()
                    .trim(from: from, to: to)
                    .stroke(i < progress ? color : Color.holoViolet.opacity(0.18), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Circle()
                .fill(Holo.orbFill(color))
                .padding(16)
            Circle()
                .strokeBorder(Holo.rim, lineWidth: 0.8)
                .padding(16)
            VStack(spacing: 0) {
                Text("\(min(progress, 999))").font(.system(size: 32, weight: .light, design: .rounded)).foregroundStyle(.white)
                Text("OF \(goal)").font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(1.2)
                    .foregroundStyle(Color.holoLilac.opacity(0.85))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: progress)
    }
}

private struct CrewMissionRow: View {
    let mission: CrewMission

    var body: some View {
        let c = mission.worker.color
        let done = mission.done
        let halo = RadialGradient(colors: [c.opacity(done ? 0.5 : 0), c.opacity(0)], center: .center, startRadius: 8, endRadius: 30)
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(halo).frame(width: 58, height: 58)
                Circle().fill(Holo.orbFill(c, active: done)).frame(width: 38, height: 38)
                Circle().strokeBorder(Holo.rim, lineWidth: 0.8).frame(width: 38, height: 38)
                Image(systemName: done ? "checkmark" : mission.symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(done ? Color.white : c)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(mission.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(mission.detail).font(.caption2).foregroundStyle(Color.holoIce.opacity(0.6)).lineLimit(2)
            }
            Spacer(minLength: 6)
            Text(done ? "DONE" : "\(mission.progress)/\(mission.goal)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1)
                .foregroundStyle(done ? Color.holoIce : Color.holoLilac.opacity(0.75))
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(done ? Color.holoIce : Color.holoLilac.opacity(0.3))
                .symbolEffect(.bounce, value: done)
        }
        .padding(12)
        .holoGlass(18, tint: done ? Color.holoIce : c)
        .animation(.spring(response: 0.45, dampingFraction: 0.6), value: done)
    }
}

private struct CrewWorkerCard: View {
    let worker: CrewWorker
    let snap: CrewSnapshot
    let week: CrewWeek?
    let weekNote: String

    var body: some View {
        let p = snap.prog(worker)
        let c = worker.color
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().stroke(Color.holoViolet.opacity(0.16), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: CGFloat(p.fraction))
                    .stroke(c.opacity(0.25), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle()
                    .trim(from: 0, to: CGFloat(p.fraction))
                    .stroke(c, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                CrewHologram(worker: worker, level: p.level, size: 84, still: true)
            }
            .frame(width: 96, height: 96)
            .animation(.easeOut(duration: 0.9), value: p.fraction)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: worker.symbol).font(.caption.weight(.bold)).foregroundStyle(c)
                    Text(worker.name).font(.system(size: 15, weight: .light)).tracking(3).foregroundStyle(Holo.title)
                    Spacer(minLength: 4)
                    CrewLevelBadge(level: p.level, color: c)
                }
                Text(worker.role).font(.caption).foregroundStyle(Color.holoIce.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)
                CrewXPBar(fraction: p.fraction, color: c)
                HStack {
                    Text("\(p.xp) XP").font(.caption2.weight(.bold)).foregroundStyle(c)
                    Spacer()
                    Text("\(max(0, p.next - p.xp)) to LV \(p.level + 1)").font(.caption2).foregroundStyle(Color.holoLilac.opacity(0.6))
                }
                Text(worker.stat(snap)).font(.caption2).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if worker == .closer {
                    closerWeek
                }
                Text(worker.earns).font(.system(size: 10, weight: .regular, design: .monospaced)).foregroundStyle(c.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .holoGlass(22, tint: c)
    }

    /// Real calls this week vs last week, from Rose's PC.
    @ViewBuilder private var closerWeek: some View {
        if let w = week {
            let up = w.calls >= w.lastCalls
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    Text("This week \(w.calls) calls · last week \(w.lastCalls)")
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(w.calls == 0 ? Color.orbitHot : (up ? Color.orbitGood : Color.orbitWarm))
                Text("\(w.talks) talks · \(w.meetings) meetings · \(w.won) won this week")
                    .font(.caption2).foregroundStyle(.white.opacity(0.55))
            }
        } else {
            Text(weekNote).font(.caption2).foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct CrewLevelBadge: View {
    let level: Int
    let color: Color

    var body: some View {
        Text("LV \(level)")
            .font(.system(size: 11, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(LinearGradient(colors: [color.opacity(0.75), color.opacity(0.3)],
                                                      startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().strokeBorder(Holo.rim, lineWidth: 0.7))
    }
}

private struct CrewXPBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.holoViolet.opacity(0.16))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.45), color, Color.white], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, g.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.9), value: fraction)
    }
}

// MARK: - Call log: the Closer's mission, right here (POST /api/call)

private struct CrewOutcome: Identifiable {
    let id: String
    let label: String
    let symbol: String
    let color: Color

    static let all: [CrewOutcome] = [
        CrewOutcome(id: "no_answer", label: "No answer", symbol: "phone.down.fill", color: Color.white.opacity(0.6)),
        CrewOutcome(id: "voicemail", label: "Voicemail", symbol: "recordingtape", color: Color.holoBlue),
        CrewOutcome(id: "callback", label: "Call back", symbol: "arrow.uturn.backward", color: Color.holoLilac),
        CrewOutcome(id: "not_interested", label: "Not interested", symbol: "hand.raised.fill", color: Color.white.opacity(0.45)),
        CrewOutcome(id: "interested", label: "Interested", symbol: "star.fill", color: Color.holoIce),
        CrewOutcome(id: "yes", label: "YES", symbol: "dollarsign.circle.fill", color: Color.roseGold),
    ]
}

/// UWW's real products and pay links (shown right after a YES).
private struct CrewPayLink: Identifiable {
    let id: String
    let price: String
    let label: String
    let url: String

    var message: String {
        "Thanks for saying yes! Here's the secure pay link for your \(label) from Umpqua Web Works. Questions: 541-315-5627."
    }

    static let all: [CrewPayLink] = [
        CrewPayLink(id: "onetime", price: "$500", label: "Starter Site", url: "https://umpquawebworks.com/?buy=onetime"),
        CrewPayLink(id: "starter", price: "$700 + $79/mo", label: "Business Site ($350 deposit)", url: "https://umpquawebworks.com/?buy=starter"),
        CrewPayLink(id: "pro", price: "$1,500", label: "Pro Site", url: "https://umpquawebworks.com/?buy=pro"),
        CrewPayLink(id: "gbp", price: "$149", label: "Google Profile Setup", url: "https://umpquawebworks.com/?buy=gbp"),
    ]
}

private struct CrewCallLogger: View {
    @State private var leads: [Lead] = []
    @State private var loading = true
    @State private var name = ""
    @State private var phone = ""
    @State private var sending: String?
    @State private var note: String?
    @State private var wonYes = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HoloLabel("Who did you call?")
            if loading {
                HStack(spacing: 8) {
                    ProgressView().tint(Color.holoLilac)
                    Text("Pulling your hottest leads…").font(.caption).foregroundStyle(Color.holoIce.opacity(0.65))
                }
            } else if !leads.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(leads) { l in
                            Button { pick(l) } label: { leadChip(l) }
                                .buttonStyle(PressScale())
                        }
                    }
                }
            }
            TextField("", text: $name, prompt: Text("Business name, as it is in the pipeline").foregroundColor(.white.opacity(0.4)))
                .foregroundStyle(.white)
                .focused($typing)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { typing = false }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .holoGlass(14, tint: .holoViolet)
            if !phone.isEmpty, let u = URL(string: "tel:" + phone.filter { $0.isNumber || $0 == "+" }) {
                Link(destination: u) {
                    Label("Call \(phone)", systemImage: "phone.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .verticalsCrystalCapsule(.holoBlue)
                }
            }
            HoloLabel("How did it go?")
                .padding(.top, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(CrewOutcome.all) { o in
                    Button { send(o) } label: { outcomeLabel(o) }
                        .buttonStyle(PressScale())
                        .disabled(sending != nil)
                }
            }
            if let n = note {
                Text(n).font(.footnote).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            if wonYes {
                payLinks
            }
        }
        .padding(16)
        .holoGlass(22, tint: .holoViolet)
        .task { await loadLeads() }
    }

    private func leadChip(_ l: Lead) -> some View {
        let on = name == l.name
        let chip = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let fill = LinearGradient(colors: [Color.holoViolet.opacity(on ? 0.7 : 0.12), Color.holoBlue.opacity(on ? 0.5 : 0.04)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        return VStack(alignment: .leading, spacing: 2) {
            Text(l.name).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            Text([l.trade, l.city].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption2).foregroundStyle(Color.holoIce.opacity(on ? 0.85 : 0.55)).lineLimit(1)
        }
        .frame(maxWidth: 170, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(fill, in: chip)
        .overlay(chip.strokeBorder(on ? AnyShapeStyle(Holo.rim) : AnyShapeStyle(Color.holoLilac.opacity(0.15)), lineWidth: 0.8))
    }

    private func outcomeLabel(_ o: CrewOutcome) -> some View {
        let yes = o.id == "yes"
        return VStack(spacing: 5) {
            ZStack {
                if sending == o.id {
                    ProgressView().tint(yes ? Color.black : o.color)
                } else {
                    Image(systemName: o.symbol).font(.system(size: 17, weight: .semibold))
                }
            }
            .frame(height: 20)
            Text(o.label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(yes ? Color.black : o.color)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(yes ? AnyShapeStyle(LinearGradient(colors: [MoneyGold.light, Color.roseGold], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Color.holoViolet.opacity(0.1)),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(yes ? AnyShapeStyle(Holo.rim) : AnyShapeStyle(Color.holoLilac.opacity(0.18)), lineWidth: 0.8))
    }

    private var payLinks: some View {
        VStack(alignment: .leading, spacing: 8) {
            HoloLabel("Send the pay link", tint: .roseGold)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CrewPayLink.all) { p in
                        if let u = URL(string: p.url) {
                            ShareLink(item: u, message: Text(p.message)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.price).font(.headline).foregroundStyle(.black)
                                    Text(p.label).font(.caption2.weight(.semibold)).foregroundStyle(Color.black.opacity(0.7))
                                }
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(Color.roseGold, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
        .transition(.opacity)
    }

    private func pick(_ l: Lead) {
        Haptics.select()
        name = l.name
        phone = l.phone
        typing = false
    }

    private func loadLeads() async {
        let j = try? await RoseAPI.json("/api/pipeline?all=1", timeout: 20)
        var out: [Lead] = (j?["hot"] as? [[String: Any]] ?? []).map(Lead.init)
        for col in (j?["columns"] as? [[String: Any]] ?? []) {
            let stage = col["stage"] as? String ?? ""
            if ["won", "lost", "not_fit"].contains(stage) { continue }
            for d in (col["leads"] as? [[String: Any]] ?? []) {
                let n = d["name"] as? String ?? ""
                if n.isEmpty || out.contains(where: { $0.name == n }) { continue }
                out.append(Lead(d))
            }
        }
        let picked = Array(out.prefix(14))
        await MainActor.run {
            leads = picked
            loading = false
        }
    }

    private func send(_ o: CrewOutcome) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else {
            note = "Pick a lead above or type the business name first."
            Haptics.select()
            return
        }
        sending = o.id
        typing = false
        Haptics.tap()
        Task {
            let j = try? await RoseAPI.json("/api/call", body: ["name": n, "outcome": o.id, "note": "Logged from ORBIT Crew"], timeout: 20)
            await MainActor.run {
                sending = nil
                if let j, (j["ok"] as? Bool) == true {
                    CrewStats.record(.callLogged(outcome: o.id))
                    if o.id == "yes" {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { wonYes = true }
                        note = "YES logged for \(n). Send the pay link while they're excited."
                        SoundFX.shared.play(.coin)
                    } else {
                        note = "Logged: \(o.label) with \(n). Next call."
                        SoundFX.shared.play(.success, volume: 0.6)
                    }
                    name = ""
                    phone = ""
                } else {
                    note = (j?["error"] as? String) ?? "Rose's PC didn't answer. The call wasn't logged."
                    SoundFX.shared.play(.stop, volume: 0.5)
                }
            }
        }
    }
}

// MARK: - Level-up moment

private struct CrewLevelUp: View {
    let worker: CrewWorker
    let level: Int
    var close: () -> Void
    @State private var shown = false
    @State private var closed = false
    @State private var start = Date()

    var body: some View {
        ZStack {
            Color.holoVoid.opacity(0.86).ignoresSafeArea()
            RadialGradient(colors: [worker.color.opacity(0.28), worker.color.opacity(0)], center: UnitPoint(x: 0.5, y: 0.4),
                           startRadius: 10, endRadius: 400)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                let e = CGFloat(tl.date.timeIntervalSince(start))
                Canvas { ctx, size in
                    CrewHoloArt.burst(ctx: &ctx, size: size, color: worker.color, e: e)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 14) {
                CrewHologram(worker: worker, level: level, size: 210)
                // springs in: no shadow on the moving title, the light behind it is the still gradient above
                Text("LEVEL UP")
                    .font(.system(size: 38, weight: .ultraLight)).tracking(14)
                    .foregroundStyle(Holo.title)
                HoloLabel("\(worker.name) · level \(level)", tint: worker.color)
                Text(worker.levelLine)
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(Color.holoIce.opacity(0.8))
                    .padding(.horizontal, 40)
                Text("Tap to continue").font(.caption2).foregroundStyle(Color.holoLilac.opacity(0.55)).padding(.top, 8)
            }
            .scaleEffect(shown ? 1 : 0.5)
            .opacity(shown ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .onAppear {
            start = Date()
            withAnimation(.spring(response: 0.55, dampingFraction: 0.62)) { shown = true }
        }
        .task {
            do { try await Task.sleep(nanoseconds: 3_400_000_000) } catch { return }
            finish()
        }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        close()
    }
}

// MARK: - Backdrop: the still holo stage with the neural sphere (ORBIT HOLO)

private struct CrewBackdrop: View {
    var body: some View {
        VerticalsStage(hero: .brain, tint: .holoViolet)
    }
}

// MARK: - The holograms, drawn procedurally (additive light, glow strokes, a scanline sweep)

private enum CrewHoloArt {
    static let tau: CGFloat = .pi * 2

    /// The faint equations floating behind the Crew screen (text, x and y as fractions of the screen).
    static let equations: [(String, CGFloat, CGFloat)] = [
        ("Lv(n) = 100·(n−1)^1.5", 0.70, 0.10),
        ("$ = calls × p(yes) × 500", 0.26, 0.32),
        ("streak(t+1) = streak(t) + 1", 0.68, 0.53),
        ("Σ missions = 4", 0.20, 0.71),
        ("p(yes) ↑ every call", 0.72, 0.88),
    ]

    static func draw(_ w: CrewWorker, level: Int, t: Double, ctx: inout GraphicsContext, size: CGSize) {
        let s = CGFloat(t.truncatingRemainder(dividingBy: 3600))
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r: CGFloat = min(size.width, size.height) / 2
        let col = w.color
        let lv = max(1, min(level, 12))
        ctx.fill(circle(c, r), with: .radialGradient(Gradient(colors: [col.opacity(0.30), col.opacity(0.07), Color.clear]),
                                                     center: c, startRadius: 0, endRadius: r))
        ctx.blendMode = .plusLighter
        switch w {
        case .scout: scout(ctx, c, r, col, s, lv)
        case .builder: builder(ctx, c, r, col, s, lv)
        case .closer: closer(ctx, c, r, col, s, lv)
        case .analyst: analyst(ctx, c, r, col, s, lv)
        }
        var g = ctx
        g.clip(to: circle(c, r * 0.97))
        scan(g, size, col, s)
    }

    /// Radar: rings, a sweeping beam with a fading trail, blips that light up as the beam passes (red = hot).
    static func scout(_ ctx: GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ col: Color, _ t: CGFloat, _ lv: Int) {
        for i in 0..<3 {
            let rr: CGFloat = r * (0.3 + 0.27 * CGFloat(i))
            glow(ctx, circle(c, rr), col.opacity(0.6), 0.7)
        }
        var cross = Path()
        cross.move(to: CGPoint(x: c.x - r * 0.88, y: c.y))
        cross.addLine(to: CGPoint(x: c.x + r * 0.88, y: c.y))
        cross.move(to: CGPoint(x: c.x, y: c.y - r * 0.88))
        cross.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.88))
        ctx.stroke(cross, with: .color(col.opacity(0.22)), lineWidth: 0.6)

        let a: CGFloat = (t * 2.3).truncatingRemainder(dividingBy: tau)
        let reach: CGFloat = r * 0.84
        for k in 0..<9 {
            let a1: CGFloat = a - CGFloat(k) * 0.1
            let a0: CGFloat = a1 - 0.1
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(center: c, radius: reach, startAngle: .radians(Double(a0)), endAngle: .radians(Double(a1)), clockwise: false)
            wedge.closeSubpath()
            let fade: Double = 0.3 * (1 - Double(k) / 9)
            ctx.fill(wedge, with: .color(col.opacity(fade)))
        }
        var beam = Path()
        beam.move(to: c)
        beam.addLine(to: pt(c, reach, a))
        glow(ctx, beam, col, 1.2)

        for i in 0..<(4 + lv) {
            let fi = CGFloat(i)
            let ba: CGFloat = (fi * 2.39996).truncatingRemainder(dividingBy: tau)
            let bd: CGFloat = r * (0.2 + 0.62 * hash(fi * 1.37 + 0.5))
            var d: CGFloat = (a - ba).truncatingRemainder(dividingBy: tau)
            if d < 0 { d += tau }
            let lit = Double(max(0, 1 - d / 2.4))
            let hot = i % 3 == 0
            dot(ctx, pt(c, bd, ba), hot ? 2.6 : 1.8, hot ? Color.orbitHot : col, 0.25 + 0.75 * lit)
        }

        var ticks = Path()
        for i in 0..<36 {
            let frac: CGFloat = CGFloat(i) / 36
            let ta: CGFloat = frac * tau - t * 0.12
            let inner: CGFloat = i % 3 == 0 ? r * 0.88 : r * 0.92
            ticks.move(to: pt(c, inner, ta))
            ticks.addLine(to: pt(c, r * 0.96, ta))
        }
        ctx.stroke(ticks, with: .color(col.opacity(0.45)), lineWidth: 0.8)
    }

    /// Builder: a turning wireframe cube over a blueprint floor, a counter-rotating hex frame, sparks rising.
    static func builder(_ ctx: GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ col: Color, _ t: CGFloat, _ lv: Int) {
        let floorY: CGFloat = c.y + r * 0.6
        for i in 0..<3 {
            let w: CGFloat = r * (0.5 + 0.3 * CGFloat(i))
            let h: CGFloat = w * 0.22
            let rect = CGRect(x: c.x - w, y: floorY - h, width: w * 2, height: h * 2)
            let o: Double = 0.35 - 0.08 * Double(i)
            ctx.stroke(Path(ellipseIn: rect), with: .color(col.opacity(o)), lineWidth: 0.8)
        }

        var hex = Path()
        for i in 0...6 {
            let ha: CGFloat = CGFloat(i) * tau / 6 - t * 0.35
            let p = pt(c, r * 0.86, ha)
            if i == 0 { hex.move(to: p) } else { hex.addLine(to: p) }
        }
        glow(ctx, hex, col.opacity(0.55), 0.8)

        let ay: CGFloat = t * 0.9
        let ax: CGFloat = 0.5 + 0.25 * sin(t * 0.45)
        let side: CGFloat = r * 0.34
        var v: [CGPoint] = []
        for i in 0..<8 {
            let x: CGFloat = (i & 1) == 0 ? -1 : 1
            let y: CGFloat = (i & 2) == 0 ? -1 : 1
            let z: CGFloat = (i & 4) == 0 ? -1 : 1
            let x1: CGFloat = x * cos(ay) + z * sin(ay)
            let z1: CGFloat = z * cos(ay) - x * sin(ay)
            let y2: CGFloat = y * cos(ax) - z1 * sin(ax)
            let z2: CGFloat = y * sin(ax) + z1 * cos(ax)
            let k: CGFloat = 4 / (4 + z2)
            v.append(CGPoint(x: c.x + x1 * side * k, y: c.y - r * 0.05 + y2 * side * k))
        }
        let edges: [(Int, Int)] = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        var cube = Path()
        for e in edges {
            cube.move(to: v[e.0])
            cube.addLine(to: v[e.1])
        }
        glow(ctx, cube, col, 1.1)
        for p in v { dot(ctx, p, 1.8, Color.white, 0.9) }

        for i in 0..<(3 + lv) {
            let fi = CGFloat(i)
            let ph: CGFloat = (t * 0.55 + hash(fi * 2.7)).truncatingRemainder(dividingBy: 1)
            let x: CGFloat = c.x + (hash(fi * 5.1) - 0.5) * r * 1.1
            let y: CGFloat = floorY - ph * r * 1.25
            dot(ctx, CGPoint(x: x, y: y), 1.5, col, Double(1 - ph))
        }
    }

    /// Closer: a beating gold core with "$", signal rings going out, deals orbiting on tilted paths.
    static func closer(_ ctx: GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ col: Color, _ t: CGFloat, _ lv: Int) {
        for i in 0..<3 {
            let k: CGFloat = (t * 0.45 + CGFloat(i) / 3).truncatingRemainder(dividingBy: 1)
            let rr: CGFloat = r * (0.22 + 0.7 * k)
            let o = Double(0.5 * (1 - k))
            ctx.stroke(circle(c, rr), with: .color(col.opacity(o)), lineWidth: 1.2)
        }
        let per = 1 + lv / 4
        let rx: CGFloat = r * 0.8
        let ry: CGFloat = r * 0.27
        for i in 0..<3 {
            let tilt: CGFloat = CGFloat(i) * tau / 6 + 0.35
            let tf = CGAffineTransform(rotationAngle: tilt).concatenating(CGAffineTransform(translationX: c.x, y: c.y))
            let ring = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)).applying(tf)
            ctx.stroke(ring, with: .color(col.opacity(0.32)), lineWidth: 0.8)
            let speed: CGFloat = 1.1 + CGFloat(i) * 0.3
            for j in 0..<per {
                let spread: CGFloat = CGFloat(j) * tau / CGFloat(per)
                let th: CGFloat = t * speed + spread + CGFloat(i)
                for tr in 0..<5 {
                    let back: CGFloat = th - CGFloat(tr) * 0.08
                    let q = CGPoint(x: rx * cos(back), y: ry * sin(back)).applying(tf)
                    let dr: CGFloat = 2.4 - CGFloat(tr) * 0.35
                    dot(ctx, q, dr, tr == 0 ? Color.white : col, 1 - Double(tr) * 0.18)
                }
            }
        }
        let beat: CGFloat = 1 + 0.07 * sin(t * 5.4)
        let cr: CGFloat = r * 0.21 * beat
        ctx.fill(circle(c, cr * 2.3), with: .radialGradient(Gradient(colors: [col.opacity(0.55), Color.clear]),
                                                           center: c, startRadius: 0, endRadius: cr * 2.3))
        ctx.fill(circle(c, cr), with: .radialGradient(Gradient(colors: [Color.white, col, col.opacity(0.7)]),
                                                      center: c, startRadius: 0, endRadius: cr))
        var g = ctx
        g.blendMode = .normal
        let sign = Text("$").font(.system(size: cr * 1.3, weight: .heavy, design: .rounded)).foregroundColor(Color.black.opacity(0.72))
        g.draw(sign, at: c)
    }

    /// Analyst: a small neural net with signals running along its links, ringed by a live equalizer.
    static func analyst(_ ctx: GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ col: Color, _ t: CGFloat, _ lv: Int) {
        let bars = 30
        var eq = Path()
        for i in 0..<bars {
            let frac: CGFloat = CGFloat(i) / CGFloat(bars)
            let a: CGFloat = frac * tau + t * 0.15
            let wave: CGFloat = abs(sin(t * 1.8 + CGFloat(i) * 0.7))
            let h: CGFloat = r * (0.05 + 0.13 * wave)
            eq.move(to: pt(c, r * 0.76, a))
            eq.addLine(to: pt(c, r * 0.76 + h, a))
        }
        ctx.stroke(eq, with: .color(col.opacity(0.7)), lineWidth: 1.6)

        for i in 0..<3 {
            let a0: CGFloat = CGFloat(i) * tau / 3 - t * 0.5
            let a1: CGFloat = a0 + 1.3
            var arc = Path()
            arc.addArc(center: c, radius: r * 0.66, startAngle: .radians(Double(a0)), endAngle: .radians(Double(a1)), clockwise: false)
            glow(ctx, arc, col.opacity(0.6), 0.8)
        }

        let layers: [Int] = [3, 4, 3]
        var nodes: [[CGPoint]] = []
        for (li, n) in layers.enumerated() {
            let x: CGFloat = c.x + (CGFloat(li) - 1) * r * 0.4
            var column: [CGPoint] = []
            for j in 0..<n {
                let off: CGFloat = CGFloat(j) - CGFloat(n - 1) / 2
                let wob: CGFloat = 1.6 * sin(t * 1.3 + CGFloat(li * 3 + j))
                column.append(CGPoint(x: x, y: c.y + off * r * 0.28 + wob))
            }
            nodes.append(column)
        }
        let speed: CGFloat = 0.6 + 0.05 * CGFloat(lv)
        var links = Path()
        for li in 0..<(nodes.count - 1) {
            for (ai, a) in nodes[li].enumerated() {
                for (bi, b) in nodes[li + 1].enumerated() {
                    links.move(to: a)
                    links.addLine(to: b)
                    let seed = CGFloat(li * 13 + ai * 5 + bi * 7)
                    let ph: CGFloat = (t * speed + hash(seed)).truncatingRemainder(dividingBy: 1)
                    let q = CGPoint(x: a.x + (b.x - a.x) * ph, y: a.y + (b.y - a.y) * ph)
                    dot(ctx, q, 1.3, Color.white, Double(sin(ph * .pi)) * 0.9)
                }
            }
        }
        ctx.stroke(links, with: .color(col.opacity(0.22)), lineWidth: 0.7)
        for column in nodes {
            for p in column {
                let flick = Double(0.55 + 0.45 * abs(sin(t * 2.1 + p.y * 0.3)))
                dot(ctx, p, 2.6, col, flick)
            }
        }
    }

    /// Hologram scanlines plus one bright band rolling down.
    static func scan(_ ctx: GraphicsContext, _ size: CGSize, _ col: Color, _ t: CGFloat) {
        var lines = Path()
        var y: CGFloat = 0
        while y < size.height {
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y))
            y += 3
        }
        ctx.stroke(lines, with: .color(col.opacity(0.06)), lineWidth: 0.5)
        let roll: CGFloat = (t * 0.4).truncatingRemainder(dividingBy: 1)
        let by: CGFloat = roll * (size.height + 24) - 12
        let band = CGRect(x: 0, y: by - 8, width: size.width, height: 16)
        ctx.fill(Path(band), with: .linearGradient(Gradient(colors: [Color.clear, col.opacity(0.22), Color.clear]),
                                                   startPoint: CGPoint(x: 0, y: band.minY), endPoint: CGPoint(x: 0, y: band.maxY)))
    }

    /// Level-up: light rays, shock rings and sparks bursting from the hologram.
    static func burst(ctx: inout GraphicsContext, size: CGSize, color: Color, e: CGFloat) {
        let c = CGPoint(x: size.width / 2, y: size.height * 0.4)
        let reach: CGFloat = max(size.width, size.height)
        ctx.blendMode = .plusLighter
        let grow: CGFloat = min(1, e / 0.9)
        let fade = Double(max(0, 1 - e / 3.4))
        let rays = 28
        for i in 0..<rays {
            let base: CGFloat = CGFloat(i) / CGFloat(rays)
            let a: CGFloat = base * tau + e * 0.25
            let jitter: CGFloat = 0.35 + 0.65 * hash(CGFloat(i) * 3.1)
            let len: CGFloat = jitter * reach * 0.7 * grow
            var p = Path()
            p.move(to: pt(c, 70, a))
            p.addLine(to: pt(c, 70 + len, a))
            ctx.stroke(p, with: .color(color.opacity(0.28 * fade)), lineWidth: 2.5)
        }
        for k in 0..<3 {
            let raw: CGFloat = (e - CGFloat(k) * 0.25) / 1.4
            let kk: CGFloat = min(1, max(0, raw))
            let rr: CGFloat = 60 + kk * reach * 0.6
            let o = Double(0.6 * (1 - kk))
            ctx.stroke(circle(c, rr), with: .color(color.opacity(o)), lineWidth: 2)
        }
        for i in 0..<40 {
            let fi = CGFloat(i)
            let a: CGFloat = hash(fi * 7.7) * tau
            let sp: CGFloat = 120 + hash(fi * 1.3) * 260
            let d: CGFloat = sp * min(e, 2.5)
            dot(ctx, pt(c, 40 + d, a + e * 0.1), 1.6, i % 3 == 0 ? Color.white : color, fade)
        }
    }

    // MARK: helpers

    static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    static func pt(_ c: CGPoint, _ r: CGFloat, _ a: CGFloat) -> CGPoint {
        CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
    }

    /// Stable pseudo-random 0..<1 from a seed.
    static func hash(_ x: CGFloat) -> CGFloat {
        let s: CGFloat = sin(x * 12.9898) * 43758.5453
        return s - s.rounded(.down)
    }

    static func glow(_ ctx: GraphicsContext, _ p: Path, _ col: Color, _ w: CGFloat) {
        ctx.stroke(p, with: .color(col.opacity(0.14)), lineWidth: w * 5)
        ctx.stroke(p, with: .color(col.opacity(0.32)), lineWidth: w * 2.2)
        ctx.stroke(p, with: .color(col), lineWidth: w)
    }

    static func dot(_ ctx: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ col: Color, _ a: Double) {
        let o = max(0, min(1, a))
        ctx.fill(circle(p, r * 2.6), with: .color(col.opacity(0.2 * o)))
        ctx.fill(circle(p, r), with: .color(col.opacity(o)))
    }
}
