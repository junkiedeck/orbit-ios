import SwiftUI
import UIKit

// ORBIT 3.0 #32 Call Wingman: a real sales call on speakerphone next to the PC. The PC's mic hears both sides (an
// iPhone app can't hear its own phone calls), Rose coaches live on this screen (never out loud: it would go down the
// line), and when the call ends she logs it to the pipeline and puts the follow-up text or email in the Swipe Deck.
// Oregon numbers: one-party consent. Any other number: ask them first, then confirm here.
// Backend: /api/orbit/wingman (jarvisx/wingman.py runs on the PC).

final class WingmanModel: ObservableObject {
    struct Lead: Identifiable, Equatable {
        var id: String { name.lowercased() + phone }
        let name: String
        let trade: String
        let city: String
        let phone: String
        let owner: String
        let why: String

        init(_ d: [String: Any]) {
            name = EarsAPI.str(d["name"])
            trade = EarsAPI.str(d["trade"])
            city = EarsAPI.str(d["city"])
            phone = EarsAPI.str(d["phone"])
            owner = EarsAPI.str(d["owner"])
            why = EarsAPI.str(d["why"])
        }

        var digits: String { phone.filter { "0123456789".contains($0) } }

        var body: [String: Any] {
            ["name": name, "trade": trade, "city": city, "phone": phone, "owner": owner, "why": why]
        }
    }

    struct Live: Equatable {
        var running = false
        var status = ""
        var lead = ""
        var heard: [String] = []
        var title = ""
        var whisper = ""
        var lines: [String] = []
        var caution = ""
        var outcome = ""
        var note = ""
        var followUp = false
        var saved = ""
    }

    @Published private(set) var leads: [Lead] = []
    @Published private(set) var picked: Lead?
    @Published private(set) var live = Live()
    @Published private(set) var busy = false
    @Published var needsConsent = false
    @Published var problem: String?

    private var poller: Task<Void, Never>?

    var active: Bool { live.running || live.status == "starting" || live.status == "wrapping" }

    func load() async {
        do {
            let d = try await EarsAPI.call("/api/orbit/callqueue?n=12", timeout: 30)
            let list = ((d["items"] as? [[String: Any]]) ?? []).map(Lead.init).filter { !$0.name.isEmpty && !$0.digits.isEmpty }
            await MainActor.run { self.leads = list }
        } catch {
            let why = EarsAPI.message(error)
            await MainActor.run { self.problem = why }
        }
        if let s = try? await EarsAPI.call("/api/orbit/wingman", timeout: 15), EarsAPI.flag(s["alive"]) {
            await MainActor.run { self.apply(s) }
            watch()                                 // a call already in progress: pick it back up
        }
    }

    func pick(_ l: Lead) {
        picked = l
        needsConsent = false
        problem = nil
    }

