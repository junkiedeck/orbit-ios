import SwiftUI

// ORBIT 3.0 #21 The Lock-In: a daily deal with yourself, kept by Rose's PC. Until today's calls are logged, the games
// and sites you picked stay shut on the PC; the call that meets the deal opens everything until midnight. Tightening
// the deal starts at once; loosening it (fewer calls, less blocked, or off) waits 24 hours. Set here, shown on Power
// Hour's start screen. The PC side is jarvisx/orbit_lockin.py (GET/POST /api/orbit/lockin).

struct LockInDeal: Equatable {
    var on = false
    var calls = 10
    var apps: [String] = []
    var sites: [String] = []

    init() {}

    init(_ j: [String: Any]?) {
        guard let j else { return }
        on = EarsAPI.flag(j["on"])
        let n = Int(EarsAPI.num(j["calls"]))
        calls = n > 0 ? min(n, 100) : 10
        apps = ((j["apps"] as? [Any]) ?? []).map { EarsAPI.str($0) }.filter { !$0.isEmpty }
        sites = ((j["sites"] as? [Any]) ?? []).map { EarsAPI.str($0) }.filter { !$0.isEmpty }
    }

    var body: [String: Any] { ["on": on, "calls": calls, "apps": apps, "sites": sites] }

    /// The PC's rule: asking at least as much in every way starts now; anything looser waits 24 hours.
    func startsNow(from old: LockInDeal) -> Bool {
        if !old.on { return true }
        if !on { return false }
        return calls >= old.calls && Set(apps).isSuperset(of: old.apps) && Set(sites).isSuperset(of: old.sites)
    }

    /// "Steam, youtube.com and 2 more"
    var what: String {
        let names: [String] = apps.map { $0.hasSuffix(".exe") ? String($0.dropLast(4)) : $0 } + sites
        guard !names.isEmpty else { return "nothing" }
        let head: String = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? head + " and \(names.count - 3) more" : head
    }
}

struct LockInStatus: Equatable {
    var deal = LockInDeal()
    var done = 0
    var left = 0
    var locked = false
    var readable = true
    var sitesOK = true                                   // false until Windows lets Rose's PC change Brave's settings
    var pending: LockInDeal? = nil
    var pendingHours: Double = 0
    var closedToday = 0
    var say = ""

    init() {}

    init(_ j: [String: Any]) {
        deal = LockInDeal(j)
        done = Int(EarsAPI.num(j["done"]))
        left = Int(EarsAPI.num(j["left"]))
        locked = EarsAPI.flag(j["locked"])
        readable = j["readable"] == nil || EarsAPI.flag(j["readable"])
        sitesOK = j["sites_ok"] == nil || EarsAPI.flag(j["sites_ok"])
        if let p = j["pending"] as? [String: Any], let d = p["deal"] as? [String: Any] {
            pending = LockInDeal(d)
            pendingHours = EarsAPI.num(p["hours"])
        }
        closedToday = Int(EarsAPI.num(j["closed_today"]))
        say = EarsAPI.str(j["say"])
    }
}

@MainActor
final class LockInModel: ObservableObject {
    @Published private(set) var status: LockInStatus? = nil
    @Published private(set) var problem: String? = nil
    @Published private(set) var note: String? = nil
    @Published private(set) var busy = false

    func load() async {
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/lockin", timeout: 12)
            if EarsAPI.flag(j["ok"]) {
                status = LockInStatus(j)
                problem = nil
            } else {
                problem = Self.reason(j)
            }
        } catch {
            problem = "Couldn't reach Rose's PC. The Lock-In lives there."
        }
    }

    /// Sends the deal; true when the PC took it (its note says whether it starts now or in 24 hours).
    func save(_ deal: LockInDeal) async -> Bool {
        await send(["op": "set", "deal": deal.body])
    }

    /// Keeps the current deal: drops a change that's waiting out its 24 hours.
    func keepCurrent() async {
        _ = await send(["op": "cancel"])
    }

    private func send(_ body: [String: Any]) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let j: [String: Any] = try await RoseAPI.json("/api/orbit/lockin", body: body, timeout: 15)
            guard EarsAPI.flag(j["ok"]) else {
                problem = Self.reason(j)
                return false
            }
            status = LockInStatus(j)
            note = EarsAPI.str(j["note"]).isEmpty ? nil : EarsAPI.str(j["note"])
            problem = nil
            return true
        } catch {
            problem = "Couldn't reach Rose's PC. Nothing changed."
            return false
        }
    }

    private static func reason(_ j: [String: Any]) -> String {
        let e: String = EarsAPI.str(j["error"])
        return e.isEmpty ? "Rose's PC said no." : e
    }
}

// MARK: - Power Hour's card

struct LockInCard: View {
    @ObservedObject var model: LockInModel
    let open: () -> Void

    private var icon: String {
        guard let s = model.status, s.deal.on else { return "lock.slash" }
        return s.locked ? "lock.fill" : "lock.open.fill"
    }

    private var tint: Color {
        guard let s = model.status, s.deal.on else { return Color.holoIce.opacity(0.7) }
        return s.locked ? Color.orbitWarm : Color.chromeOnline
    }

    private var line: String {
        if let s = model.status {
            return s.deal.on ? s.say : "Off. Set a deal: calls first, then your games and sites open."
        }
        return model.problem ?? "Checking the Lock-In…"
    }

