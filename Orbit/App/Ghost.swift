import SwiftUI

// ORBIT 3.0 #15 Ghost Hands: hand Rose a job on the phone itself ("turn on Low Power Mode") and watch her tap through
// your other apps from her PC (WebDriverAgent). Coming back to ORBIT takes the phone back: the app tells the PC to
// stop her. Anything she'd send, post or pay waits for your Yes, asked here.

/// Rose's run on this phone, as her PC tells it. The app checks it whenever ORBIT comes to the front (OrbitApp), so
/// it isn't main-actor isolated; its methods are.
final class GhostHands: ObservableObject {
    struct Step: Identifiable, Equatable {
        let id: Int
        let at: String
        let kind: String
        let what: String
    }

    struct Ask: Equatable {
        let id: String
        let summary: String
    }

    static let shared = GhostHands()
    private static let key = "orbit.ghost.on"          // this phone handed Rose a job she may still be doing

    @Published private(set) var status = "idle"         // idle | running | asking | done | stopped
    @Published private(set) var task = ""
    @Published private(set) var steps: [Step] = []
    @Published private(set) var answer = ""
    @Published private(set) var ask: Ask? = nil
    @Published private(set) var waiting = false         // Rose's reply hasn't come back yet
    @Published private(set) var seconds = 0
    @Published private(set) var loaded = false
    @Published private(set) var busy = false
    @Published var problem: String? = nil
    @Published var note: String? = nil
    private var checking = false

    var driving: Bool { status == "running" }

    @MainActor
    func load() async {
        do {
            apply(try await RoseAPI.json("/api/orbit/ghost", timeout: 10))
            problem = nil
        } catch {
            problem = GhostHands.failure(error)
        }
        loaded = true
    }

    /// Hands Rose the job. Returns what to tell the user: the PC's note, or why it didn't start.
    @MainActor @discardableResult
    func start(_ text: String) async -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "What should Rose do on the phone?" }
        return await send(["op": "start", "task": t], quiet: false).said
    }

    /// Yes or No for the send Rose asked about.
    @MainActor
    func reply(_ yes: Bool) async {
        guard let a = ask else { return }
        await send(["op": "answer", "id": a.id, "yes": yes], quiet: false)
    }

    @MainActor
    func takeBack() async {
        await send(["op": "stop"], quiet: false)
    }

    /// ORBIT came to the front. If Rose may be driving the phone, that takes it back, and Ghost Hands opens to show
    /// where she got to.
    @MainActor
    func cameBack() async {
        guard UserDefaults.standard.bool(forKey: GhostHands.key), !checking else { return }
        checking = true
        defer { checking = false }
        if await send(["op": "stop"], quiet: true).took {
            OrbitRouter.shared.handle(URL(string: "orbit://ghost")!)
        }
    }

    @MainActor @discardableResult
    private func send(_ body: [String: Any], quiet: Bool) async -> (said: String, took: Bool) {
        busy = true
        defer { busy = false }
        do {
            let j = try await RoseAPI.json("/api/orbit/ghost", body: body, timeout: 15)
            apply(j)
            loaded = true
            if (j["ok"] as? Bool) != true {
                let e = EarsAPI.str(j["error"]).isEmpty ? "Rose's PC said no." : EarsAPI.str(j["error"])
                if !quiet { problem = e }
                return (e, false)
            }
            problem = nil
            let n = EarsAPI.str(j["note"])
            let took = (j["took_back"] as? Bool) == true
            if !quiet || took { note = n.isEmpty ? nil : n }
            UserDefaults.standard.set(driving, forKey: GhostHands.key)
            if !quiet { Haptics.select() }
            return (n, took)
        } catch {
            let e = GhostHands.failure(error)
            if !quiet { problem = e }
            return (e, false)
        }
    }

    @MainActor
    private func apply(_ j: [String: Any]) {
        guard let s = j["status"] as? String else { return }
        if s != status { note = nil }                   // a new state: the last note is old news
        status = s
        task = EarsAPI.str(j["task"])
        answer = EarsAPI.str(j["answer"])
        waiting = (j["waiting"] as? Bool) ?? false
        seconds = Int(EarsAPI.num(j["seconds"]))
        if let a = j["ask"] as? [String: Any], let id = a["id"] as? String {
            ask = Ask(id: id, summary: EarsAPI.str(a["summary"]))
        } else {
            ask = nil
        }
        let raw: [[String: Any]] = j["steps"] as? [[String: Any]] ?? []
        var list: [Step] = []
        for (i, d) in raw.enumerated() {
            list.append(Step(id: i, at: EarsAPI.str(d["at"]), kind: EarsAPI.str(d["kind"]), what: EarsAPI.str(d["what"])))
        }
        steps = list
    }

    static func failure(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Rose's PC."
    }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "open": return "square.grid.2x2"
        case "tap": return "hand.tap"
        case "type": return "keyboard"
        case "swipe": return "hand.draw"
        case "send": return "paperplane"
        case "do": return "list.bullet"
        case "compose": return "square.and.pencil"
        case "back": return "arrow.uturn.backward"
        default: return "circle"
        }
    }

    static func line(_ s: Step) -> String {
        switch s.kind {
        case "open": return "Opened \(s.what)"
        case "tap": return "Tapped \(s.what)"
        case "type": return "Typed “\(s.what)”"
        case "swipe": return "Swiped \(s.what)"
        case "send": return "Sent: \(s.what)"
        case "do": return "Did: \(s.what)"
        case "compose": return "Opened a draft: \(s.what)"
        case "back": return s.what == "ask" ? "Handed the phone back to ask you" : "Handed the phone back"
        default: return "\(s.kind) \(s.what)"
        }
    }
}