    func start(consented: Bool) {
        guard let l = picked, !busy else { return }
        busy = true
        problem = nil
        let body: [String: Any] = ["op": "start", "lead": l.body, "consented": consented]
        Task { [weak self] in
            do {
                let d = try await RoseAPI.json("/api/orbit/wingman", body: body, timeout: 20)
                await MainActor.run { self?.started(d) }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.busy = false
                    self?.problem = why
                }
            }
        }
    }

    private func started(_ d: [String: Any]) {
        busy = false
        if EarsAPI.flag(d["needs_consent"]) {
            needsConsent = true
            return
        }
        guard EarsAPI.flag(d["ok"]) else {
            let e = EarsAPI.str(d["error"])
            problem = e == "not found" ? "Rose's PC needs a restart to turn this on." : (e.isEmpty ? "Couldn't start." : e)
            return
        }
        needsConsent = false
        live = Live(running: true, status: "starting", lead: picked?.name ?? "")
        Haptics.tap()
        watch()
    }

    func dial() {
        guard let l = picked ?? leads.first(where: { $0.name == live.lead }), !l.digits.isEmpty,
              let u = URL(string: "tel://" + l.digits) else { return }
        UIApplication.shared.open(u)
    }

    func coachNow() {
        Haptics.select()
        Task { _ = try? await RoseAPI.json("/api/orbit/wingman", body: ["op": "line"], timeout: 10) }
    }

    func end() {
        Haptics.select()
        live.status = "wrapping"
        Task { [weak self] in
            _ = try? await RoseAPI.json("/api/orbit/wingman", body: ["op": "stop"], timeout: 15)
            self?.watch()
        }
    }

    func reset() {
        poller?.cancel()
        poller = nil
        live = Live()
        picked = nil
        needsConsent = false
    }

    func leave() {
        poller?.cancel()
        poller = nil
    }

    /// Reads the PC's state every 1.5 s until the call is wrapped up.
    func watch() {
        poller?.cancel()
        poller = Task { [weak self] in
            var misses = 0
            while !Task.isCancelled {
                if let s = try? await EarsAPI.call("/api/orbit/wingman", timeout: 10) {
                    misses = 0
                    await MainActor.run { self?.apply(s) }
                    if EarsAPI.str(s["status"]) == "done" && !EarsAPI.flag(s["alive"]) { return }
                } else {
                    misses += 1
                    if misses >= 20 {
                        await MainActor.run { self?.problem = "Lost touch with the PC. It keeps listening there." }
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func apply(_ s: [String: Any]) {
        var l = Live()
        l.running = EarsAPI.flag(s["running"])
        l.status = EarsAPI.str(s["status"])
        l.lead = EarsAPI.str((s["lead"] as? [String: Any])?["name"])
        l.heard = EarsAPI.strings(s["heard"])
        let cue = (s["cue"] as? [String: Any]) ?? [:]
        l.title = EarsAPI.str(cue["title"])
        l.whisper = EarsAPI.str(cue["whisper"])
        l.lines = EarsAPI.strings(cue["lines"])
        l.caution = EarsAPI.str(cue["caution"])
        let r = (s["result"] as? [String: Any]) ?? [:]
        l.outcome = EarsAPI.str(r["outcome"])
        l.note = EarsAPI.str(r["note"])
        l.followUp = EarsAPI.flag(r["follow_up"])
        l.saved = EarsAPI.str(r["saved"])
        if l.whisper != live.whisper && !l.whisper.isEmpty {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        if live.status == "wrapping" && l.status != "done" && l.status != "wrapping" && !l.running {
            l.status = "wrapping"                     // the stop is on its way
        }
        live = l
    }
}

struct WingmanView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var wing = WingmanModel()

    var body: some View {
        ZStack {
            EarsBackdrop()
            VStack(alignment: .leading, spacing: 14) {
                EarsHeader(caps: "Call Wingman", title: title) { close() }
                if wing.live.status == "done" {
                    result
                } else if wing.active {
                    onCall
                } else {
                    picker
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .preferredColorScheme(.dark)
        .task { await wing.load() }
        .onDisappear { wing.leave() }
    }

    private var title: String {
        if !wing.live.lead.isEmpty { return wing.live.lead }
        return wing.picked?.name ?? "Coach me on a call"
    }

    // MARK: who you're calling

    private var picker: some View {
        VStack(alignment: .leading, spacing: 12) {
            EarsNote(text: "Put the call on speaker next to the PC. The PC listens; Rose coaches you here, never out loud.")
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    if wing.leads.isEmpty && wing.problem == nil {
                        ProgressView().tint(Color.chromeIce).frame(maxWidth: .infinity, minHeight: 80)
                    }
                    ForEach(wing.leads) { l in
                        leadRow(l)
                    }
                }
            }
            if wing.needsConsent { consent }
            if let p = wing.problem { EarsNote(text: p, warn: true) }
            if wing.picked != nil && !wing.needsConsent {
                EarsButton(title: wing.busy ? "Starting…" : "Start listening", icon: "ear") { wing.start(consented: false) }
                    .disabled(wing.busy)
            }
        }
    }

    private func leadRow(_ l: WingmanModel.Lead) -> some View {
        let on: Bool = wing.picked?.id == l.id
        let label: String = "Call " + l.name
        return Button {
            Haptics.select()
            wing.pick(l)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(l.name)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(on ? Color.chromeIce : Color.chromeText)
                    Spacer()
                    if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.chromeIce) }
                }
                Text([l.trade, l.city].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
                if !l.why.isEmpty {
                    Text(l.why)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText3)
                        .lineLimit(2)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 18)
        }
        .buttonStyle(ChromePress())
        .accessibilityLabel(label)
    }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 10) {
            EarsNote(text: "That number isn't an Oregon one. Some states need everyone on a call to agree before it's "
                     + "listened to. Call, ask them, and only if they say yes:", warn: true)
            HStack(spacing: 10) {
                EarsButton(title: "Call to ask", icon: "phone") { wing.dial() }
                EarsButton(title: "They agreed", icon: "checkmark") { wing.start(consented: true) }
            }
        }
    }

    // MARK: on the call

    private var onCall: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                ChromeChip(text: status, dot: wing.live.status == "listening" ? Color.chromeOnline : Color.chromeIce)
                Spacer()
                ChromePill(title: "Call", trailing: "phone.fill", height: 32, fontSize: 13) { wing.dial() }
            }
            VStack(alignment: .leading, spacing: 8) {
                ChromeCaps(wing.live.title.isEmpty ? "Rose says" : wing.live.title)
                Text(wing.live.whisper.isEmpty ? "Listening. A line shows up here when it helps." : wing.live.whisper)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(wing.live.whisper.isEmpty ? Color.chromeText2 : Color.chromeIce)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(wing.live.lines, id: \.self) { line in
                    Text("“" + line + "”")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !wing.live.caution.isEmpty { EarsNote(text: wing.live.caution, warn: true) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 24)
            ChromeCaps("What the PC heard")
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(wing.live.heard.enumerated()), id: \.offset) { pair in
                        Text(pair.element)
                            .font(.system(size: 14))
                            .foregroundStyle(Color.chromeText2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            if let p = wing.problem { EarsNote(text: p, warn: true) }
            HStack(spacing: 10) {
                EarsButton(title: "Coach me now", icon: "lightbulb") { wing.coachNow() }
                EarsButton(title: wing.live.status == "wrapping" ? "Logging…" : "End and log",
                           icon: "phone.down.fill", tint: Color.chromeWarm) { wing.end() }
                    .disabled(wing.live.status == "wrapping")
            }
        }
    }

    private var status: String {
        switch wing.live.status {
        case "starting": return "Starting the PC mic…"
        case "listening": return "The PC is listening"
        case "wrapping": return "Summing up the call…"
        default: return wing.live.status
        }
    }

    // MARK: after

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                ChromeCaps("How it went")
                Text(outcomeName(wing.live.outcome))
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Color.chromeIce)
                if !wing.live.note.isEmpty {
                    Text(wing.live.note)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !wing.live.saved.isEmpty { EarsNote(text: wing.live.saved) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 24)
            Spacer()
            if wing.live.followUp {
                EarsButton(title: "Open the follow-up in the Swipe Deck", icon: "rectangle.stack") {
                    OrbitRouter.shared.route = .deck
                }
            }
            EarsButton(title: "Next call", icon: "arrow.right") {
                wing.reset()
                Task { await wing.load() }
            }
        }
    }

    private func outcomeName(_ o: String) -> String {
        switch o {
        case "interested": return "Interested"
        case "yes": return "They said yes"
        case "callback": return "Call back"
        case "voicemail": return "Voicemail"
        case "no_answer": return "No answer"
        case "not_interested": return "Not interested"
        case "": return "Not logged"
        default: return o.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func close() {
        wing.leave()
        dismiss()
    }
}