    var body: some View {
        Button {
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(tint)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text("LOCK-IN")
                        .font(.caption2.weight(.semibold))
                        .tracking(2)
                        .foregroundStyle(Color.holoIce.opacity(0.6))
                    Text(line)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let s = model.status, let p = s.pending {
                        Text(LockInSheet.pendingLine(p, hours: s.pendingHours))
                            .font(.caption)
                            .foregroundStyle(Color.orbitWarm)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.holoIce.opacity(0.5))
            }
            .padding(16)
            .holoGlass(22, tint: .holoViolet)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lockin.card")
    }
}

// MARK: - Setting the deal

struct LockInSheet: View {
    @ObservedObject var model: LockInModel
    @Environment(\.dismiss) private var dismiss
    @State private var deal = LockInDeal()
    @State private var newApp = ""
    @State private var newSite = ""
    @State private var ready = false

    static func pendingLine(_ p: LockInDeal, hours: Double) -> String {
        let when: String = hours >= 1 ? "in \(Int(hours.rounded())) h" : "within the hour"
        let what: String = p.on ? "\(p.calls) calls, locking \(p.what)" : "the Lock-In turns off"
        return "Waiting: \(what) (starts \(when))."
    }

    private var current: LockInDeal { model.status?.deal ?? LockInDeal() }
    private var changed: Bool { deal != current }
    private var empty: Bool { deal.on && deal.apps.isEmpty && deal.sites.isEmpty }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    Text("Until today's calls are logged, the games and sites you pick stay shut on your PC. The call that meets the deal opens everything until midnight. Tightening the deal starts now; loosening it (fewer calls, less locked, or off) waits 24 hours, so a weak moment can't undo it.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let s = model.status, s.deal.on {
                        Text(s.say)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(s.locked ? Color.orbitWarm : Color.chromeOnline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    dealCard
                    list(title: "Games and programs", items: deal.apps, prompt: "e.g. RobloxPlayerBeta.exe or Steam",
                         text: $newApp, keyboard: .default) { gone in deal.apps.removeAll { $0 == gone } } add: { addApp() }
                    list(title: "Sites", items: deal.sites, prompt: "e.g. youtube.com", text: $newSite,
                         keyboard: .URL) { gone in deal.sites.removeAll { $0 == gone } } add: { addSite() }
                    Group {                                    // one child, so the stack stays within 10
                        if model.status?.sitesOK == false && !deal.sites.isEmpty {
                            Text("Rose's PC can't block sites yet: Windows only lets an admin change Brave's settings, so it needs a one-time OK on the PC. Programs still lock.")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.chromeWarm)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let s = model.status, let p = s.pending {
                            pendingCard(p, hours: s.pendingHours)
                        }
                        if let n = model.note {
                            Text(n)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.chromeIce)
                        }
                        if let p = model.problem {
                            Text(p)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.chromeWarm)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    saveButton
                    Text("Sites are blocked through Brave on the PC; Brave says “managed by your organization” while they are. Windows, Rose, the browser and dev tools can never be locked. Blocking iPhone apps needs the paid Apple account.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if model.status == nil { await model.load() }
            if !ready {
                deal = current
                ready = true
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT · Power Hour")
                Text("The Lock-In")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }

    private var dealCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $deal.on) {
                Text("Lock-In on")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
            }
            .tint(Color.chromeIce)
            Stepper(value: $deal.calls, in: 1...100) {
                HStack(spacing: 6) {
                    Text("\(deal.calls)")
                        .font(.system(size: 22, weight: .light, design: .monospaced))
                        .foregroundStyle(Color.chromeText)
                    Text(deal.calls == 1 ? "call a day unlocks it" : "calls a day unlock it")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                }
            }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func list(title: String, items: [String], prompt: String, text: Binding<String>, keyboard: UIKeyboardType,
                      remove: @escaping (String) -> Void, add: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps(title)
            if items.isEmpty {
                Text("None yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText3)
            }
            ForEach(items, id: \.self) { item in
                HStack(spacing: 8) {
                    Text(item)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        Haptics.tap()
                        remove(item)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(Color.chromeText3)
                            .frame(minWidth: 44, minHeight: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(item)")
                }
            }
            HStack(spacing: 8) {
                TextField(prompt, text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(keyboard)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                ChromePill(title: "Add", trailing: nil, height: 40, fontSize: 13, action: add)
                    .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func pendingCard(_ p: LockInDeal, hours: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.pendingLine(p, hours: hours))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.chromeWarm)
                .fixedSize(horizontal: false, vertical: true)
            ChromePill(title: "Keep the current deal", trailing: nil, height: 34, fontSize: 13) {
                Task { await model.keepCurrent() }
            }
            .disabled(model.busy)
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var saveButton: some View {
        let now: Bool = deal.startsNow(from: current)
        let title: String = !changed ? "No changes" : (empty ? "Pick a game or a site first"
            : (now ? "Save · starts now" : "Save · starts in 24 hours"))
        return ChromePill(title: title, trailing: nil, height: 44, fontSize: 14) {
            Task {
                if await model.save(deal) { deal = current }
            }
        }
        .disabled(!changed || empty || model.busy || !ready)
        .accessibilityIdentifier("lockin.save")
    }

    private func addApp() {
        let t: String = newApp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var name: String = t.replacingOccurrences(of: "/", with: "\\").components(separatedBy: "\\").last ?? t
        if !name.lowercased().hasSuffix(".exe") { name += ".exe" }
        if !deal.apps.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { deal.apps.append(name) }
        newApp = ""
    }

    private func addSite() {
        var t: String = newSite.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return }
        if let r = t.range(of: "://") { t = String(t[r.upperBound...]) }
        t = t.components(separatedBy: "/").first ?? t
        if t.hasPrefix("www.") { t = String(t.dropFirst(4)) }
        if !t.isEmpty, !deal.sites.contains(t) { deal.sites.append(t) }
        newSite = ""
    }
}