struct GhostView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var ghost = GhostHands.shared
    @State private var words = ""

    private static let ideas: [String] = ["Turn on Low Power Mode", "Set a 10 minute timer", "Turn the brightness down",
                                          "Open my last photo", "Find gas near me in Maps"]

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Ghost Hands", title: "Rose drives the phone") { dismiss() }
                    statusCard
                    if let p = ghost.problem { EarsNote(text: p, warn: true) }
                    if let n = ghost.note { EarsNote(text: n) }
                    if !ghost.driving && ghost.ask == nil { jobCard }
                    if !ghost.steps.isEmpty {
                        ChromeCaps(ghost.seconds > 0 ? "What she did · \(ghost.seconds) s" : "What she did")
                        stepList
                    }
                    Text("Rose taps through your other apps from her PC (WebDriverAgent), so it needs the PC link and goes slower than you would. Anything she'd send, post or pay waits for your Yes, right here. Come back to ORBIT any time to take the phone back: she stops at once.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { await ghost.load() }
        }
        .preferredColorScheme(.dark)
        .task {
            await ghost.load()
            while !Task.isCancelled {                          // while Rose works or answers, check every 2 s
                try? await Task.sleep(for: .seconds(2))
                if ghost.driving || ghost.waiting { await ghost.load() }
            }
        }
    }

    private var headline: String {
        if !ghost.loaded { return "Checking the PC…" }
        switch ghost.status {
        case "running": return "Rose has the phone."
        case "asking": return "Rose needs your OK."
        case "done": return ghost.waiting ? "Rose handed the phone back." : "Done."
        case "stopped": return "You took the phone back."
        default: return "Tell Rose what to do on the phone."
        }
    }

    private var detail: String {
        let job: String = ghost.task.isEmpty ? "" : "“\(ghost.task)”"
        switch ghost.status {
        case "running": return job + ". Come back to ORBIT any time to take the phone back."
        case "asking": return ghost.ask.map { "She wants to: \($0.summary)" } ?? ""
        case "done": return ghost.answer.isEmpty ? job : ghost.answer
        case "stopped": return job + ": she stopped at once."
        default: return "She taps through your other apps from her PC while you watch."
        }
    }

    private var icon: String {
        switch ghost.status {
        case "running": return "hand.tap"
        case "asking": return "questionmark.bubble"
        case "done": return "checkmark.circle"
        case "stopped": return "hand.raised"
        default: return "hand.point.up.left"
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .accessibilityIdentifier("ghost.status")
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if ghost.driving || ghost.waiting { ProgressView().tint(Color.chromeIce) }
            }
            if ghost.ask != nil {
                HStack(spacing: 10) {
                    ChromePill(title: "Yes, do it", trailing: "paperplane", height: 38, fontSize: 14) {
                        Task { await ghost.reply(true) }
                    }
                    .disabled(ghost.busy)
                    .accessibilityIdentifier("ghost.yes")
                    ChromePill(title: "No", trailing: nil, height: 38, fontSize: 14) {
                        Task { await ghost.reply(false) }
                    }
                    .frame(width: 92)
                    .disabled(ghost.busy)
                    .accessibilityIdentifier("ghost.no")
                }
            } else if ghost.driving {
                ChromePill(title: "Take the phone back", trailing: "hand.raised", height: 38, fontSize: 14) {
                    Task { await ghost.takeBack() }
                }
                .disabled(ghost.busy)
                .accessibilityIdentifier("ghost.stop")
            }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var jobCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("New job")
            TextField("", text: $words, prompt: Text("turn on Low Power Mode").foregroundColor(Color.chromeText3))
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeText)
                .submitLabel(.go)
                .onSubmit { go() }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                .accessibilityIdentifier("ghost.task")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(GhostView.ideas, id: \.self) { idea in
                        Button(idea) { words = idea }
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText2)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
            }
            ChromePill(title: ghost.busy ? "Asking the PC…" : "Hand it to Rose", trailing: "hand.tap") { go() }
                .disabled(ghost.busy || ghost.waiting || words.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("ghost.start")
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ghost.steps) { s in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: GhostHands.icon(s.kind))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.chromeIce)
                        .frame(width: 18)
                    Text(GhostHands.line(s))
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(s.at)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Color.chromeText3)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 14)
    }

    private func go() {
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !ghost.busy, !ghost.waiting else { return }
        Task {
            await ghost.start(t)
            if ghost.driving { words = "" }
        }
    }
}
